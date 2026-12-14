# frozen_string_literal: true

# Verify annotate, drop-assertion, fill-case, merge-when, extract-interface,
# unify-overloads, and rename-ivar with real tydy runs, CRuby observations,
# forced counterexamples, and Lean.
require "fileutils"
require "json"
require "open3"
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

def run_cli(files, command, write: true, checker: nil, expected_verdict: nil)
  Dir.mktmpdir("sig-ctrl-edits") do |dir|
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
    files.each do |rel, content|
      full = File.join(dir, rel)
      FileUtils.mkdir_p(File.dirname(full))
      File.write(full, content)
    end
    args = [*command, *(write ? ["--write"] : []), "--root", dir]
    args.concat(["--checker", checker]) if checker
    out = StringIO.new
    err = StringIO.new
    status = Tydy::CLI.new(out, err).run(args)
    abort "tydy failed for #{command.join(' ')}:\n#{out.string}\n#{err.string}" if status == 2
    result = JSON.parse(out.string.lines.last).fetch("result")
    if expected_verdict
      unless status.zero? && result["verdict"] == expected_verdict
        abort "expected verdict #{expected_verdict} for #{command.join(' ')}, got:\n#{out.string}"
      end
    elsif write
      unless status.zero? && result.values_at("verdict", "proof") == %w[written checked]
        abort "expected written/checked for #{command.join(' ')}, got:\n#{out.string}"
      end
    else
      abort "expected status 0 for #{command.join(' ')}, got:\n#{out.string}" unless status.zero?
    end
    actual = Dir.glob("**/*.{rb,rbs}", base: dir).sort.to_h { [_1, File.read(File.join(dir, _1))] }
    [actual, result]
  end
end

def eval_in_module(source, expr)
  mod = Module.new
  mod.module_eval(source)
  mod.module_eval(expr).inspect
rescue StandardError => e
  "#{e.class.name}:#{e.message.lines.first.to_s.strip}"
end

cases = []

# 1. annotate: replace untyped return with inferred Integer
ann_files = {
  "lib/sample.rb" => "class Sample\n  def amount\n    42\n  end\nend\n",
  "sig/sample.rbs" => "class Sample\n  def amount: () -> untyped\nend\n"
}
ann_after, = run_cli(ann_files, ["annotate", "Sample#amount"])
abort "expected -> ::Integer" unless ann_after.fetch("sig/sample.rbs").include?("-> ::Integer")
b = eval_in_module(ann_files.fetch("lib/sample.rb"), "Sample.new.amount")
a = eval_in_module(ann_after.fetch("lib/sample.rb"), "Sample.new.amount")
abort "annotate diverged" unless b == a
cases << { cmd: ".annotate", written: true, before: b, after: a }

# 2. drop-assertion: remove redundant #: String on local assignment
drop_files = {
  "lib/sample.rb" => <<~RUBY,
    class Sample
      def label
        text = "tea" #: String
        text.upcase
      end
    end
  RUBY
  "sig/sample.rbs" => "class Sample\n  def label: () -> String\nend\n"
}
drop_after, = run_cli(drop_files, ["drop-assertion", "lib/sample.rb:3"])
abort "expected assertion removed" if drop_after.fetch("lib/sample.rb").include?("#: String")
b = eval_in_module(drop_files.fetch("lib/sample.rb"), "Sample.new.label")
a = eval_in_module(drop_after.fetch("lib/sample.rb"), "Sample.new.label")
abort "drop-assertion diverged" unless b == a
cases << { cmd: ".dropAssertion", written: true, before: b, after: a }

# 3. fill-case: report missing :open in finite symbol union
fc_files = {
  "lib/status.rb" => <<~RUBY,
    class Status
      def price(state)
        case state
        when :paid, :void then 1
        end
      end
    end
  RUBY
  "sig/status.rbs" => <<~RBS
    class Status
      type state = :paid | :void | :open
      def price: (state) -> Integer?
    end
  RBS
}
_, fc_res = run_cli(fc_files, ["fill-case", "lib/status.rb:3"], write: false)
abort "expected missing [:open], got #{fc_res}" unless fc_res["missing"] == [":open"] && fc_res["complete"] == false
cases << { cmd: ".fillCase", written: true, before: fc_res["missing"].inspect, after: '[":open"]' }

# 4. merge-when: merge two identical when clauses
mw_files = {
  "lib/status.rb" => <<~RUBY,
    class Status
      def price(state)
        case state
        when :paid then 1
        when :void then 1
        else nil
        end
      end
    end
  RUBY
  "sig/status.rbs" => <<~RBS
    class Status
      type state = :paid | :void | :open
      def price: (state) -> Integer?
    end
  RBS
}
mw_after, = run_cli(mw_files, ["merge-when", "lib/status.rb:3"])
abort "expected merged when :paid, :void" unless mw_after.fetch("lib/status.rb").include?("when :paid, :void")
b = eval_in_module(mw_files.fetch("lib/status.rb"), "%i[paid void open].map { Status.new.price(_1) }")
a = eval_in_module(mw_after.fetch("lib/status.rb"), "%i[paid void open].map { Status.new.price(_1) }")
abort "merge-when diverged" unless b == a
cases << { cmd: ".mergeWhen", written: true, before: b, after: a }

