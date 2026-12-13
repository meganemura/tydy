# frozen_string_literal: true

# Check the path that declares each alias separately from the type
# it refers to. The spelling inside an enclosing owner can be shorter
# than the fully qualified name reported by the environment.
require_relative "import_sites"

module DeclarationOwner
  module_function

  CASES = [
    ["class Lib::Gone::A = Object", "class Lib::New::A = Object"],
    ["module Lib::Gone::M = Kernel", "module Lib::New::M = Kernel"],
    ["class Lib::Gone::A = Lib::Gone", "class Lib::New::A = Lib::New"],
    ["class ::Gone::A = Lib::Gone", "class ::Gone::A = Lib::New"],
    ["class ::Gone::A = Object", "class ::Gone::A = Object"],
    ["use Lib::*\nmodule Lib\n  class Gone::A = Object\nend",
     "use Lib::*\nmodule Lib\n  class New::A = Object\nend"],
    ["class Gone\n  class ::Lib::Gone::A = Object\nend",
     "class Gone\n  class ::Lib::New::A = Object\nend"],
    ["module Lib\n  class Gone\n    class A = Object\n  end\nend",
     "module Lib\n  class New\n    class A = Object\n  end\nend"]
  ].freeze

  def snapshot(dir)
    declarations = RBS::Parser.parse_signature(dir.join("sig/consumer.rbs").read).last
    owner = []
    loop do
      raise unless declarations.one?
      decl = declarations.first
      if decl.is_a?(RBS::AST::Declarations::Class) || decl.is_a?(RBS::AST::Declarations::Module)
        owner = [] if decl.name.absolute?
        owner += decl.name.split
        declarations = decl.members
        next
      end
      raise unless decl.is_a?(RBS::AST::Declarations::ClassAlias) || decl.is_a?(RBS::AST::Declarations::ModuleAlias)
      owner = [] if decl.new_name.absolute?
      written = decl.new_name.split
      loader = RBS::EnvironmentLoader.new
      loader.add(path: dir.join("sig"))
      env = RBS::Environment.from_loader(loader).resolve_type_names
      key = RBS::TypeName.parse("::" + (owner + written).join("::"))
      resolved = env.class_alias_decls.fetch(key).decl
      raise unless resolved.class == decl.class && resolved.new_name == key
      raise unless env.class_decls.key?(resolved.old_name) && env.normalize_type_name?(key) == resolved.old_name
      raise unless env.class_decls.key?(RBS::TypeName.parse("::" + key.namespace.path.join("::")))
      return "⟨#{owner.to_json}, #{written.to_json}, #{resolved.old_name.split.to_json}⟩"
    end
  end

  def experiment(dir, original, expected)
    %w[lib sig].each { dir.join(_1).mkdir }
    dir.join("Steepfile").write("target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
    items = ImportSites::ITEMS
    ruby = dir.join("lib/items.rb")
    sig = dir.join("sig/items.rbs")
    consumer = dir.join("sig/consumer.rbs")
    ruby.write(items)
    sig.write(items)
    consumer.write(original + "\n")
    before = snapshot(dir)
    if original.start_with?("class Lib::Gone::A = Object", "module Lib::Gone::M")
      out = StringIO.new
      code = Tydy::CLI.new(out, $stderr).run(%W[delete-class Lib::Gone --write --root #{dir} --checker steep])
      raise out.string unless code == 1 && JSON.parse(out.string.lines.last).dig("result", "verdict") == "refused"
      raise unless ruby.read == items && sig.read == items && consumer.read == original + "\n"
    end
    out = StringIO.new
    code = Tydy::CLI.new(out, $stderr).run(%W[class Lib::Gone New --write --root #{dir} --checker steep])
    raise out.string unless code.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
    raise unless ruby.read == items.sub("class Gone", "class New") && sig.read == ruby.read
    raise unless consumer.read == expected + "\n"
    [before, snapshot(dir)]
  end

  def run
    proof = +"import DeclarationOwner\nopen DeclarationOwner\n"
    CASES.each_with_index do |args, i|
      before, after = Dir.mktmpdir { |tmp| experiment(Pathname(tmp), *args) }
      proof << <<~LEAN
        namespace Case#{i}
        def original : Alias := #{before}
        def actual : Alias := #{after}
        theorem ok : check ["Lib", "Gone"] "New" original actual = true := by decide
        example : check ["Lib", "Gone"] "New" original original = #{args.first == args.last} := by decide
        example : check ["Lib", "Gone"] "New" original { actual with written := ["B"] } = false := by decide
        example : check ["Lib", "Gone"] "New" original { actual with target := ["String"] } = false := by decide
        end Case#{i}
      LEAN
    end
    DirectShop.replay(proof, true)
    proof
  end
end

abort "usage: declaration_owner.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
proof = DeclarationOwner.run
puts ARGV.empty? ? "Checked eight alias paths and targets, two deletion refusals and sixteen independent mutations." : proof
