# frozen_string_literal: true

# Compare sharing at two reads of a literal or one constant across the real edits.
require_relative "../support/direct_shop"

FROZEN = "# frozen_string_literal: true\n" #: String
LATE = "class Tea\n#{FROZEN}" #: String
EARLY = "#!/usr/bin/env ruby\n#{FROZEN}class Tea\n" #: String

#: (String owner, String? client, bool constant) -> Hash[String, String]
def program(owner, client, constant)
  assignment = constant ? "  NAME = \"Tea\"\n" : ""
  declaration = constant ? "  NAME: String\n" : ""
  body = constant ? (client ? "Tea::NAME" : "NAME") : '"Tea"'
  method = "  def title\n    #{body}\n  end\nend\n"
  sig = "  def title: () -> String\nend\n"
  files = {
    "lib/tea.rb" => owner + assignment + (client ? "end\n" : method),
    "sig/tea.rbs" => "class Tea\n" + declaration + (client ? "end\nclass Menu\n" : "") + sig
  }
  files["lib/menu.rb"] = client + "class Menu\n" + method if client
  files
end

#: (Hash[String, String] files) -> untyped
def observe(files)
  shop = Module.new
  files.each { |path, code| shop.module_eval(code, path) if path.end_with?(".rb") }
  item = files.key?("lib/menu.rb") ? shop::Menu.new : shop::Tea.new
  first = item.title
  second = item.title
  [first.bytes, first.encoding.name, first.frozen?, first.equal?(second)]
end

#: (String owner, bool extract, bool expected, ?String? client) -> void
def verify(owner, extract, expected, client = nil)
  original = program(owner, client, !extract)
  proposed = program(owner, client, extract)
  first = observe(original)
  second = observe(proposed)
  abort "unexpected observation: #{first} vs #{second}" unless (first == second) == expected
  Dir.mktmpdir("constant") do |dir|
    %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
    original.each { |path, text| File.write(File.join(dir, path), text) }
    line = owner.lines.size + 2
    command = extract ? ["extract-constant", "lib/tea.rb:#{line}", '"Tea"', "NAME"] : ["inline-constant", "Tea::NAME"]
    out = StringIO.new
    status = Tydy::CLI.new(out, $stderr).run([*command, "--write", "--root", dir, "--checker", "steep"])
    result = JSON.parse(out.string.lines.last).fetch("result")
    actual = original.to_h { |path, _| [path, File.read(File.join(dir, path))] }
    if expected
      abort out.string unless status.zero? && result.values_at("verdict", "proof") == %w[written checked]
      abort "changed sharing after accepted edit" unless actual != original && observe(actual) == first
    else
      abort out.string unless status == 1 && result.values_at("verdict", "edits") == ["refused", 0]
      abort "refusal wrote files" unless actual == original
    end
  end
end

[true, false].each do |extract|
  verify(LATE, extract, false)
  verify("# TODO enable frozen_string_literal: true\nclass Tea\n", extract, false)
  verify(EARLY, extract, true)
end
verify(EARLY, false, false, "# frozen_string_literal: false\n")
verify(EARLY, false, false, "# encoding: binary\n#{FROZEN}")
verify(EARLY, false, true, FROZEN)
puts "Preserved string identity and encoding in three controls. Refused six edits that changed observations."