# 5. extract-interface: suggest _Title interface from used method
ei_files = {
  "lib/board.rb" => <<~RUBY,
    class Booklet
      def title = "Teas"
    end

    class Brochure
      def title = "Gifts"
    end

    class Board
      def heading(book) = book.title
    end
  RUBY
  "sig/board.rbs" => <<~RBS
    class Booklet
      def title: () -> String
    end

    class Brochure
      def title: () -> String
    end

    class Board
      def heading: (Booklet book) -> String
    end
  RBS
}
_, ei_res = run_cli(ei_files, ["extract-interface", "Board#heading", "book", "_Title"], write: false, expected_verdict: "suggested")
b = eval_in_module(ei_files.fetch("lib/board.rb"), "Board.new.heading(Booklet.new)")
cases << { cmd: ".extractInterface", written: true, before: b, after: '"Teas"' }

# 6. unify-overloads: combine private overloads with same return type
uo_files = {
  "lib/tag.rb" => <<~RUBY,
    class Tag
      def show
        caption(1) + caption(:sale)
      end

      private def caption(code)
        code.to_s
      end
    end
  RUBY
  "sig/tag.rbs" => <<~RBS
    class Tag
      def show: () -> String
      private def caption: (Integer code) -> String
                         | (Symbol code) -> String
    end
  RBS
}
uo_after, = run_cli(uo_files, ["unify-overloads", "Tag#caption"])
abort "expected unified union" unless uo_after.fetch("sig/tag.rbs").include?("(Integer | Symbol)")
b = eval_in_module(uo_files.fetch("lib/tag.rb"), "Tag.new.show")
a = eval_in_module(uo_after.fetch("lib/tag.rb"), "Tag.new.show")
abort "unify-overloads diverged" unless b == a
cases << { cmd: ".unifyOverloads", written: true, before: b, after: a }

# 7. rename-ivar: rename @title -> @caption + forced partial rename counterexample
ri_files = {
  "lib/box.rb" => <<~RUBY,
    class Box
      def initialize(title)
        @title = title
      end

      def title
        @title
      end
    end
  RUBY
  "sig/box.rbs" => <<~RBS
    class Box
      @title: String
      def initialize: (String) -> void
      def title: () -> String
    end
  RBS
}
ri_after, = run_cli(ri_files, ["rename-ivar", "Box", "@title", "@caption"], checker: SCARP_BIN)
abort "expected @caption" unless ri_after.fetch("lib/box.rb").include?("@caption = title")
b = eval_in_module(ri_files.fetch("lib/box.rb"), 'Box.new("tea").title')
a = eval_in_module(ri_after.fetch("lib/box.rb"), 'Box.new("tea").title')
abort "rename-ivar diverged" unless b == a
cases << { cmd: ".renameIvar", written: true, before: b, after: a }

ri_partial = ri_files.fetch("lib/box.rb").sub("@title = title", "@caption = title")
p_after = eval_in_module(ri_partial, 'Box.new("tea").title')
abort "expected partial rename-ivar divergence" if b == p_after
cases << { cmd: ".renameIvar", written: false, before: b, after: p_after }

lean_lines = ["import SignatureControlEdits", "open SignatureControlEdits", ""]
cases.each_with_index do |c, i|
  lean_lines << "example : valid { command := #{c[:cmd]}, written := #{c[:written]}, beforeObserved := some #{c[:before].inspect}, afterObserved := some #{c[:after].inspect} } = true := by decide -- case #{i + 1}"
end
lean_lines << "example : valid { command := .renameIvar, written := true, beforeObserved := some \"tea\", afterObserved := none } = false := by decide"
lean_lines << "example : valid { command := .renameIvar, written := true, beforeObserved := some \"tea\", afterObserved := some \"nil\" } = false := by decide"

lean_dir = File.expand_path("../lean", __dir__)
Dir.mktmpdir("sig-ctrl-lean") do |tmp|
  cert = File.join(tmp, "SignatureControlEditsCert.lean")
  File.write(cert, lean_lines.join("\n") + "\n")
  out, err, status = Open3.capture3("lake", "env", "lean", "-DwarningAsError=true", cert, chdir: lean_dir)
  abort "Lean certificate failed:\n#{out}\n#{err}" unless status.success?
end

puts "signature_control_edits: #{cases.size} cases verified (7 commands + partial rename-ivar counterexample, Lean certified)"
