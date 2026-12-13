# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require_relative "measure"

class MeasureTest < Minitest::Test
  def tree(files)
    Dir.mktmpdir do |dir|
      files.each do |path, text|
        FileUtils.mkdir_p(File.dirname(File.join(dir, path)))
        File.write(File.join(dir, path), text)
      end
      yield dir
    end
  end

  def test_a_model_is_certified_when_a_replay_writes_a_lean_file_that_imports_it
    files = {
      "lean/lakefile.toml" => "name = \"x\"\n",
      "lean/Kept.lean" => "theorem a : 1 = 1 := rfl\nprivate lemma b : 2 = 2 := rfl\n",
      "lean/Alone.lean" => "theorem c : True := trivial -- sorry is a word here\n",
      "lean/Main.lean" => "import Checked\ndef main : IO Unit := pure ()\n",
      "lean/Checked.lean" => "theorem d : True := trivial\n",
      "lean/Audit.lean" => "import Alone\n",
      "rename/kept.rb" => %(lines = ["import Kept"]\n),
      "rename/shop.rb" => %(bin = ".lake/build/bin/rename-check"\n)
    }
    tree(files) do |dir|
      lean = Metrics.lean(dir)
      assert_equal({ "Alone" => "modeled", "Checked" => "certified", "Kept" => "certified" }, lean[:by_model])
      assert_equal 4, lean[:theorems]
      assert_equal 1, lean[:sorry]
      assert_equal({ "modeled" => 1, "certified" => 2 }, lean[:stages])
    end
  end

  def test_the_lake_project_is_found_where_it_was_before_the_areas
    tree("rename/lakefile.toml" => "", "rename/Old.lean" => "theorem a : True := trivial\n", "rename/old.rb" => "import Old\n") do |dir|
      assert_equal({ "Old" => "certified" }, Metrics.lean(dir)[:by_model])
    end
  end

  def test_a_command_takes_the_strongest_stage_of_its_models
    files = {
      "a.yml" => "command: a\nlean: [Kept, Alone]\n",
      "b.yml" => "command: b\nlean: [Alone]\n",
      "c.yml" => "command: c\nlean: []\n",
      "d.yml" => "command: d\nwrites: false\nlean: [Kept]\n",
      "e.yml" => "command: e\nproof: proven\nlean: [Kept]\n"
    }
    tree(files) do |dir|
      rows = Metrics.commands({ "Kept" => "certified", "Alone" => "modeled", "Cli" => "certified" }, dir)
      assert_equal "certified", rows[:by_command].fetch("a")[:stage]
      assert_equal "modeled", rows[:by_command].fetch("b")[:stage]
      assert_equal({ "open" => 1, "modeled" => 1, "certified" => 2 }, rows[:stages])
      assert_equal [5, 4, 1, 1], rows.values_at(:catalog, :writes, :proven, :unlinked)
    end
  end

  def test_a_command_that_names_a_missing_model_is_refused
    tree("a.yml" => "command: a\nlean: [Gone]\n") do |dir|
      error = assert_raises(RuntimeError) { Metrics.commands({}, dir) }
      assert_match(/no Lean model Gone/, error.message)
    end
  end

  # A command added to the CLI without a file here would not be counted at
  # all, and an open command is the place a contributor can start.
  def test_every_cli_command_has_a_file
    cli = File.read(File.expand_path("../../lib/tydy/cli.rb", __dir__), encoding: "UTF-8")
    commands = cli.scan(/^\s*when ((?:"[a-z-]+"(?:, )?)+)/).flatten.flat_map { _1.scan(/"([a-z-]+)"/).flatten }
    files = Dir[File.join(Metrics::COMMANDS, "*.yml")].map { File.basename(_1, ".yml") }
    assert_equal commands.sort, files.sort
    files.each { |name| assert_equal name, YAML.safe_load_file(File.join(Metrics::COMMANDS, "#{name}.yml")).fetch("command") }
    Metrics.commands(Metrics.lean[:by_model])
  end
end
