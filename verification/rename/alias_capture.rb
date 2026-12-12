# frozen_string_literal: true

# RBS reports the normalized return type. Its resolver also reports
# which paths it tried, including an alias that normalization erases.
require_relative "import_sites"

module AliasCapture
  module_function

  # Form of the enclosing declarations, alias target, old and new spellings
  CASES = [
    [:nested, "Object", "New", "::New"],
    [:nested, "Object", "::New", "::New"],
    [:root, "Object", "New", "New"],
    [:compact, "Object", "New", "New"],
    [:nested, "Lib::Gone", "New", "::New"],
    [:nested, "First", "New", "::New"]
  ].freeze

  def observe(dir)
    loader = RBS::EnvironmentLoader.new
    loader.add(path: dir.join("sig"))
    env = RBS::Environment.from_loader(loader).resolve_type_names
    decl = RBS::Parser.parse_signature(dir.join("sig/consumer.rbs").read).last.last
    context = nil
    while decl.is_a?(RBS::AST::Declarations::Module) || decl.is_a?(RBS::AST::Declarations::Class)
      context = env.append_context(context, decl)
      raise unless decl.members.one?
      decl = decl.members.first
    end
    raise unless decl.name == :value && decl.overloads.one?
    written = decl.overloads.first.method_type.type.return_type.type.name
    resolver = RBS::Resolver::TypeNameResolver.build(env)
    target, tried = resolver.resolve_with_dependencies(written, context: context)
    scopes = tried.select { _1.name == :New }.uniq
    selected = scopes.find { env.class_alias_decls.key?(_1) || env.class_decls.key?(_1) }
    owner = context.last
    method = RBS::DefinitionBuilder.new(env: env).build_instance(owner).methods.fetch(:value)
    raise unless selected && target && env.normalize_type_name?(selected) == target
    raise unless method.method_types.one? && method.method_types.first.type.return_type.type.name == target
    [selected.to_s, target.to_s]
  end

  def experiment(dir, form, target, old, replacement)
    %w[lib sig].each { dir.join(_1).mkdir }
    dir.join("Steepfile").write("target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
    items = ImportSites::ITEMS
    body = case form
           when :root then "class Kept\n  def value = nil\nend\n"
           when :compact then "class Lib::Kept\n  def value = nil\nend\n"
           when :nested then "module Lib\n  class Kept\n    def value = nil\n  end\nend\n"
           end
    header = target == "First" ? "class First = Object\n" : ""
    header += "class New = #{target}\n"
    consumer = header + body.sub(" = nil", ": () -> #{old}?")
    ruby = dir.join("lib/items.rb")
    sig = dir.join("sig/items.rbs")
    uses = dir.join("sig/consumer.rbs")
    ruby.write(items + body)
    sig.write(items)
    uses.write(consumer)
    before = observe(dir)
    raise unless before == ["::New", target == "Lib::Gone" ? "::Lib::Gone" : "::Object"]
    out = StringIO.new
    code = Tydy::CLI.new(out, $stderr).run(%W[class Lib::Gone New --write --root #{dir} --checker steep])
    raise out.string unless code.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
    raise unless ruby.read == sig.read + body && sig.read == items.sub("class Gone", "class New")
    control = consumer.sub("Lib::Gone", "Lib::New")
    raise unless uses.read == control.sub("-> #{old}?", "-> #{replacement}?")
    after = observe(dir)
    # Keep every declaration edit and undo only the qualification.
    uses.write(control)
    stale = observe(dir)
    raise unless stale == (old == replacement ? after : ["::Lib::New", "::Lib::New"])
    [before, after, stale].map { |path, name| "⟨#{path.to_json}, #{name.to_json}⟩" }
  end

  def run
    proof = +<<~LEAN
      import AliasCapture
      open AliasCapture
      def change (s : String) := if s = "::Lib::Gone" then "::Lib::New" else s
    LEAN
    CASES.each_with_index do |args, i|
      before, after, stale = Dir.mktmpdir { |tmp| experiment(Pathname(tmp), *args) }
      proof << <<~LEAN
        namespace Case#{i}
        def original : Binding := #{before}
        def actual : Binding := #{after}
        def control : Binding := #{stale}
        example : check change original actual = true := by decide
        example : check change original control = #{args[2] == args[3]} := by decide
      LEAN
      if args[1] == "Lib::Gone"
        proof << "example : actual.target = control.target ∧ actual.path ≠ control.path := by decide\n"
      end
      proof << "end Case#{i}\n"
    end
    DirectShop.replay(proof, true)
    proof
  end
end

abort "usage: alias_capture.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
proof = AliasCapture.run
puts ARGV.empty? ? "Checked six aliases, three captures and one equal-target counterexample." : proof
