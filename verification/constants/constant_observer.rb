# frozen_string_literal: true

# Verify move-constant and inline-constant against const_source_location and
# defined?(Owner::NAME) observers using scarp, CRuby, and Lean.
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

def run_cli(source, signature, command, refusal: nil)
  Dir.mktmpdir("constant-observer") do |dir|
    %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
    ruby_path = File.join(dir, "lib/tea.rb")
    rbs_path = File.join(dir, "sig/tea.rbs")
    File.write(ruby_path, source)
    File.write(rbs_path, signature)
    out = StringIO.new
    err = StringIO.new
    status = Tydy::CLI.new(out, err).run([*command, "--write", "--root", dir, "--checker", SCARP_BIN])
    abort "tydy failed:\n#{out.string}\n#{err.string}" if status == 2
    result = JSON.parse(out.string.lines.last).fetch("result")
    actual_ruby = File.read(ruby_path)
    actual_rbs = File.read(rbs_path)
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

# Independently observe CRuby by evaluating the file with path "lib/tea.rb"
# so Module#const_source_location reports ["lib/tea.rb", line].
def observe_cruby(source, method_names)
  mod = Module.new
  mod.module_eval(source, "lib/tea.rb", 1)
  tea = mod::Tea.new
  method_names.map { |m| tea.public_send(m) }
end

# Independently extract ConstantObserver.Decl and Query lists from Prism AST.
def extract_decls(source)
  parsed = Prism.parse(source)
  abort "parse failed" unless parsed.success?
  decls = []
  parsed.value.statements.body.each do |node|
    next unless node.is_a?(Prism::ClassNode)

    owner = node.name.to_s
    (node.body&.body || []).each do |member|
      next unless member.is_a?(Prism::ConstantWriteNode) && member.value.is_a?(Prism::IntegerNode)

      decls << {
        owner: owner,
        name: member.name.to_s,
        file: "lib/tea.rb",
        line: member.location.start_line,
        value: member.value.value
      }
    end
  end
  decls
end

def extract_queries(source, method_names)
  parsed = Prism.parse(source)
  abort "parse failed" unless parsed.success?
  tea = parsed.value.statements.body.find { _1.is_a?(Prism::ClassNode) && _1.name == :Tea }
  abort "missing Tea" unless tea
  defs = tea.body.body.grep(Prism::DefNode).to_h { [_1.name, _1] }
  method_names.map do |m|
    expr = defs.fetch(m).body.body.first
    case expr
    when Prism::ConstantReadNode
      [:readConst, "Tea", expr.name.to_s]
    when Prism::ConstantPathNode
      [:readConst, expr.parent.name.to_s, expr.name.to_s]
    when Prism::IntegerNode
      [:readLiteral, expr.value]
    when Prism::CallNode
      abort "unexpected call #{expr.name}" unless expr.name == :const_source_location
      owner = expr.receiver.name.to_s
      arg = expr.arguments.arguments.first
      name = arg.is_a?(Prism::SymbolNode) ? arg.unescaped : arg.unescaped
      [:sourceLocation, owner, name]
    when Prism::DefinedNode
      inner = expr.value
      if inner.is_a?(Prism::ConstantPathNode)
        [:definedConst, inner.parent.name.to_s, inner.name.to_s]
      elsif inner.is_a?(Prism::ConstantReadNode)
        [:definedConst, "Tea", inner.name.to_s]
      elsif inner.is_a?(Prism::IntegerNode)
        [:definedLiteral]
      else
        abort "unexpected defined? operand #{inner.class}"
      end
    else
      abort "unexpected query node #{expr.class}"
    end
  end
end

def lean_decl(d)
  "⟨#{d[:owner].inspect}, #{d[:name].inspect}, #{d[:file].inspect}, #{d[:line]}, #{d[:value]}⟩"
end

def lean_query(q)
  case q.first
  when :readConst then ".readConst #{q[1].inspect} #{q[2].inspect}"
  when :readLiteral then ".readLiteral #{q[1]}"
  when :sourceLocation then ".sourceLocation #{q[1].inspect} #{q[2].inspect}"
  when :definedConst then ".definedConst #{q[1].inspect} #{q[2].inspect}"
  when :definedLiteral then ".definedLiteral"
  end
end

def lean_outcome(q, val)
  case q.first
  when :readConst, :readLiteral
    val.nil? ? ".val none" : ".val (some #{val})"
  when :sourceLocation
    val.nil? ? ".loc none" : ".loc (some (#{val[0].inspect}, #{val[1]}))"
  when :definedConst, :definedLiteral
    val.nil? ? ".tag none" : ".tag (some #{val.inspect})"
  end
end

def lean_side(source, method_names)
  decls = extract_decls(source)
  queries = extract_queries(source, method_names)
  observed = observe_cruby(source, method_names)
  outcomes = queries.zip(observed).map { |q, v| lean_outcome(q, v) }
  side = "⟨[#{decls.map { lean_decl(_1) }.join(', ')}], " \
         "[#{queries.map { lean_query(_1) }.join(', ')}], " \
         "some [#{outcomes.join(', ')}]⟩"
  [decls, queries, observed, side]
end

lean_checks = []

