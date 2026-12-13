# frozen_string_literal: true

# Verify CRLF (\r\n) and multibyte UTF-8 byte/line transport in extract-local
# and inline-local alongside __LINE__ and Method#source_location using scarp,
# CRuby, Prism, and Lean.
require "fileutils"
require "json"
require "prism"
require "stringio"
require "tmpdir"
require_relative "../support/direct_shop"

def scarp_command
  path = ENV["SCARP"] || ENV["TYDY_TEST_CHECKER"]
  return path if path && !path.empty?

  begin
    require "scarp"
    Scarp.executable
  rescue LoadError
    abort "set SCARP to the scarp binary"
  end
end

SCARP_BIN = scarp_command.freeze

RBS_TEXT = <<~RBS.freeze
  class Tea
    def target: () -> String
    def place: () -> [String, Integer]?
    def total: () -> String
  end
RBS

def run_cli(source, signature, command, refusal: nil)
  Dir.mktmpdir("crlf-utf8") do |dir|
    %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
    ruby_path = File.join(dir, "lib/tea.rb")
    rbs_path = File.join(dir, "sig/tea.rbs")
    File.binwrite(ruby_path, source)
    File.binwrite(rbs_path, signature)
    out = StringIO.new
    err = StringIO.new
    status = Tydy::CLI.new(out, err).run([*command, "--write", "--root", dir, "--checker", SCARP_BIN])
    abort "tydy failed:\n#{out.string}\n#{err.string}" if status == 2
    result = JSON.parse(out.string.lines.last).fetch("result")
    actual_ruby = File.binread(ruby_path).force_encoding(Encoding::UTF_8)
    actual_rbs = File.binread(rbs_path).force_encoding(Encoding::UTF_8)
    if refusal
      unless status == 1 && result["verdict"] == "refused" && out.string.include?(refusal)
        abort "expected refusal #{refusal.inspect}, got:\n#{out.string}"
      end
      abort "refusal modified files" unless actual_ruby == source && actual_rbs == signature
    else
      unless status.zero? && result.values_at("verdict", "proof") == %w[written checked]
        abort "expected written/checked, got:\n#{out.string}"
      end
    end
    [actual_ruby, actual_rbs]
  end
end

def observe_cruby(source)
  mod = Module.new
  mod.module_eval(source, "lib/tea.rb", 1)
  tea = mod::Tea.new
  [tea.place, tea.total]
end

# Extract byte offset and exact token bytes for either `def target` or `__LINE__`.
def extract_site(source, kind)
  parsed = Prism.parse(source)
  abort "parse failed" unless parsed.success?
  loc = case kind
        when :source_location
          def_node = parsed.value.breadth_first_search { _1.is_a?(Prism::DefNode) && _1.name == :target }
          abort "missing def target" unless def_node
          def_node.name_loc
        when :line
          line_node = parsed.value.breadth_first_search { _1.is_a?(Prism::SourceLineNode) }
          abort "missing __LINE__" unless line_node
          line_node.location
        else
          abort "unknown kind #{kind}"
        end
  [loc.start_offset, loc.slice.bytes]
end

def lean_bytes(str_or_bytes)
  arr = str_or_bytes.is_a?(String) ? str_or_bytes.bytes : str_or_bytes
  "[#{arr.join(', ')}]"
end

def lean_site(source, kind, observed_line)
  offset, token = extract_site(source, kind)
  obs = observed_line ? "some #{observed_line}" : "none"
  "⟨#{offset}, #{lean_bytes(token)}, #{obs}⟩"
end

def crlf(lines)
  (lines + [""]).join("\r\n")
end

lean_checks = []

# 1. Accepted extract-local after source_location (CRLF + multibyte UTF-8 preserved)
src_sl_before = crlf([
  "# frozen_string_literal: true",
  "# 日本語コメント🍀",
  "class Tea",
  "  def target",
  '    "お茶🍵"',
  "  end",
  "  def place",
  "    method(:target).source_location",
  "  end",
  "  def total",
  '    ("お茶🍵" + "!").upcase',
  "  end",
  "end"
])
written_sl_ext, = run_cli(
  src_sl_before, RBS_TEXT,
  ["extract-local", "lib/tea.rb:11", '("お茶🍵" + "!")', "cup"]
)
place_b1, total_b1 = observe_cruby(src_sl_before)
place_a1, total_a1 = observe_cruby(written_sl_ext)
abort "extract-local changed CRuby observation" unless place_b1 == ["lib/tea.rb", 4] && place_a1 == place_b1 && total_b1 == "お茶🍵!" && total_a1 == total_b1
lean_checks << "theorem extract_sl_before_accepted : check #{lean_bytes(src_sl_before)} #{lean_bytes(written_sl_ext)} #{lean_site(src_sl_before, :source_location, place_b1[1])} #{lean_site(written_sl_ext, :source_location, place_a1[1])} = true := by decide"

# 2. Accepted inline-local after source_location (inverse of case 1)
written_sl_inl, = run_cli(
  written_sl_ext, RBS_TEXT,
  ["inline-local", "lib/tea.rb:11"]
)
place_a2, total_a2 = observe_cruby(written_sl_inl)
abort "inline-local changed CRuby observation" unless place_a2 == ["lib/tea.rb", 4] && total_a2 == "お茶🍵!"
lean_checks << "theorem inline_sl_before_accepted : check #{lean_bytes(written_sl_ext)} #{lean_bytes(written_sl_inl)} #{lean_site(written_sl_ext, :source_location, place_a1[1])} #{lean_site(written_sl_inl, :source_location, place_a2[1])} = true := by decide"

