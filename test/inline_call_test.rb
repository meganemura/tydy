# frozen_string_literal: true

require_relative "test_helper"

class InlineCallTest < Minitest::Test
  include FixtureProject

  PATH = "lib/parcel_size.rb"
  SIG = "sig/parcel_size.rbs"
  COMMAND = ["inline-call", "ParcelSize#old_area", "#{PATH}:6"].freeze

  def test_bypasses_one_call_and_keeps_the_public_contract
    status, lines, = tydy(*COMMAND)
    assert_equal 0, status, lines.inspect
    assert_equal "possible", lines.last.dig("result", "verdict")
    assert_equal original(PATH), file(PATH)
    status, lines, = tydy(*COMMAND, "--write")
    assert_equal 0, status, lines.inspect
    assert_equal "checked", lines.last.dig("result", "proof")
    assert_equal original(PATH).sub("    old_area(w, h)", "    area(w, h)"), file(PATH)
    assert_equal original(SIG), file(SIG)
    scope = Module.new
    scope.module_eval(file(PATH))
    assert_equal 12, scope::ParcelSize.new.old_area(3, 4)
    assert_equal 12, scope::ParcelSize.new.side(3, 4)
    assert_equal 7, scope::EnvelopeSize.new.front(3, 4)
  end

  def test_argument_effects_and_exceptions
    tydy()
    source = file(PATH).sub("    old_area(w, h)", "    old_area(record(w), record(h))").sub("  def side", <<~RUBY.chomp)
      def record(n)
        (@log ||= []) << n
        raise ArgumentError, "negative" if n < 0
        n
      end

        def side
    RUBY
    File.write(File.join(@copy, PATH), source)
    File.write(File.join(@copy, SIG), file(SIG).sub("  def side", "  @log: Array[Integer]?\n  def record: (Integer) -> Integer\n  def side"))
    status, lines, = tydy(*COMMAND, "--write")
    assert_equal 0, status, lines.inspect
    [source, file(PATH)].each do |text|
      scope = Module.new
      scope.module_eval(text)
      size = scope::ParcelSize.new
      assert_equal 12, size.front(3, 4)
      assert_raises(ArgumentError) { size.front(-1, 9) }
      assert_equal [3, 4, -1], size.instance_variable_get(:@log)
    end
  end

  def test_rejects_non_forwarding_and_unstable_dispatch
    tydy()
    checked = Tydy::Calls.check(@copy, command: [ENV.fetch("TYDY_TEST_CHECKER", "steep")])
    hierarchy = Tydy::Hierarchy.load(checked, @copy)
    # Keep the original typing so even hazards invisible to RBS must stop
    # the source plan. All selected calls stay on their original line.
    [
      [" = area(w, h)", " = area(h, w)"],
      [" = area(w, h)", " = area(w, w)"],
      [" = area(w, h)", " = old_area(w, h)"],
      [" = area(w, h)", " = area(w, h) + 1"],
      [" = area(w, h)", " = area(w, h) { w }"],
      ["old_area(w, h) =", "old_area(w, h = 1) ="],
      ["    old_area(w, h)", "    old_area(w, h) { w }"],
      ["    old_area(w, h)", "    self.old_area(w, h)"],
      ["w * h", "caller.length"],
      ["w * h", "method(:caller).call.length"],
      ["w * h", "send(alternate_name)"],
      ["class ParcelSize", "class ParcelSize < Base"],
      ["w * h", "old_area(w, h)"],
      ["w * h", "side(w, h)"],
      ["class EnvelopeSize", "class EnvelopeSize; def self.old_area(w, h) = 0"],
      ["  def area", "  private; def area"],
      ["  def area", "  private def area"],
      ["  def area", "  def area(w, h) = 0; def area"],
      ["  def area", "  prepend Patch; def area"],
      ["  def area", "  define_method(:old_area) { 0 }; def area"],
      ["class EnvelopeSize", "class EnvelopeSize < ParcelSize"]
    ].each do |from, to|
      text = original(PATH).sub(from, to)
      refute_equal original(PATH), text
      File.write(File.join(@copy, PATH), text)
      source = Tydy::Source.new(@copy, checked.ruby_paths)
      rename = Tydy::Rename.new(Tydy::Target.parse(COMMAND[1]), "placeholder", calls: checked, hierarchy: hierarchy, source: source)
      plan = Tydy::InlineCall.new(rename, source, hierarchy, at: COMMAND[2])
      refute plan.ok?, to
      assert_empty plan.edits, to
    end
  end

  def test_only_the_selected_declaration_may_change
    tydy()
    checked = Tydy::Calls.check(@copy, command: [ENV.fetch("TYDY_TEST_CHECKER", "steep")])
    hierarchy = Tydy::Hierarchy.load(checked, @copy)
    source = Tydy::Source.new(@copy, checked.ruby_paths)
    rename = Tydy::Rename.new(Tydy::Target.parse(COMMAND[1]), "placeholder", calls: checked, hierarchy: hierarchy, source: source)
    plan = Tydy::InlineCall.new(rename, source, hierarchy, at: COMMAND[2])
    assert plan.ok?, plan.blockers.inspect
    after = Tydy::Calls.new(JSON.parse(JSON.generate(checked.json)))
    changed = after.named("old_area").find { _1.line == 6 }.data
    changed["method_name"] = "area"
    changed["method_decls"] = ["::ParcelSize#area"]
    assert_empty plan.differences(after)
    changed["method_decls"] = ["::EnvelopeSize#area"]
    refute_empty plan.differences(after)
    changed["method_decls"] = ["::ParcelSize#area"]
    changed["return_type"] = "::Numeric"
    refute_empty plan.differences(after)
    changed["return_type"] = "::Integer"
    other = after.files.find { _1["kind"] == "ruby" && _1["path"] != PATH }
    other["status"] = "untyped"
    refute_empty plan.differences(after)
    other["status"] = "typed"
    assert_empty plan.differences(after)
    signature = after.files.find { _1["path"] == SIG }
    (signature["diagnostics"] ||= []) << { "code" => "RBS::Error" }
    refute_empty plan.differences(after)
  end

  def test_same_name_in_another_class_does_not_select_the_wrapper
    status, lines, = tydy(*COMMAND.take(2), "#{PATH}:16", "--write")
    assert_equal 1, status, lines.inspect
    assert_equal original(PATH), file(PATH)
  end

  def test_puts_back_a_call_whose_checker_still_reports_the_wrapper
    tydy()
    checked = Tydy::Calls.check(@copy, command: [ENV.fetch("TYDY_TEST_CHECKER", "steep")])
    # Steep hands its environment over in memory. A checker subprocess
    # needs the core library path in the document instead.
    libraries = checked.targets.first.fetch("libraries")
    libraries << { "name" => "core", "path" => RBS::EnvironmentLoader::DEFAULT_CORE_ROOT.to_s } if libraries.empty?
    File.write(File.join(@copy, "before.json"), JSON.generate(checked.json))
    File.write(File.join(@copy, "checker.rb"), 'print ARGV.include?("--help") ? "--exact-joins" : File.read("before.json")')
    out = StringIO.new
    err = StringIO.new
    status = Tydy::CLI.new(out, err).run([*COMMAND, "--root", @copy, "--checker", "ruby checker.rb", "--write"])
    assert_equal 3, status, err.string + out.string
    assert_equal original(PATH), file(PATH)
    assert_equal original(SIG), file(SIG)
  end
end