# 1 & 2. const_source_location(:RATE) and const_source_location("RATE")
[[:sym, ":RATE"], [:str, '"RATE"']].each do |tag, arg_text|
  src = <<~RUBY
    class Jam
    end
    class Tea
      RATE = 7
      def value
        RATE
      end
      def locate
        Tea.const_source_location(#{arg_text})
      end
    end
  RUBY
  rbs = <<~RBS
    class Jam
    end
    class Tea
      RATE: Integer
      def value: () -> Integer
      def locate: () -> [String, Integer]?
    end
  RBS

  run_cli(src, rbs, ["move-constant", "Tea::RATE", "Jam"], refusal: "names RATE by a literal")
  run_cli(src, rbs, ["inline-constant", "Tea::RATE"], refusal: "names RATE by a literal")

  forced_move = <<~RUBY
    class Jam
      RATE = 7
    end
    class Tea
      def value
        Jam::RATE
      end
      def locate
        Tea.const_source_location(#{arg_text})
      end
    end
  RUBY
  forced_inline = <<~RUBY
    class Jam
    end
    class Tea
      def value
        7
      end
      def locate
        Tea.const_source_location(#{arg_text})
      end
    end
  RUBY

  _, _, ob_orig, side_orig = lean_side(src, %i[value locate])
  _, _, ob_move, side_move = lean_side(forced_move, %i[value locate])
  _, _, ob_inl, side_inl = lean_side(forced_inline, %i[value locate])
  abort "expected [7, ['lib/tea.rb', 4]], got #{ob_orig.inspect}" unless ob_orig == [7, ["lib/tea.rb", 4]]
  abort "expected forced move to yield nil location, got #{ob_move.inspect}" unless ob_move == [7, nil]
  abort "expected forced inline to yield nil location, got #{ob_inl.inspect}" unless ob_inl == [7, nil]

  lean_checks << "theorem move_csl_#{tag}_rejected : check #{side_orig} #{side_move} = false := by decide"
  lean_checks << "theorem inline_csl_#{tag}_rejected : check #{side_orig} #{side_inl} = false := by decide"
end

# 3. defined?(Tea::RATE) with move-constant and inline-constant
src_def = <<~RUBY
  class Jam
  end
  class Tea
    RATE = 7
    def value
      RATE
    end
    def check
      defined?(Tea::RATE)
    end
  end
RUBY
rbs_def = <<~RBS
  class Jam
  end
  class Tea
    RATE: Integer
    def value: () -> Integer
    def check: () -> String?
  end
RBS

run_cli(src_def, rbs_def, ["move-constant", "Tea::RATE", "Jam"], refusal: "defined? observes RATE")
run_cli(src_def, rbs_def, ["inline-constant", "Tea::RATE"], refusal: "defined? observes RATE")

forced_move_def = <<~RUBY
  class Jam
    RATE = 7
  end
  class Tea
    def value
      Jam::RATE
    end
    def check
      defined?(Tea::RATE)
    end
  end
RUBY
forced_inline_def = <<~RUBY
  class Jam
  end
  class Tea
    def value
      7
    end
    def check
      defined?(7)
    end
  end
RUBY

_, _, ob_def_orig, side_def_orig = lean_side(src_def, %i[value check])
_, _, ob_def_move, side_def_move = lean_side(forced_move_def, %i[value check])
_, _, ob_def_inl, side_def_inl = lean_side(forced_inline_def, %i[value check])
abort "expected [7, 'constant'], got #{ob_def_orig.inspect}" unless ob_def_orig == [7, "constant"]
abort "expected [7, nil], got #{ob_def_move.inspect}" unless ob_def_move == [7, nil]
abort "expected [7, 'expression'], got #{ob_def_inl.inspect}" unless ob_def_inl == [7, "expression"]

lean_checks << "theorem move_defined_rejected : check #{side_def_orig} #{side_def_move} = false := by decide"
lean_checks << "theorem inline_defined_rejected : check #{side_def_orig} #{side_def_inl} = false := by decide"

# 4. Passing controls without observers (both move-constant and inline-constant)
src_ctrl = <<~RUBY
  class Jam
  end
  class Tea
    RATE = 7
    def value
      RATE
    end
  end
RUBY
rbs_ctrl = <<~RBS
  class Jam
  end
  class Tea
    RATE: Integer
    def value: () -> Integer
  end
RBS

written_move, = run_cli(src_ctrl, rbs_ctrl, ["move-constant", "Tea::RATE", "Jam"])
written_inline, = run_cli(src_ctrl, rbs_ctrl, ["inline-constant", "Tea::RATE"])

_, _, ob_ctrl_orig, side_ctrl_orig = lean_side(src_ctrl, [:value])
_, _, ob_ctrl_move, side_ctrl_move = lean_side(written_move, [:value])
_, _, ob_ctrl_inl, side_ctrl_inl = lean_side(written_inline, [:value])
abort "control move changed CRuby result" unless ob_ctrl_orig == [7] && ob_ctrl_move == [7]
abort "control inline changed CRuby result" unless ob_ctrl_inl == [7]

lean_checks << "theorem control_move_accepted : check #{side_ctrl_orig} #{side_ctrl_move} = true := by decide"
lean_checks << "theorem control_inline_accepted : check #{side_ctrl_orig} #{side_ctrl_inl} = true := by decide"

# 5. Missing and fabricated observation negative controls in Lean
lean_checks << 'theorem missing_obs_rejected : agrees ⟨[], [.sourceLocation "Tea" "RATE"], none⟩ = false := by decide'
lean_checks << 'theorem fabricated_loc_rejected : agrees ⟨[], [.sourceLocation "Tea" "RATE"], some [.loc (some ("lib/tea.rb", 4))]⟩ = false := by decide'
lean_checks << 'theorem fabricated_defined_rejected : agrees ⟨[], [.definedLiteral], some [.tag (some "constant")]⟩ = false := by decide'

proof = <<~LEAN
  import ConstantObserver
  open ConstantObserver

  #{lean_checks.join("\n")}
LEAN

DirectShop.replay(proof, true)
puts "Verified move-constant and inline-constant against const_source_location and defined?: 6 CLI refusals with forced CRuby/Lean counterexamples, 2 passing controls, and 3 fabricated-observation rejections."
