# frozen_string_literal: true

# Replay extract-local and inline-local against nested namespace classes
# (`::A::B.const_source_location(:MARKER, false)` and inherited lookup
# `::A::Sub.const_source_location(:MARKER)`) and lexical shadowing
# (`B.const_source_location(:MARKER)` inside `module A` when `::A::B` shadows
# top-level `::B`). Uses Scarp, CRuby, and ConstantLocation.lean.
require "fileutils"
require "json"
require "open3"
require "prism"
require "stringio"
require "tempfile"
require "tmpdir"
require_relative "../../lib/tydy"

ROOT = File.expand_path("../..", __dir__)
LEAN_DIR = File.join(ROOT, "verification", "lean")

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

DIRECT_RBS = <<~RBS
  module A
    class Base
      MARKER: Integer
    end
    class Sub < Base
      def use: (Integer) -> Integer
      def value: () -> Integer
      def position: () -> Integer
    end
  end
RBS

SHADOW_RBS = <<~RBS
  class B
    MARKER: Integer
  end
  module A
    class B
      MARKER: Integer
      def use: (Integer) -> Integer
      def value: () -> Integer
      def position: () -> Integer
    end
  end
RBS

DIRECT_OK = <<~'RUBY'
  module A
    class Base
      MARKER = 1
    end
    class Sub < Base
      def use(value) = value
      def value
        use(1)
      end
      def position = ::A::Base.const_source_location(:MARKER, false)&.last || 0
    end
  end
RUBY

INHERITED_OK = DIRECT_OK.sub("::A::Base.const_source_location(:MARKER, false)", "::A::Sub.const_source_location(:MARKER)")

NESTED_MOVED = <<~'RUBY'
  class B
    MARKER = 1
  end
  module A
    class B
      def use(value) = value
      def value
        use(1)
      end
      MARKER = 2
      def position = ::A::B.const_source_location(:MARKER, false)&.last || 0
    end
  end
RUBY

LEXICAL_SHADOW = <<~'RUBY'
  class B
    MARKER = 1
  end
  module A
    class B
      def use(value) = value
      def value
        use(1)
      end
      MARKER = 2
      def position = B.const_source_location(:MARKER)&.last || 0
    end
  end
RUBY

