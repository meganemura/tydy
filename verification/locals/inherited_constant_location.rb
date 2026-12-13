# frozen_string_literal: true

# Replay extract-local and inline-local against an inherited
# `::Tray.const_source_location(:MARKER)` query. The CLI may write only
# when the receiver declares nothing and its one superclass, opened
# earlier in the same file, holds the only declaration. Prepended and
# included modules, autoload and const_set are refused, and CRuby shows
# why. Lean recomputes the selected declaration and its line from the
# bytes and rejects a wrong declaration or a missing observation.
require_relative "../support/direct_shop"

module InheritedConstantLocation
  module_function

  FILE = "lib/ticket.rb"
  PARENT_FILE = "lib/parent.rb"
  LEAN_FILE = "ConstantLocationShop.lean"
  # The strings stay unfrozen: each declaration is a distinct object, so
  # identity shows which one const_get selected while the values are equal.
  MIXIN = <<~'RUBY'
    module Mixin
      MARKER = String.new("same")
    end
  RUBY
  USE = <<~'RUBY'.gsub(/^/, "  ")
    def use(value) = value
    def value
      use(1)
    end
  RUBY
  IDENTIFY = "cannot identify the declaration for const_source_location in lib/ticket.rb"
  MOVES = "const_source_location in lib/ticket.rb can observe a moved source line"
  QUERY = "  def position = ::Tray.const_source_location(:MARKER)\n"

  # name => [Ruby source, refusal (nil when written), owner CRuby reports, line change of a forced edit]
  CASES = {
    inherited: [<<~RUBY, nil, "Parent", 0],
      class Parent # 🍵
        MARKER = String.new("same")
      end
      class Tray < Parent
      #{USE}#{QUERY}end
    RUBY
    inherited_moved: [<<~RUBY, MOVES, "Parent", 1],
      class Parent # 🍵
      #{USE}  MARKER = String.new("same")
      end
      class Tray < Parent
      #{QUERY}end
    RUBY
    receiver_own: [<<~RUBY, nil, "Tray", 0],
      class Parent # 🍵
        def use(value) = value
      end
      class Tray < Parent
        MARKER = String.new("same")
      #{QUERY}end
      class Parent
        def value
          use(1)
        end
        MARKER = String.new("same")
      end
    RUBY
    receiver_own_moved: [<<~RUBY, MOVES, "Tray", 1],
      class Parent # 🍵
        MARKER = String.new("same")
      end
      class Tray < Parent
      #{USE}  MARKER = String.new("same")
      #{QUERY}end
    RUBY
    receiver_own_included: [<<~RUBY, IDENTIFY, "Tray", 0],
      #{MIXIN}class Parent # 🍵
        def use(value) = value
      end
      class Tray < Parent
        include Mixin
        MARKER = String.new("same")
      #{QUERY}end
      class Parent
        def value
          use(1)
        end
        MARKER = String.new("same")
      end
    RUBY
    prepended: [<<~RUBY, IDENTIFY, "Parent", 1],
      #{MIXIN}class Parent # 🍵
        prepend Mixin
      #{USE}  MARKER = String.new("same")
      end
      class Tray < Parent
      #{QUERY}end
    RUBY
    prepended_control: [<<~RUBY, IDENTIFY, "Parent", 0],
      #{MIXIN}class Parent # 🍵
        prepend Mixin
        MARKER = String.new("same")
      #{USE}end
      class Tray < Parent
      #{QUERY}end
    RUBY
    included: [<<~RUBY, IDENTIFY, "Mixin", 0],
      #{MIXIN}class Parent # 🍵
        MARKER = String.new("same")
      end
      class Tray < Parent
        include Mixin
      #{USE}#{QUERY}end
    RUBY
    reopened: [<<~RUBY, IDENTIFY, "Parent", 0],
      class Parent # 🍵
        MARKER = String.new("same")
      end
      class Tray < Parent
      #{USE}#{QUERY}end
      class Tray
      end
    RUBY
    autoloaded: [<<~RUBY, IDENTIFY, "autoload", 1],
      class Parent # 🍵
        MARKER = String.new("same")
      end
      class Tray < Parent
      #{USE}#{QUERY}end
      Tray.autoload(:MARKER, "lib/missing_marker")
    RUBY
    rebound: [<<~RUBY, IDENTIFY, "const_set", 1],
      class Parent # 🍵
        MARKER = String.new("same")
      end
      class Tray < Parent
      #{USE}#{QUERY}end
      Tray.const_set(:MARKER, String.new("same"))
    RUBY
    two_step: [<<~RUBY, nil, "Parent", 0],
      class Parent # 🍵
        MARKER = String.new("same")
      end
      class Middle < Parent
      end
      class Tray < Middle
      #{USE}#{QUERY}end
    RUBY
    two_step_moved: [<<~RUBY, MOVES, "Parent", 1],
      class Parent # 🍵
      #{USE}  MARKER = String.new("same")
      end
      class Middle < Parent
      end
      class Tray < Middle
      #{QUERY}end
    RUBY
    two_step_middle_included: [<<~RUBY, IDENTIFY, "Mixin", 0],
      #{MIXIN}class Parent # 🍵
        MARKER = String.new("same")
      end
      class Middle < Parent
        include Mixin
      end
      class Tray < Middle
      #{USE}#{QUERY}end
    RUBY
    two_step_middle_reopened: [<<~RUBY, IDENTIFY, "Parent", 0]
      class Parent # 🍵
        MARKER = String.new("same")
      end
      class Middle < Parent
      end
      class Tray < Middle
      #{USE}#{QUERY}end
      class Middle
      end
    RUBY
  }.freeze

  # Cross-file layouts: [parent Ruby, child Ruby, edited file, refusal, owner, file CRuby reports, delta]
  CROSS_FILE_CASES = {
    cross_file: [
      "class Parent # 🍵\n  MARKER = String.new(\"same\")\nend\n",
      "require_relative \"parent\"\nclass Tray < Parent\n#{USE}#{QUERY}end\n",
      FILE, nil, "Parent", PARENT_FILE, 0
    ],
    cross_file_missing_require: [
      "class Parent # 🍵\n  MARKER = String.new(\"same\")\nend\n",
      "class Tray < Parent\n#{USE}#{QUERY}end\n",
      FILE, IDENTIFY, "Parent", PARENT_FILE, 0
    ],
    cross_file_reversed_require: [
      "class Parent # 🍵\n  MARKER = String.new(\"same\")\nend\n",
      "class Tray < Parent\n#{USE}#{QUERY}end\nrequire_relative \"parent\"\n",
      FILE, IDENTIFY, "Parent", PARENT_FILE, 0
    ],
    cross_file_included: [
      "class Parent # 🍵\n  MARKER = String.new(\"same\")\nend\n",
      "require_relative \"parent\"\n#{MIXIN}class Tray < Parent\n  include Mixin\n#{USE}#{QUERY}end\n",
      FILE, IDENTIFY, "Mixin", FILE, 0
    ],
    cross_file_parent_moved: [
      "class Parent # 🍵\n#{USE}  MARKER = String.new(\"same\")\nend\n",
      "require_relative \"parent\"\nclass Tray < Parent\n#{QUERY}end\n",
      PARENT_FILE, MOVES, "Parent", PARENT_FILE, 1
    ]
  }.freeze

  def signature(source)
    mixin = source.start_with?("module Mixin") ? "module Mixin\n  MARKER: String\nend\n" : ""
    use = "  def use: (Integer) -> Integer\n  def value: () -> Integer\n"
    parent_uses = source.scan(/class Parent.*?^end/m).join.include?("def use")
    tray_marker = source.scan(/class Tray.*?^end/m).join.include?("MARKER =") ? "  MARKER: String\n" : ""
    has_middle = source.include?("class Middle < Parent")
    middle = has_middle ? "class Middle < Parent\nend\n" : ""
    tray_super = has_middle ? "Middle" : "Parent"
    mixin + "class Parent\n  MARKER: String\n#{parent_uses ? use : ''}end\n#{middle}" \
      "class Tray < #{tray_super}\n#{tray_marker}#{parent_uses ? '' : use}  def position: () -> [String, Integer]?\nend\n"
  end

  # Direct `NAME = ...` statements in top-level class and module bodies.
  def declarations(text)
    tree = Prism.parse(text)
    raise tree.errors.inspect unless tree.success?
    tree.value.statements.body.flat_map do |node|
      next [] unless node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
      Array(node.body&.body).filter_map do |statement|
        next unless statement.is_a?(Prism::ConstantWriteNode) && statement.name == :MARKER
        { owner: node.constant_path.slice, offset: statement.name_loc.start_offset, line: statement.name_loc.start_line }
      end
    end
  end

  # The owner of the declaration on a reported line, or the call that bound it.
  def site(text, line)
    found = declarations(text).select { _1[:line] == line }.map { _1[:owner] }
    calls = Prism.parse(text).value.statements.body.grep(Prism::CallNode).select { _1.location.start_line == line }
    found += calls.map { _1.name.to_s }
    raise "source line did not identify a unique declaration" unless found.one?
    found.first
  end

  def observe(text)
    program = <<~'RUBY'
      eval(STDIN.read, TOPLEVEL_BINDING, "lib/ticket.rb", 1)
      location = Tray.new.position
      ancestors = Tray.ancestors.take_while { _1 != Object }.map(&:name)
      selected = begin
        value = Tray.const_get(:MARKER)
        ancestors.find { Object.const_get(_1).const_defined?(:MARKER, false) && Object.const_get(_1)::MARKER.equal?(value) }
      rescue LoadError
        "unloaded"
      end
      puts JSON.generate([Tray.new.value, location, ancestors, selected])
    RUBY
    output, error, status = Open3.capture3(Gem.ruby, "-rjson", "-e", program, stdin_data: text)
    raise error unless status.success?
    value, location, ancestors, selected = JSON.parse(output)
    raise "unexpected Ruby result" unless value == 1 && location&.first == FILE
    { owner: site(text, location.last), line: location.last, ancestors:, selected: }
  end

  def replacement(text, span, content)
    { kept_before: text.byteslice(0...span.begin), inserted: content, suffix: text.byteslice(span.end..) }
  end

  def written(step)
    step.values_at(:kept_before, :inserted, :suffix).join
  end

  # The same two replacements extract-local plans, applied by hand so a
  # refused edit can still be observed.
  def forced(source)
    call = Prism.parse(source).value.breadth_first_search { _1.is_a?(Prism::CallNode) && _1.name == :use }
    argument = call.arguments.arguments.fetch(0).location
    intermediate = written(replacement(source, argument.start_offset...argument.end_offset, "saved"))
    offset = source.byteslice(0...call.location.start_offset).b.rindex("\n") + 1
    [written(replacement(intermediate, offset...offset, "    saved = 1\n")), argument.start_line]
  end

  def experiment(name, source, refusal, owner, delta)
    sig = signature(source)
    candidate, line = forced(source)
    args = ["extract-local", "#{FILE}:#{line}", "1", "saved"]
    checker = (path = ENV["SCARP"] || ENV["TYDY_TEST_CHECKER"]) ? ["--checker", path] : []
    actual, after_sig = DirectShop.ticket_edit(source, sig, args, refusal, checker:)
    raise "unexpected Ruby or RBS bytes" unless actual == (refusal ? source : candidate) && after_sig == sig
    unless refusal
      restored, = DirectShop.ticket_edit(actual, sig, ["inline-local", "#{FILE}:#{line}"], nil, checker:)
      raise "inverse did not recover the Ruby" unless restored == source
    end
    before, after = [source, candidate].map { observe(_1) }
    raise "#{name}: CRuby reported #{before[:owner]}" unless before[:owner] == owner && after[:owner] == owner
    raise "#{name}: unexpected line change" unless after[:line] - before[:line] == delta
    raise "#{name}: ancestry changed" unless before[:ancestors] == after[:ancestors]
    { name:, source:, candidate:, before:, after: }
  end

  def observe_files(parent_text, child_text, preload_parent: false)
    Dir.mktmpdir("ticket_obs") do |dir|
      Dir.mkdir(File.join(dir, "lib"))
      File.write(File.join(dir, PARENT_FILE), parent_text)
      File.write(File.join(dir, FILE), child_text)
      program = <<~'RUBY'
        require_relative "lib/parent" if ENV["PRELOAD_PARENT"] == "1"
        require_relative "lib/ticket"
        location = Tray.new.position
        ancestors = Tray.ancestors.take_while { _1 != Object }.map(&:name)
        puts JSON.generate([Tray.new.value, location, ancestors])
      RUBY
      env = preload_parent ? { "PRELOAD_PARENT" => "1" } : {}
      output, error, status = Open3.capture3(env, Gem.ruby, "-rjson", "-e", program, chdir: dir)
      raise error unless status.success?
      value, location, ancestors = JSON.parse(output)
      reported_file = location&.first&.delete_prefix("#{File.realpath(dir)}/")&.delete_prefix("#{dir}/")
      raise "unexpected Ruby result: #{[value, location].inspect}" unless value == 1 && [FILE, PARENT_FILE].include?(reported_file)
      text = reported_file == PARENT_FILE ? parent_text : child_text
      { owner: site(text, location.last), file: reported_file, line: location.last, ancestors: }
    end
  end

  def experiment_cross_file(name, parent_src, child_src, edited_file, refusal, owner, expected_file, delta)
    sig = signature(parent_src + child_src)
    edited_src = edited_file == PARENT_FILE ? parent_src : child_src
    candidate_edited, line = forced(edited_src)
    parent_after = edited_file == PARENT_FILE ? candidate_edited : parent_src
    child_after = edited_file == FILE ? candidate_edited : child_src
    checker = (path = ENV["SCARP"] || ENV["TYDY_TEST_CHECKER"]) ? ["--checker", path] : []
    Dir.mktmpdir("ticket_cross") do |dir|
      %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
      FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
      File.write(File.join(dir, PARENT_FILE), parent_src)
      File.write(File.join(dir, FILE), child_src)
      File.write(File.join(dir, "sig/ticket.rbs"), sig)
      out = StringIO.new
      status = Tydy::CLI.new(out, $stderr).run(["extract-local", "#{edited_file}:#{line}", "1", "saved", "--write", "--root", dir, *checker])
      result = JSON.parse(out.string.lines.last).fetch("result")
      if refusal
        abort out.string unless status == 1 && result["verdict"] == "refused" && out.string.include?(refusal)
        abort "refusal edited files" unless File.read(File.join(dir, PARENT_FILE)) == parent_src && File.read(File.join(dir, FILE)) == child_src
      else
        abort out.string unless status.zero? && result.values_at("verdict", "proof") == %w[written checked]
        abort "unexpected write" unless File.read(File.join(dir, PARENT_FILE)) == parent_after && File.read(File.join(dir, FILE)) == child_after
        out2 = StringIO.new
        status2 = Tydy::CLI.new(out2, $stderr).run(["inline-local", "#{edited_file}:#{line}", "--write", "--root", dir, *checker])
        result2 = JSON.parse(out2.string.lines.last).fetch("result")
        abort out2.string unless status2.zero? && result2.values_at("verdict", "proof") == %w[written checked]
        abort "inverse did not recover" unless File.read(File.join(dir, PARENT_FILE)) == parent_src && File.read(File.join(dir, FILE)) == child_src
      end
    end
    preload = name == :cross_file_missing_require || name == :cross_file_reversed_require
    before = observe_files(parent_src, child_src, preload_parent: preload)
    after = observe_files(parent_after, child_after, preload_parent: preload)
    raise "#{name}: CRuby reported #{before.inspect}" unless before[:owner] == owner && after[:owner] == owner && before[:file] == expected_file && after[:file] == expected_file
    raise "#{name}: unexpected line change" unless after[:line] - before[:line] == delta
    raise "#{name}: ancestry changed" unless before[:ancestors] == after[:ancestors]
    { name:, parent_before: parent_src, child_before: child_src, parent_after:, child_after:, before:, after: }
  end

  def term(text) = "bytes #{text.to_json}"

  def decl(row, file = FILE) = "⟨#{row[:owner].to_json}, \"MARKER\", #{file.to_json}, #{row[:offset]}⟩"

  def side(text, chosen, observed)
    inventory = declarations(text).map { decl(_1) }.join(", ")
    observation = observed ? "some (#{FILE.to_json}, #{observed})" : "none"
    "{ inventory := [#{inventory}], files := fun _ => #{term(text)}, chosen := #{chosen}, observed := #{observation} }"
  end

  def side_files(parent_text, child_text, chosen, observed_file, observed_line)
    inventory = (declarations(parent_text).map { decl(_1, PARENT_FILE) } + declarations(child_text).map { decl(_1, FILE) }).join(", ")
    observation = observed_line ? "some (#{observed_file.to_json}, #{observed_line})" : "none"
    files = "fun f => if f == #{PARENT_FILE.to_json} then #{term(parent_text)} else #{term(child_text)}"
    "{ inventory := [#{inventory}], files := #{files}, chosen := #{chosen}, observed := #{observation} }"
  end

  def chosen(text, owner, file = FILE) = decl(declarations(text).find { _1[:owner] == owner }, file)

  # A claim that a bad input passes the checker. `decide` must refute it.
  def claim(name, order, before, after)
    "theorem #{name} : check #{order.to_json} \"MARKER\" (#{before}) (#{after}) = true := by decide\n"
  end

  def certificate(records)
    inherited = records.fetch(:inherited)
    source, candidate = inherited.values_at(:source, :candidate)
    order = inherited.dig(:before, :ancestors)
    raise "the source and CRuby disagree on the ancestry" unless order == %w[Tray Parent]
    b = side(source, chosen(source, "Parent"), inherited.dig(:before, :line))
    a = side(candidate, chosen(candidate, "Parent"), inherited.dig(:after, :line))

    own = records.fetch(:receiver_own)
    own_s, own_c = own.values_at(:source, :candidate)
    own_order = own.dig(:before, :ancestors)
    raise "the source and CRuby disagree on the receiver-own ancestry" unless own_order == %w[Tray Parent]
    own_b = side(own_s, chosen(own_s, "Tray"), own.dig(:before, :line))
    own_a = side(own_c, chosen(own_c, "Tray"), own.dig(:after, :line))

    cross = records.fetch(:cross_file)
    cross_order = cross.dig(:before, :ancestors)
    raise "the source and CRuby disagree on the cross-file ancestry" unless cross_order == %w[Tray Parent]
    cross_b = side_files(cross[:parent_before], cross[:child_before], chosen(cross[:parent_before], "Parent", PARENT_FILE),
                         cross.dig(:before, :file), cross.dig(:before, :line))
    cross_a = side_files(cross[:parent_after], cross[:child_after], chosen(cross[:parent_after], "Parent", PARENT_FILE),
                         cross.dig(:after, :file), cross.dig(:after, :line))

    two = records.fetch(:two_step)
    two_s, two_c = two.values_at(:source, :candidate)
    two_order = two.dig(:before, :ancestors)
    raise "the source and CRuby disagree on the two-step ancestry" unless two_order == %w[Tray Middle Parent]
    two_b = side(two_s, chosen(two_s, "Parent"), two.dig(:before, :line))
    two_a = side(two_c, chosen(two_c, "Parent"), two.dig(:after, :line))
    <<~LEAN
      -- Generated by verification/locals/inherited_constant_location.rb --emit-lean.
      import ConstantLocation

      namespace ConstantLocationShop
      open ConstantLocation
      set_option maxRecDepth 8000

      def bytes (text : String) : List UInt8 := text.toUTF8.data.toList
      def order : List String := #{order.to_json}
      def before : Side := #{b}
      def after : Side := #{a}

      theorem inherited_order : select order "MARKER" before.inventory = select ["Parent"] "MARKER" before.inventory := by decide
      theorem accepted : check order "MARKER" before after = true := by decide
      theorem preserves : before.observed = after.observed := (preserved order "MARKER" before after accepted).1
      theorem no_observation : agrees order "MARKER" { before with observed := none } = false :=
        missing order "MARKER" _ rfl

      def receiver_own_before : Side := #{own_b}
      def receiver_own_after : Side := #{own_a}

      theorem receiver_own_order : select order "MARKER" receiver_own_before.inventory = some receiver_own_before.chosen := by decide
      theorem receiver_own_accepted : check order "MARKER" receiver_own_before receiver_own_after = true := by decide
      theorem receiver_own_preserves : receiver_own_before.observed = receiver_own_after.observed :=
        (preserved order "MARKER" receiver_own_before receiver_own_after receiver_own_accepted).1

      def cross_file_before : Side := #{cross_b}
      def cross_file_after : Side := #{cross_a}

      theorem cross_file_accepted : check order "MARKER" cross_file_before cross_file_after = true := by decide
      theorem cross_file_preserves : cross_file_before.observed = cross_file_after.observed :=
        (preserved order "MARKER" cross_file_before cross_file_after cross_file_accepted).1

      def two_step_order : List String := #{two_order.to_json}
      def two_step_before : Side := #{two_b}
      def two_step_after : Side := #{two_a}

      theorem two_step_skip : select two_step_order "MARKER" two_step_before.inventory = select ["Parent"] "MARKER" two_step_before.inventory := by decide
      theorem two_step_accepted : check two_step_order "MARKER" two_step_before two_step_after = true := by decide
      theorem two_step_preserves : two_step_before.observed = two_step_after.observed :=
        (preserved two_step_order "MARKER" two_step_before two_step_after two_step_accepted).1

      end ConstantLocationShop
    LEAN
  end

  # Inputs the checker must refuse: a missing observation, a declaration
  # other than the selected one, a moved line, and the prepend layouts where
  # the ancestry selects Mixin but CRuby's location names Parent.
  def rejected(records)
    inherited, moved, own, own_moved = records.values_at(:inherited, :inherited_moved, :receiver_own, :receiver_own_moved)
    cross, cross_moved = records.values_at(:cross_file, :cross_file_parent_moved)
    two, two_moved = records.values_at(:two_step, :two_step_moved)
    s, c = inherited.values_at(:source, :candidate)
    forged = "{ (#{chosen(s, 'Parent')} : Decl) with offset := 0 }"
    claims = [
      claim("missing_after", %w[Tray Parent], side(s, chosen(s, "Parent"), inherited.dig(:before, :line)), side(c, chosen(c, "Parent"), nil)),
      claim("wrong_declaration", %w[Tray Parent], side(s, forged, 1), side(s, forged, 1)),
      claim("moved", %w[Tray Parent], side(moved[:source], chosen(moved[:source], "Parent"), moved.dig(:before, :line)),
            side(moved[:candidate], chosen(moved[:candidate], "Parent"), moved.dig(:after, :line))),
      claim("receiver_own_moved", %w[Tray Parent], side(own_moved[:source], chosen(own_moved[:source], "Tray"), own_moved.dig(:before, :line)),
            side(own_moved[:candidate], chosen(own_moved[:candidate], "Tray"), own_moved.dig(:after, :line))),
      claim("receiver_own_wrong_owner", %w[Tray Parent], side(own[:source], chosen(own[:source], "Parent"), own.dig(:before, :line)),
            side(own[:candidate], chosen(own[:candidate], "Parent"), own.dig(:after, :line))),
      claim("cross_file_parent_moved", %w[Tray Parent],
            side_files(cross_moved[:parent_before], cross_moved[:child_before], chosen(cross_moved[:parent_before], "Parent", PARENT_FILE),
                       cross_moved.dig(:before, :file), cross_moved.dig(:before, :line)),
            side_files(cross_moved[:parent_after], cross_moved[:child_after], chosen(cross_moved[:parent_after], "Parent", PARENT_FILE),
                       cross_moved.dig(:after, :file), cross_moved.dig(:after, :line))),
      claim("cross_file_wrong_file", %w[Tray Parent],
            side_files(cross[:parent_before], cross[:child_before], chosen(cross[:parent_before], "Parent", PARENT_FILE),
                       FILE, cross.dig(:before, :line)),
            side_files(cross[:parent_after], cross[:child_after], chosen(cross[:parent_after], "Parent", PARENT_FILE),
                       FILE, cross.dig(:after, :line))),
      claim("two_step_moved", %w[Tray Middle Parent],
            side(two_moved[:source], chosen(two_moved[:source], "Parent"), two_moved.dig(:before, :line)),
            side(two_moved[:candidate], chosen(two_moved[:candidate], "Parent"), two_moved.dig(:after, :line))),
      claim("two_step_missing_after", %w[Tray Middle Parent],
            side(two[:source], chosen(two[:source], "Parent"), two.dig(:before, :line)),
            side(two[:candidate], chosen(two[:candidate], "Parent"), nil))
    ]
    records.values_at(:prepended, :prepended_control).each do |record|
      s, c = record.values_at(:source, :candidate)
      order = record.dig(:before, :ancestors)
      raise "prepend did not reorder the ancestors" unless order == %w[Tray Mixin Parent]
      raise "const_get did not select the prepended module" unless record.dig(:before, :selected) == "Mixin"
      %w[Mixin Parent].each do |owner|
        claims << claim("#{record[:name]}_#{owner.downcase}", order,
                        side(s, chosen(s, owner), record.dig(:before, :line)), side(c, chosen(c, owner), record.dig(:after, :line)))
      end
    end
    claims
  end

  LEAN_HEADER = <<~LEAN
    import ConstantLocation
    open ConstantLocation
    set_option maxRecDepth 8000
    def bytes (text : String) : List UInt8 := text.toUTF8.data.toList
  LEAN
