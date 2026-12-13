# frozen_string_literal: true

# Send the two actual read paths and the runtime literal from each side
# of a move to Lean. Only the closed programs constructed here are run.
require_relative "../support/direct_shop"

#: (Hash[String, String] files) -> untyped
def observe(files)
  shop = Module.new
  files.each { |path, text| shop.module_eval(text, path) if path.end_with?(".rb") }
  owners = %w[Label Item].select { shop.const_get(_1, false).const_defined?(:BASE, false) }
  DirectShop.require_shape(owners.size == 1)
  owner = owners.first
  path = "#{owner}::BASE"
  buffer, directives, decls = RBS::Parser.parse_signature(files.fetch("sig/shop.rbs"))
  declarations = decls.flat_map do |klass|
    klass.members.grep(RBS::AST::Declarations::Constant).map { [klass.name.to_s, _1.name.to_s] }
  end
  DirectShop.require_shape(declarations == [[owner, "BASE"]])
  env = RBS::Environment.from_loader(RBS::EnvironmentLoader.new)
  env.add_source(RBS::Source::RBS.new(buffer, directives, decls))
  declared = env.resolve_type_names.constant_decls.fetch(RBS::TypeName.parse("::#{path}")).decl
  DirectShop.require_shape(declared.type.to_s == "::String")
  klass = Prism.parse(files.fetch("lib/client.rb")).value.statements.body.fetch(0)
  method, = klass.body.body
  DirectShop.require_shape(klass.body.body.one? && method.is_a?(Prism::DefNode) && method.name == :pair &&
                           !method.receiver && !method.parameters && method.body.body.one?)
  pair = method.body.body.first
  DirectShop.require_shape(pair.is_a?(Prism::ArrayNode) && pair.elements.size == 2 &&
                           pair.elements.all? { _1.is_a?(Prism::ConstantPathNode) })
  paths = pair.elements.map(&:slice)
  literal = shop.const_get(owner, false).const_get(:BASE, false)
  a, b = shop::Client.new.pair
  DirectShop.require_shape(a.equal?(literal) && b.equal?(literal))
  descriptor = "⟨#{a.bytes}, #{a.encoding.name.inspect}, #{a.frozen?}⟩"
  outcome = begin
    a << "!"
    b.bytes
  rescue FrozenError
    :frozen
  end
  [path, descriptor, paths, outcome]
end

#: (bool frozen) -> String
def certificate(frozen)
  header = "# frozen_string_literal: #{frozen}\n"
  files = {
    "lib/label.rb" => "#{header}class Label\n  BASE = \"Tea\"\nend\n",
    "lib/item.rb" => "#{header}class Item\nend\n",
    "lib/client.rb" => "class Client\n  def pair\n    [Label::BASE, Label::BASE]\n  end\nend\n",
    "sig/shop.rbs" => "class Label\n  BASE: String\nend\nclass Item\nend\nclass Client\n  def pair: () -> [String, String]\nend\n"
  }
  src, a, before, original = observe(files)
  Dir.mktmpdir("tydy-constant-move") do |dir|
    %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
    files.each { |path, text| File.write(File.join(dir, path), text) }
    out = StringIO.new
    args = ["move-constant", src, "Item", "--write", "--root", dir, "--checker", "steep"]
    status = Tydy::CLI.new(out, $stderr).run(args)
    abort out.string unless status.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
    dst, b, after, result = observe(files.to_h { |path, _| [path, File.read(File.join(dir, path))] })
    abort "changed mutation or exception" unless original == result && result == (frozen ? :frozen : "Tea!".bytes)
    abort "unexpected move" unless src == "Label::BASE" && dst == "Item::BASE"
    <<~LEAN
      example (store : Store) (next : Nat) :
          observe store next #{src.inspect} #{a} #{before.inspect} =
          observe store next #{dst.inspect} #{b} #{after.inspect} :=
        validated (by decide) store next
      example : check #{src.inspect} #{dst.inspect} #{a} #{b} #{before.inspect} #{[after.first, before.last].inspect} = false := by decide
      example : check #{src.inspect} #{dst.inspect} #{a} #{b.sub(frozen.to_s, (!frozen).to_s)} #{before.inspect} #{after.inspect} = false := by decide
    LEAN
  end
end

def regenerate(dir)
  out, status = Open3.capture2e(Gem.ruby, Gem.bin_path("rbs-inline", "rbs-inline"),
    "--output=sig", "lib", chdir: dir.to_s)
  abort out unless status.success?
end

def resolved_type(dir, path)
  loader = RBS::EnvironmentLoader.new
  loader.add(path: dir.join("sig"))
  env = RBS::Environment.from_loader(loader).resolve_type_names
  env.constant_decls.fetch(RBS::TypeName.parse(path)).decl.type.to_s
end

def imported_type_replay
  Dir.mktmpdir("tydy-constant-move-import") do |tmp|
    dir = Pathname(tmp)
    dir.join("lib").mkdir
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
    dir.join("lib/source.rb").write(<<~RUBY)
      # rbs_inline: enabled
      # @rbs use Numeric as Integer,
      #   Comparable as String

      class Tea
        NUM = 3 #: Integer
                #   | String
      end
    RUBY
    destination = dir.join("lib/destination.rb")
    destination.write(<<~RUBY)
      # rbs_inline: enabled
      # @rbs use Symbol as Integer, Range as String

      class Jam
      end
    RUBY
    regenerate(dir)
    before = resolved_type(dir, "::Tea::NUM")
    out = StringIO.new
    status = Tydy::CLI.new(out, $stderr).run(%W[move-constant Tea::NUM Jam --write --root #{dir} --checker steep])
    abort out.string unless status.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
    updated = resolved_type(dir, "::Jam::NUM")
    regenerate(dir)
    regenerated = resolved_type(dir, "::Jam::NUM")
    destination.write(destination.read.sub("#: ::Numeric | ::Comparable", "#: Integer | String"))
    regenerate(dir)
    stale = resolved_type(dir, "::Jam::NUM")
    <<~LEAN
      example : (#{before.inspect} : String) = #{updated.inspect} := by decide
      example : (#{before.inspect} : String) = #{regenerated.inspect} := by decide
      example : (#{before.inspect} : String) ≠ #{stale.inspect} := by decide
    LEAN
  end
end

DirectShop.replay("import ConstantMove\nopen ConstantMove\n" + certificate(true) + certificate(false) + imported_type_replay, true)
puts "Checked two string moves and one regenerated imported annotation. Rejected four changed traces and a captured type."
