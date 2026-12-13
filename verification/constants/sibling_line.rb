# frozen_string_literal: true

# const_source_location(:OTHER) does not name RATE, so move-constant
# and inline-constant write. OTHER sits below RATE, and both edits
# change the line CRuby reports. The value stays 7.
require "fileutils"
require "json"
require "stringio"
require "tmpdir"
require_relative "../../lib/tydy"

def scarp_command
  path = ENV["SCARP"] || ENV["TYDY_TEST_CHECKER"]
  return path if path && !path.empty? && File.executable?(path)
  begin
    require "scarp"
    return Scarp.executable if File.executable?(Scarp.executable)
  rescue LoadError
  end
  abort "set SCARP to the scarp binary"
end

SOURCE = <<~RUBY
  class Jam
  end
  class Tea
    RATE = 7
    OTHER = 3
    def value
      RATE
    end
    def locate
      Tea.const_source_location(:OTHER)
    end
  end
RUBY

SIGNATURE = <<~RBS
  class Jam
  end
  class Tea
    RATE: Integer
    OTHER: Integer
    def value: () -> Integer
    def locate: () -> [String, Integer]?
  end
RBS

def observe(text)
  shop = Module.new
  shop.module_eval(text, "lib/tea.rb", 1)
  tea = shop::Tea.new
  { "value" => tea.value, "line" => tea.locate }
end

def edit(command)
  Dir.mktmpdir("sibling-line") do |dir|
    FileUtils.mkdir_p(File.join(dir, "lib"))
    FileUtils.mkdir_p(File.join(dir, "sig"))
    File.write(File.join(dir, "lib/tea.rb"), SOURCE)
    File.write(File.join(dir, "sig/tea.rbs"), SIGNATURE)
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
    out = StringIO.new
    err = StringIO.new
    status = Tydy::CLI.new(out, err).run([*command, "--write", "--root", dir, "--checker", scarp_command])
    abort err.string unless err.string.empty?
    rows = out.string.lines.map { JSON.parse(_1) }
    [status, rows, File.read(File.join(dir, "lib/tea.rb"))]
  end
end

before = observe(SOURCE)
abort before.inspect unless before == { "value" => 7, "line" => ["lib/tea.rb", 5] }

status, rows, moved = edit(["move-constant", "Tea::RATE", "Jam"])
result = rows.last.fetch("result")
abort rows.inspect unless status.zero? && result.values_at("verdict", "proof") == %w[written checked]
after_move = observe(moved)
abort after_move.inspect unless after_move == { "value" => 7, "line" => ["lib/tea.rb", 6] }

status, rows, inlined = edit(["inline-constant", "Tea::RATE"])
result = rows.last.fetch("result")
abort rows.inspect unless status.zero? && result.values_at("verdict", "proof") == %w[written checked]
after_inline = observe(inlined)
abort after_inline.inspect unless after_inline == { "value" => 7, "line" => ["lib/tea.rb", 4] }

puts "Sibling line: move-constant and inline-constant both write."
puts "OTHER moves from line 5 to 6, then to 4. The value stays 7."