end

abort "usage: inherited_constant_location.rb [--emit-lean]" unless [[], ["--emit-lean"]].include?(ARGV)
records = InheritedConstantLocation::CASES.to_h do |name, args|
  [name, InheritedConstantLocation.experiment(name, *args)]
end
InheritedConstantLocation::CROSS_FILE_CASES.each do |name, args|
  records[name] = InheritedConstantLocation.experiment_cross_file(name, *args)
end
proof = InheritedConstantLocation.certificate(records)
if ARGV == ["--emit-lean"]
  print proof
  exit
end
abort "stale #{InheritedConstantLocation::LEAN_FILE}" unless proof == File.read(File.join(VerificationPaths::LEAN, InheritedConstantLocation::LEAN_FILE))
out, err, status = DirectShop.check_lean(proof)
abort "certificate failed:\n#{out}#{err}" unless status.success?
claims = InheritedConstantLocation.rejected(records)
claims.each do |claim|
  out, err, status = DirectShop.check_lean(InheritedConstantLocation::LEAN_HEADER + claim)
  abort "Lean accepted a bad input:\n#{claim}" if status.success?
  abort "unexpected Lean failure:\n#{out}#{err}" unless out.include?("is false")
end
written = InheritedConstantLocation::CASES.count { |_, c| c[1].nil? } +
  InheritedConstantLocation::CROSS_FILE_CASES.count { |_, c| c[3].nil? }
refused = InheritedConstantLocation::CASES.count { |_, c| c[1] } +
  InheritedConstantLocation::CROSS_FILE_CASES.count { |_, c| c[3] }
puts "Wrote #{written} inherited constant queries that keep their locations, refused #{refused} layouts, and Lean rejected #{claims.size} bad inputs."