# 3. Accepted extract-local after __LINE__
src_line_before = crlf([
  "# frozen_string_literal: true",
  "# 日本語コメント🍀",
  "class Tea",
  "  def target",
  '    "お茶🍵"',
  "  end",
  "  def place",
  "    [__FILE__, __LINE__]",
  "  end",
  "  def total",
  '    ("お茶🍵" + "!").upcase',
  "  end",
  "end"
])
written_line_ext, = run_cli(
  src_line_before, RBS_TEXT,
  ["extract-local", "lib/tea.rb:11", '("お茶🍵" + "!")', "cup"]
)
place_lb, total_lb = observe_cruby(src_line_before)
place_la, total_la = observe_cruby(written_line_ext)
abort "__LINE__ extract-local changed observation" unless place_lb == ["lib/tea.rb", 8] && place_la == place_lb && total_lb == total_la
lean_checks << "theorem extract_line_before_accepted : check #{lean_bytes(src_line_before)} #{lean_bytes(written_line_ext)} #{lean_site(src_line_before, :line, place_lb[1])} #{lean_site(written_line_ext, :line, place_la[1])} = true := by decide"

# 4. Refused extract-local before source_location + forced bad edit
src_sl_after = crlf([
  "# frozen_string_literal: true",
  "# 日本語コメント🍀",
  "class Tea",
  "  def total",
  '    ("お茶🍵" + "!").upcase',
  "  end",
  "  def target",
  '    "お茶🍵"',
  "  end",
  "  def place",
  "    method(:target).source_location",
  "  end",
  "end"
])
run_cli(
  src_sl_after, RBS_TEXT,
  ["extract-local", "lib/tea.rb:5", '("お茶🍵" + "!")', "cup"],
  refusal: "source_location in lib/tea.rb can observe a moved source line"
)
forced_sl_ext = src_sl_after.sub(
  "    (\"お茶🍵\" + \"!\").upcase\r\n",
  "    cup = (\"お茶🍵\" + \"!\")\r\n    cup.upcase\r\n"
)
place_sb, = observe_cruby(src_sl_after)
place_sf, = observe_cruby(forced_sl_ext)
abort "expected source_location shift 7 -> 8" unless place_sb == ["lib/tea.rb", 7] && place_sf == ["lib/tea.rb", 8]
lean_checks << "theorem forced_extract_sl_rejected : check #{lean_bytes(src_sl_after)} #{lean_bytes(forced_sl_ext)} #{lean_site(src_sl_after, :source_location, place_sb[1])} #{lean_site(forced_sl_ext, :source_location, place_sf[1])} = false := by decide"

# 5. Refused inline-local before source_location + forced bad edit
run_cli(
  forced_sl_ext, RBS_TEXT,
  ["inline-local", "lib/tea.rb:5"],
  refusal: "source_location in lib/tea.rb can observe a moved source line"
)
lean_checks << "theorem forced_inline_sl_rejected : check #{lean_bytes(forced_sl_ext)} #{lean_bytes(src_sl_after)} #{lean_site(forced_sl_ext, :source_location, place_sf[1])} #{lean_site(src_sl_after, :source_location, place_sb[1])} = false := by decide"

# 6. Refused extract-local before __LINE__ + forced bad edit
src_line_after = crlf([
  "# frozen_string_literal: true",
  "# 日本語コメント🍀",
  "class Tea",
  "  def total",
  '    ("お茶🍵" + "!").upcase',
  "  end",
  "  def target",
  '    "お茶🍵"',
  "  end",
  "  def place",
  "    [__FILE__, __LINE__]",
  "  end",
  "end"
])
run_cli(
  src_line_after, RBS_TEXT,
  ["extract-local", "lib/tea.rb:5", '("お茶🍵" + "!")', "cup"],
  refusal: "__LINE__"
)
forced_line_ext = src_line_after.sub(
  "    (\"お茶🍵\" + \"!\").upcase\r\n",
  "    cup = (\"お茶🍵\" + \"!\")\r\n    cup.upcase\r\n"
)
place_lab, = observe_cruby(src_line_after)
place_laf, = observe_cruby(forced_line_ext)
abort "expected __LINE__ shift 11 -> 12" unless place_lab == ["lib/tea.rb", 11] && place_laf == ["lib/tea.rb", 12]
lean_checks << "theorem forced_extract_line_rejected : check #{lean_bytes(src_line_after)} #{lean_bytes(forced_line_ext)} #{lean_site(src_line_after, :line, place_lab[1])} #{lean_site(forced_line_ext, :line, place_laf[1])} = false := by decide"

# 7. Negative controls: stale offset, missing line observation, and bare-LF corruption
orig_offset, orig_token = extract_site(src_sl_before, :source_location)
lean_checks << "theorem stale_offset_rejected : agrees #{lean_bytes(src_sl_before)} ⟨#{orig_offset + 1}, #{lean_bytes(orig_token)}, some 4⟩ = false := by decide"
lean_checks << "theorem missing_obs_rejected : agrees #{lean_bytes(src_sl_before)} ⟨#{orig_offset}, #{lean_bytes(orig_token)}, none⟩ = false := by decide"
bare_lf_bytes = written_sl_ext.sub("\r\n", "\n")
lean_checks << "theorem bare_lf_corrupted_rejected : check #{lean_bytes(src_sl_before)} #{lean_bytes(bare_lf_bytes)} #{lean_site(src_sl_before, :source_location, 4)} #{lean_site(bare_lf_bytes, :source_location, 4)} = false := by decide"

proof = <<~LEAN
  import ByteLineTransport
  open ByteLineTransport

  set_option maxRecDepth 4096

  #{lean_checks.join("\n")}
LEAN

DirectShop.replay(proof, true)
puts "Verified CRLF + multibyte UTF-8 byte/line transport: 3 accepted edits, 3 refusals with forced CRuby/Lean shifts, and 3 stale/missing/bare-LF rejections."
