# frozen_string_literal: true

# Attach comments and annotations to qualified names by parsing the
# complete input, actual output and an edit that orphans the metadata.
require_relative "../source/reader_metadata"
require_relative "../signatures/signature_bytes"

module ConstantMetadata
  module_function

  def parse(text)
    rows = RBS::Parser.parse_signature(text).last.flat_map do |decl|
      decl.members.map do |member|
        key = case member
              when RBS::AST::Declarations::Constant then "#{decl.name}::#{member.name}"
              when RBS::AST::Members::MethodDefinition then "#{decl.name}##{member.name}"
              else abort "unexpected member"
              end
        [key, ReaderMetadata.tags(member)]
      end
    end
    ReaderMetadata.members(rows)
  end

  def proof(move, same_line, i)
    prefix = "# 日本🍀\nclass Jam\n"
    prior = "end\nclass Tea\n  # Keep\n  KEEP: Integer\n"
    metadata = "  # 価格🍀\n  %a{unit}\n  %a{price}#{same_line ? ' ' : "\n  "}"
    target = "NUM: Integer\n"
    rest = "  def value: () -> Integer\nend\n"
    before = prefix + prior + metadata + target + rest
    actual = SignatureBytes.edit(before, move)
    expected = prefix + (move ? metadata + "NUM: ::Integer\n" : "") + prior + rest
    abort "unexpected bytes" unless actual == expected
    misplaced = prefix + (move ? "  " + target : "") + prior + metadata + rest.lstrip
    destination = move ? '(some "Jam::NUM")' : 'none'
    code = <<~LEAN
      namespace Case#{i}
      def original : List Member := #{parse(before)}
      def edited : List Member := #{parse(actual)}
      def wrong : List Member := #{parse(misplaced)}
      theorem ok : check "Tea::NUM" #{destination} original edited = true := by decide
      example : check "Tea::NUM" #{destination} original wrong = false := by decide
      example : selected "Tea#value" original ≠ selected "Tea#value" wrong := by decide
      example : selected "Tea::NUM" edited = [] := removed _ _ _ _ ok
      theorem kept (name : String) (old : name ≠ "Tea::NUM") (new : #{destination} ≠ some name) :
          selected name edited = selected name original :=
        ConstantMetadata.unchanged _ _ _ _ ok name old new
    LEAN
    if move
      reordered = actual.sub("%a{unit}\n  %a{price}", "%a{price}\n  %a{unit}")
      code << <<~LEAN
        def reordered : List Member := #{parse(reordered)}
        example : check "Tea::NUM" #{destination} original reordered = false := by decide
        example : (selected "Jam::NUM" edited).map Member.tags =
            (selected "Tea::NUM" original).map Member.tags :=
          (transferred _ _ _ _ ok).2.2
      LEAN
    end
    code << "end Case#{i}\n"
  end

  # Observe the resolved contract, including any literal text within it.
  def contract(text, name)
    env = RBS::Environment.from_loader(RBS::EnvironmentLoader.new)
    env.add_source(RBS::Source::RBS.new(*RBS::Parser.parse_signature(text)))
    decl = env.resolve_type_names.constant_decls.fetch(RBS::TypeName.parse(name)).decl
    ReaderMetadata.members([[name, [decl.type.to_s]]])
  end

  def type_transfer
    before = <<~RBS
      class Jam
        class Exception
        end
      end
      class Tea
        NUM: ::Integer | ::Exception | "::Tea"
        def value: () -> untyped
      end
    RBS
    after = SignatureBytes.edit(before, true)
    shortened_name = after.sub("| ::Exception", "| Exception")
    changed_literal = after.sub('"::Tea"', '"Tea"')
    <<~LEAN
      namespace ResolvedContract
      def original : List Member := #{contract(before, "::Tea::NUM")}
      def edited : List Member := #{contract(after, "::Jam::NUM")}
      def misbound : List Member := #{contract(shortened_name, "::Jam::NUM")}
      def changedValue : List Member := #{contract(changed_literal, "::Jam::NUM")}
      theorem ok : check "::Tea::NUM" (some "::Jam::NUM") original edited = true := by decide
      example : check "::Tea::NUM" (some "::Jam::NUM") original misbound = false := by decide
      example : check "::Tea::NUM" (some "::Jam::NUM") original changedValue = false := by decide
      end ResolvedContract
    LEAN
  end

  def inline_transfer
    Dir.mktmpdir("tydy-inline-constant") do |dir|
      root = Pathname(dir)
      root.join("lib").mkpath
      root.join("sig").mkpath
      FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), root)
      ruby = root.join("lib/items.rb")
      sig = root.join("sig/items.rbs")
      ruby.write(<<~RUBY)
        # rbs_inline: enabled
        class Jam
          class Exception
          end
        end
        class Tea
          NUM = 3 #: Integer | Exception
        end
      RUBY
      generate = -> do
        out, status = Open3.capture2e(Gem.ruby, Gem.bin_path("rbs-inline", "rbs-inline"), "--output=sig", "lib", chdir: root)
        abort out unless status.success?
        sig.read
      end
      before = generate.call
      EarlySymbol.edit(root, "move-constant", "Tea::NUM", "Jam")
      written = sig.read
      after = generate.call
      ruby.write(ruby.read.sub("#: ::Integer | ::Exception", "#: Integer | Exception"))
      wrong = generate.call
      <<~LEAN
        namespace GeneratedContract
        def original : List Member := #{contract(before, "::Tea::NUM")}
        def edited : List Member := #{contract(written, "::Jam::NUM")}
        def regenerated : List Member := #{contract(after, "::Jam::NUM")}
        def misbound : List Member := #{contract(wrong, "::Jam::NUM")}
        example : check "::Tea::NUM" (some "::Jam::NUM") original edited = true := by decide
        example : check "::Tea::NUM" (some "::Jam::NUM") original regenerated = true := by decide
        example : check "::Tea::NUM" (some "::Jam::NUM") original misbound = false := by decide
        end GeneratedContract
      LEAN
    end
  end

  def run
    evidence = +"import ConstantMetadata\nopen ConstantMetadata\nopen ReaderMetadata (Member selected)\n"
    [false, true].repeated_permutation(2).each_with_index do |(move, same_line), i|
      evidence << proof(move, same_line, i)
    end
    evidence << type_transfer
    evidence << inline_transfer
    DirectShop.replay(evidence, true)
    evidence
  end
end

if $PROGRAM_NAME == __FILE__
  abort "usage: constant_metadata.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
  proof = ConstantMetadata.run
  puts ARGV.empty? ? "Checked four constant edits and two resolved type transfers, including regeneration. Rejected nine metadata or type mutations." : proof
end
