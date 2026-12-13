# frozen_string_literal: true

# Rebuild the type parameter list independently of the planner. A
# signature can still parse after a type occurring only in a bound is gone.
require_relative "import_sites"

module ParameterSites
  module_function

  # Declaration, original parameters, desired spelling, lexical owner
  CASES = [
    [:class, "X < Lib::Gone", "X < Lib::New", "::Kept"],
    [:class, "X > ::Lib::Gone", "X > ::Lib::New", "::Kept"],
    [:class, "X = Lib::Gone", "X = Lib::New", "::Kept"],
    [:method, "X > Lib::Gone", "X > Lib::New", "::Kept"],
    [:method, "X < Array[Lib::Gone], Y > Gone", "X < Array[Lib::New], Y > Gone", "::Kept"],
    [:method, "X < Gone", "X < New", "::Lib::Kept"],
    [:method, "X < Gone", "X < Gone", "::Kept"],
    [:self, "Array[Gone]", "Array[New]", "::Lib::Kept"],
    [:self, "_HasValue[Gone]", "_HasValue[::Lib::New]", "::Kept"],
    [:self, "Gone", "Gone", "::Lib::Kept"]
  ].freeze

  def names(node)
    return [] unless node
    raise unless node.is_a?(RBS::Types::ClassInstance) || node.is_a?(RBS::AST::Declarations::Module::Self)
    raise unless node.args.size <= 1
    [node.name.to_s] + names(node.args.first)
  end

  def snapshot(dir, kind, owner)
    loader = RBS::EnvironmentLoader.new
    loader.add(path: dir.join("sig"))
    env = RBS::Environment.from_loader(loader).resolve_type_names
    entry = env.class_decls.fetch(RBS::TypeName.parse(owner))
    if kind == :self
      rows = entry.primary_decl.self_types.map { |node| [[], [], [], names(node)] }
    else
      params = if kind == :class
                 entry.type_params
               else
                 method = entry.primary_decl.members.fetch(0)
                 raise unless method.name == :value && method.overloads.one?
                 method.overloads.first.method_type.type_params
               end
      rows = params.map { |p| [names(p.upper_bound_type), names(p.lower_bound_type), names(p.default_type), []] }
    end
    raise if rows.empty?
    missing = rows.flatten.reject do |name|
      key = RBS::TypeName.parse(name)
      env.class_decls.key?(key) || env.interface_decls.key?(key)
    end
    [rows, missing]
  end

  def experiment(dir, kind, params, expected, owner)
    %w[lib sig].each { dir.join(_1).mkdir }
    dir.join("Steepfile").write("target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
    body = "class Kept\n#{kind == :method ? "  def value = nil\n" : ""}end\n"
    consumer = kind == :class ? "class Kept[#{params}]\nend\n" : "class Kept\n  def value: [#{params}] () -> X?\nend\n"
    if kind == :self
      members = params == "Gone" ? "  class Gone\n  end\n" : ""
      body = "module Kept\n#{members}end\n"
      prefix = owner == "::Kept" ? "use Lib::*\ninterface _HasValue[T]\n  def value: () -> T\nend\n" : ""
      consumer = "#{prefix}module Kept : #{params}\n#{members}end\n"
    end
    if owner == "::Lib::Kept"
      body = "module Lib\n#{body}end\n"
      consumer = "module Lib\n#{consumer}end\n"
    end
    items = ImportSites::ITEMS
    changed = items.sub("class Gone", "class New")
    ruby = dir.join("lib/items.rb")
    sig = dir.join("sig/items.rbs")
    uses = dir.join("sig/consumer.rbs")
    ruby.write(items + body)
    sig.write(items)
    uses.write(consumer)
    before, missing = snapshot(dir, kind, owner)
    raise unless missing.empty?
    if params != expected
      out = StringIO.new
      code = Tydy::CLI.new(out, $stderr).run(%W[delete-class Lib::Gone --write --root #{dir} --checker steep])
      raise out.string unless code == 1 && JSON.parse(out.string.lines.last).dig("result", "verdict") == "refused"
      raise unless ruby.read == items + body && sig.read == items && uses.read == consumer
    end
    out = StringIO.new
    code = Tydy::CLI.new(out, $stderr).run(%W[class Lib::Gone New --write --root #{dir} --checker steep])
    raise out.string unless code.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
    raise unless ruby.read == changed + body && sig.read == changed && uses.read == consumer.sub(params, expected)
    after, missing = snapshot(dir, kind, owner)
    raise unless missing.empty?
    # Skip each required edit. For the two unaffected uses of Gone,
    # apply a spurious edit that would capture the new class instead.
    control = if params != expected
                consumer
              elsif kind == :self
                consumer.sub(" : Gone", " : New")
              else
                consumer.sub("X < Gone", "X < Lib::New")
              end
    uses.write(control)
    stale, missing = snapshot(dir, kind, owner)
    # Both lexical lookup and a wildcard can fall back to a real class.
    raise unless missing.empty? == (params == expected || owner == "::Lib::Kept" || kind == :self)
    [before, after, stale]
  end

  def lean(rows)
    "[" + rows.map { |row| "⟨#{row.map(&:to_json).join(", ")}⟩" }.join(", ") + "]"
  end

  def run
    proof = +<<~LEAN
      import ParameterSites
      open ParameterSites
      def change (s : String) := if s = "::Lib::Gone" then "::Lib::New" else s
    LEAN
    CASES.each_with_index do |args, i|
      before, after, stale = Dir.mktmpdir { |tmp| experiment(Pathname(tmp), *args) }
      swapped = after.map(&:rotate)
      proof << <<~LEAN
        namespace Case#{i}
        def original : List Row := #{lean(before)}
        example : check change original #{lean(after)} = true := by decide
        example : check change original #{lean(stale)} = false := by decide
        example : check change original #{lean(swapped)} = false := by decide
        end Case#{i}
      LEAN
    end
    DirectShop.replay(proof, true)
    proof
  end
end

abort "usage: parameter_sites.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
proof = ParameterSites.run
puts ARGV.empty? ? "Checked ten declaration lists, eight deletion refusals and ten wrong-role controls." : proof