def observe_cruby(src, expr)
  script = <<~RUBY
    require "json"
    eval(#{src.inspect}, TOPLEVEL_BINDING, "lib/nested.rb", 1)
    puts JSON.generate(#{expr})
  RUBY
  stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-e", script)
  abort "CRuby failed: #{stderr}" unless status.success?
  JSON.parse(stdout)
end

def run_extract(src, rbs)
  Dir.mktmpdir("nested-const-loc-") do |dir|
    FileUtils.mkdir_p(File.join(dir, "lib"))
    FileUtils.mkdir_p(File.join(dir, "sig"))
    File.write(File.join(dir, "lib/nested.rb"), src)
    File.write(File.join(dir, "sig/nested.rbs"), rbs)
    File.write(File.join(dir, "Steepfile"), "target :lib do\n  signature \"sig\"\n  check \"lib\"\nend\n")
    line = src.lines.index("      use(1)\n") + 1
    out = StringIO.new
    err = StringIO.new
    status = Tydy::CLI.new(out, err).run(["extract-local", "lib/nested.rb:#{line}", "1", "saved", "--write", "--root", dir, "--checker", scarp_command])
    abort err.string unless err.string.empty?
    rows = out.string.lines.map { JSON.parse(_1) }
    [status, rows, File.read(File.join(dir, "lib/nested.rb"))]
  end
end

def extract_inventory(src)
  parsed = Prism.parse(src, filepath: "lib/nested.rb")
  abort "Prism parse failed" unless parsed.success?
  decls = []
  walk = ->(node, prefix) do
    case node
    when Prism::ModuleNode, Prism::ClassNode
      seg = node.constant_path.name
      full = prefix + [seg]
      body = node.body
      if body.is_a?(Prism::StatementsNode)
        body.body.each do |stmt|
          if stmt.is_a?(Prism::ConstantWriteNode)
            decls << { owner: "::#{full.join('::')}", name: stmt.name.to_s, file: "lib/nested.rb", offset: stmt.name_loc.start_offset }
          end
        end
      end
      walk.call(body, full) if body
    else
      node.compact_child_nodes.each { walk.call(_1, prefix) }
    end
  end
  walk.call(parsed.value, [])
  decls
end

def lean_bytes(str)
  "[" + str.bytes.join(", ") + "]"
end

def lean_decl(d)
  "{ owner := #{d[:owner].inspect}, name := #{d[:name].inspect}, file := #{d[:file].inspect}, offset := #{d[:offset]} }"
end

def lean_inventory(decls)
  "[" + decls.map { lean_decl(_1) }.join(", ") + "]"
end

lean_examples = []

# 1. Written edit: ::A::Base.const_source_location(:MARKER, false)
before_pos = observe_cruby(DIRECT_OK, "A::Sub.new.position")
abort "expected line 3, got #{before_pos}" unless before_pos == 3
status, rows, after_direct = run_extract(DIRECT_OK, DIRECT_RBS)
abort "expected write: #{rows}" unless status.zero? && rows.last.dig("result", "verdict") == "written"
after_pos = observe_cruby(after_direct, "A::Sub.new.position")
abort "expected preserved line 3, got #{after_pos}" unless after_pos == 3

inv_b = extract_inventory(DIRECT_OK)
inv_a = extract_inventory(after_direct)
chosen_b = inv_b.find { _1[:owner] == "::A::Base" && _1[:name] == "MARKER" }
chosen_a = inv_a.find { _1[:owner] == "::A::Base" && _1[:name] == "MARKER" }
lean_examples << <<~LEAN
  example : check ["::A::Base"] "MARKER"
    { inventory := #{lean_inventory(inv_b)}, files := fun _ => #{lean_bytes(DIRECT_OK)}, chosen := #{lean_decl(chosen_b)}, observed := some ("lib/nested.rb", #{before_pos}) }
    { inventory := #{lean_inventory(inv_a)}, files := fun _ => #{lean_bytes(after_direct)}, chosen := #{lean_decl(chosen_a)}, observed := some ("lib/nested.rb", #{after_pos}) } = true := by decide
LEAN

# 2. Written edit: ::A::Sub.const_source_location(:MARKER) inherited from ::A::Base
before_inh = observe_cruby(INHERITED_OK, "A::Sub.new.position")
abort "expected line 3, got #{before_inh}" unless before_inh == 3
status, rows, after_inh = run_extract(INHERITED_OK, DIRECT_RBS)
abort "expected write: #{rows}" unless status.zero? && rows.last.dig("result", "verdict") == "written"
after_inh_pos = observe_cruby(after_inh, "A::Sub.new.position")
abort "expected preserved line 3, got #{after_inh_pos}" unless after_inh_pos == 3

inv_b = extract_inventory(INHERITED_OK)
inv_a = extract_inventory(after_inh)
chosen_b = inv_b.find { _1[:owner] == "::A::Base" && _1[:name] == "MARKER" }
chosen_a = inv_a.find { _1[:owner] == "::A::Base" && _1[:name] == "MARKER" }
lean_examples << <<~LEAN
  example : check ["::A::Sub", "::A::Base"] "MARKER"
    { inventory := #{lean_inventory(inv_b)}, files := fun _ => #{lean_bytes(INHERITED_OK)}, chosen := #{lean_decl(chosen_b)}, observed := some ("lib/nested.rb", #{before_inh}) }
    { inventory := #{lean_inventory(inv_a)}, files := fun _ => #{lean_bytes(after_inh)}, chosen := #{lean_decl(chosen_a)}, observed := some ("lib/nested.rb", #{after_inh_pos}) } = true := by decide
LEAN

# 3. Refused edit + forced counterexample: ::A::B::MARKER moves below edit
before_mv = observe_cruby(NESTED_MOVED, "A::B.new.position")
abort "expected line 10, got #{before_mv}" unless before_mv == 10
status, rows, after_mv = run_extract(NESTED_MOVED, SHADOW_RBS)
abort "expected refusal" if status.zero?
abort "refused edit changed bytes" unless after_mv == NESTED_MOVED

forced_mv = NESTED_MOVED.sub("      use(1)", "      saved = 1\n      use(saved)")
forced_mv_pos = observe_cruby(forced_mv, "A::B.new.position")
abort "expected forced shift to line 11, got #{forced_mv_pos}" unless forced_mv_pos == 11

inv_b = extract_inventory(NESTED_MOVED)
inv_a = extract_inventory(forced_mv)
chosen_b = inv_b.find { _1[:owner] == "::A::B" && _1[:name] == "MARKER" }
chosen_a = inv_a.find { _1[:owner] == "::A::B" && _1[:name] == "MARKER" }
lean_examples << <<~LEAN
  example : check ["::A::B"] "MARKER"
    { inventory := #{lean_inventory(inv_b)}, files := fun _ => #{lean_bytes(NESTED_MOVED)}, chosen := #{lean_decl(chosen_b)}, observed := some ("lib/nested.rb", #{before_mv}) }
    { inventory := #{lean_inventory(inv_a)}, files := fun _ => #{lean_bytes(forced_mv)}, chosen := #{lean_decl(chosen_a)}, observed := some ("lib/nested.rb", #{forced_mv_pos}) } = false := by decide
LEAN

# 4. Refused edit + forced counterexample: lexical B.const_source_location(:MARKER) shadowed by ::A::B
top_pos = observe_cruby(LEXICAL_SHADOW, "::B.const_source_location(:MARKER).last")
lex_pos = observe_cruby(LEXICAL_SHADOW, "A::B.new.position")
abort "expected ::B at line 2 and lexical B at line 10, got #{top_pos} vs #{lex_pos}" unless top_pos == 2 && lex_pos == 10
status, rows, after_lex = run_extract(LEXICAL_SHADOW, SHADOW_RBS)
abort "expected refusal on lexical B" if status.zero?
abort "refused lexical edit changed bytes" unless after_lex == LEXICAL_SHADOW

forced_lex = LEXICAL_SHADOW.sub("      use(1)", "      saved = 1\n      use(saved)")
forced_lex_pos = observe_cruby(forced_lex, "A::B.new.position")
abort "expected forced lexical shift to line 11, got #{forced_lex_pos}" unless forced_lex_pos == 11

inv_lex = extract_inventory(LEXICAL_SHADOW)
top_decl = inv_lex.find { _1[:owner] == "::B" && _1[:name] == "MARKER" }
outer_decl = inv_lex.find { _1[:owner] == "::A::B" && _1[:name] == "MARKER" }
lean_examples << <<~LEAN
  example : observe ["::A::B"] "MARKER" #{lean_inventory(inv_lex)} (fun _ => #{lean_bytes(LEXICAL_SHADOW)}) ≠
            observe ["::B"] "MARKER" #{lean_inventory(inv_lex)} (fun _ => #{lean_bytes(LEXICAL_SHADOW)}) := by decide
  example : check ["::A::B"] "MARKER"
    { inventory := #{lean_inventory(inv_lex)}, files := fun _ => #{lean_bytes(LEXICAL_SHADOW)}, chosen := #{lean_decl(outer_decl)}, observed := some ("lib/nested.rb", #{lex_pos}) }
    { inventory := #{lean_inventory(inv_lex)}, files := fun _ => #{lean_bytes(LEXICAL_SHADOW)}, chosen := #{lean_decl(top_decl)}, observed := some ("lib/nested.rb", #{top_pos}) } = false := by decide
LEAN

lean_src = "import ConstantLocation\n\nopen ConstantLocation\n\n" + lean_examples.join("\n")
Tempfile.create(["nested_const_loc_replay", ".lean"]) do |f|
  f.write(lean_src)
  f.flush
  stdout, stderr, status = Open3.capture3("lake", "env", "lean", f.path, chdir: LEAN_DIR)
  abort "Lean replay failed:\n#{stdout}\n#{stderr}\nSource:\n#{lean_src}" unless status.success?
end

puts "Verified nested namespace const_source_location and lexical shadowing: 2 written edits (::A::Base direct and ::A::Sub inherited), 2 refusals (moved ::A::B::MARKER and lexical B shadowed by ::A::B) with forced CRuby/Lean counterexamples."
