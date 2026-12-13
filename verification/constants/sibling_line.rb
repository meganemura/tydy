# frozen_string_literal: true

# OTHER sits below RATE and is queried with Tea.const_source_location(:OTHER).
# Both move-constant and inline-constant now refuse with a reason naming the
# observed line, leaving Ruby and RBS unchanged. A passing control without the
# query still writes cleanly, while forced edits reproduce the CRuby line shifts
# from line 5 to 6 (move) and 4 (inline) while value stays 7.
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

CONTROL_SOURCE = <<~RUBY
  class Jam
  end
  class Tea
    RATE = 7
    OTHER = 3
    def value
      RATE
    end
  end
RUBY

CONTROL_SIGNATURE = <<~RBS
  class Jam
  end
  class Tea
    RATE: Integer
    OTHER: Integer
    def value: () -> Integer
  end
RBS

FORCED_MOVE = <<~RUBY
  class Jam
    RATE = 7

  end
  class Tea
    OTHER = 3
    def value
      Jam::RATE
    end
    def locate
      Tea.const_source_location(:OTHER)
    end
  end
RUBY

FORCED_INLINE = <<~RUBY
  class Jam
  end
  class Tea
    OTHER = 3
    def value
      7
    end
    def locate
      Tea.const_source_location(:OTHER)
    end
  end
RUBY

def observe(text)
  shop = Module.new
  shop.module_eval(text, "lib/tea.rb", 1)
  tea = shop::Tea.new
  { "value" => tea.value, "line" => tea.locate }
end

def observe_value(text)
  shop = Module.new
  shop.module_eval(text, "lib/tea.rb", 1)
  shop::Tea.new.value
end

def edit(command, source: SOURCE, signature: SIGNATURE)
  Dir.mktmpdir("sibling-line") do |dir|
    FileUtils.mkdir_p(File.join(dir, "lib"))
    FileUtils.mkdir_p(File.join(dir, "sig"))
    File.write(File.join(dir, "lib/tea.rb"), source)
    File.write(File.join(dir, "sig/tea.rbs"), signature)
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
    out = StringIO.new
    err = StringIO.new
    status = Tydy::CLI.new(out, err).run([*command, "--write", "--root", dir, "--checker", scarp_command])
    abort err.string unless err.string.empty?
    rows = out.string.lines.map { JSON.parse(_1) }
    [status, rows, File.read(File.join(dir, "lib/tea.rb")), File.read(File.join(dir, "sig/tea.rbs"))]
  end
end

# 1. Passing controls without const_source_location(:OTHER) still write cleanly.
status, rows, moved_ctrl, = edit(["move-constant", "Tea::RATE", "Jam"], source: CONTROL_SOURCE, signature: CONTROL_SIGNATURE)
abort rows.inspect unless status.zero? && rows.last.fetch("result").values_at("verdict", "proof") == %w[written checked]
abort "control move value changed" unless observe_value(moved_ctrl) == 7

status, rows, inlined_ctrl, = edit(["inline-constant", "Tea::RATE"], source: CONTROL_SOURCE, signature: CONTROL_SIGNATURE)
abort rows.inspect unless status.zero? && rows.last.fetch("result").values_at("verdict", "proof") == %w[written checked]
abort "control inline value changed" unless observe_value(inlined_ctrl) == 7

# 2. With Tea.const_source_location(:OTHER), both commands refuse and leave Ruby and RBS unchanged.
before = observe(SOURCE)
abort before.inspect unless before == { "value" => 7, "line" => ["lib/tea.rb", 5] }

status, rows, after_rb, after_rbs = edit(["move-constant", "Tea::RATE", "Jam"])
abort rows.inspect if status.zero?
abort rows.inspect unless rows.last.fetch("result").fetch("verdict") == "refused"
reason = rows.find { _1["blocker"] }&.dig("blocker", "reason").to_s
abort "expected observed line in move-constant reason: #{reason}" unless reason.include?("OTHER") && reason.include?("line 5") && reason.include?("line 6")
abort "move-constant modified Ruby" unless after_rb == SOURCE
abort "move-constant modified RBS" unless after_rbs == SIGNATURE

status, rows, after_rb, after_rbs = edit(["inline-constant", "Tea::RATE"])
abort rows.inspect if status.zero?
abort rows.inspect unless rows.last.fetch("result").fetch("verdict") == "refused"
reason = rows.find { _1["blocker"] }&.dig("blocker", "reason").to_s
abort "expected observed line in inline-constant reason: #{reason}" unless reason.include?("OTHER") && reason.include?("line 5") && reason.include?("line 4")
abort "inline-constant modified Ruby" unless after_rb == SOURCE
abort "inline-constant modified RBS" unless after_rbs == SIGNATURE

# 3. Forced edits still reproduce the CRuby line shifts (5 -> 6 and 5 -> 4).
after_move = observe(FORCED_MOVE)
abort after_move.inspect unless after_move == { "value" => 7, "line" => ["lib/tea.rb", 6] }

after_inline = observe(FORCED_INLINE)
abort after_inline.inspect unless after_inline == { "value" => 7, "line" => ["lib/tea.rb", 4] }

puts "Sibling line: move-constant and inline-constant refuse when OTHER at line 5 would shift (controls write; forced edits shift to 6 and 4)."
