# frozen_string_literal: true

# RBS can attach metadata starting on the last line of a class
# header to a later member. Compare the actual owners across edits.
require_relative "constant_metadata"

module ConstantHeader
  module_function

  def edit(ruby_header, before, move, refused)
    Dir.mktmpdir("header") do |dir|
      root = Pathname(dir)
      %w[lib sig].each { root.join(_1).mkdir }
      root.join("Steepfile").write("target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
      ruby = root.join("lib/tea.rb")
      sig = root.join("sig/tea.rbs")
      source = "#{ruby_header}\n  def value = #{move ? 'Jar::NUM' : '3'}\nend\n"
      source += "class Jar\n  NUM = 3\nend\n" if move
      ruby.write(source)
      sig.write(before)
      command = move ? %w[move-constant Jar::NUM Tea] : %w[extract-constant lib/tea.rb:2 3 NUM]
      if refused
        io = StringIO.new
        status = Tydy::CLI.new(io, $stderr).run([*command, "--root", dir, "--checker", "steep", "--write"])
        blocker = JSON.parse(io.string.lines.first).fetch("blocker")
        abort io.string unless status == 1 && blocker.fetch("reason").include?("RBS header") &&
                               ruby.read == source && sig.read == before
      else
        EarlySymbol.edit(root, *command)
      end
      sig.read
    end
  end

  def scenario(i, ruby_header, rbs_header, move, refused = false)
    head = "# #{refused ? 'label' : '日本語の見出し🍀'}\n#{rbs_header}\n"
    tail = "  %a{value}\n  def value: () -> Integer\nend\n"
    before = head + tail
    before += "class Jar\n  # Count\n  %a{unit}\n  NUM: Integer\nend\n" if move
    inserted = move ? "  # Count\n  %a{unit}\n  NUM: ::Integer\n" : "  NUM: Integer\n"
    proposed = head + inserted + tail + (move ? "class Jar\nend\n" : "")
    actual = edit(ruby_header, before, move, refused)
    abort "unexpected header edit" unless actual == (refused ? before : proposed)
    check = move ? 'ConstantMetadata.check "Jar::NUM" (some "Tea::NUM")' : 'ReaderMetadata.check "Tea::NUM"'
    evidence = <<~LEAN
      namespace Case#{i}
      def original : List Member := #{ConstantMetadata.parse(before)}
      def observed : List Member := #{ConstantMetadata.parse(actual)}
      example : selected "Tea#value" original = selected "Tea#value" observed := by decide
    LEAN
    evidence << if refused
      <<~LEAN
        def wrong : List Member := #{ConstantMetadata.parse(proposed)}
        example : original = observed := by decide
        example : #{check} original wrong = false := by decide
        example : selected "Tea#value" original ≠ selected "Tea#value" wrong := by decide
      LEAN
    else
      <<~LEAN
        theorem ok : #{check} original observed = true := by decide
      LEAN
    end
    evidence << "end Case#{i}\n"
  end

  def run
    evidence = +"import ConstantMetadata\nopen ReaderMetadata (Member selected)\n"
    evidence << scenario(0, "class Tea", "class Tea[\n  A\n] # parameters", false)
    evidence << scenario(1, "class Tea < Array", "class Tea\n  < Array[\n      Integer\n    ]", true)
    evidence << scenario(2, "module Tea", "module Tea\n  : Object", false)
    evidence << scenario(3, "class Tea", "class Tea # comment", true)
    evidence << scenario(4, "class Tea", "class Tea %a{ticket}", false, true)
    evidence << scenario(5, "class Tea", "class Tea %a{ticket}", true, true)
    DirectShop.replay(evidence, true)
    evidence
  end
end

abort "usage: constant_header.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
proof = ConstantHeader.run
puts ARGV.empty? ? "Kept metadata across four header edits. Refused two transfers of a header-line annotation." : proof
