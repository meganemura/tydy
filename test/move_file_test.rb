# frozen_string_literal: true

# A project that requires its files by hand, as a gem does. Each case moves
# a file and runs the program after, since a path that was missed raises.
require "test_helper"

class MoveFileTest < Minitest::Test
  include FixtureProject

  FILES = {
    "Steepfile" => "target :lib do\n  signature \"sig\"\n  check \"lib\"\nend\n",
    "lib/tea.rb" => "require_relative \"tea/cup\"\nrequire_relative \"tea/pot\"\nmodule Tea\n  def self.pour = Pot.new.pour\nend\n",
    "lib/tea/cup.rb" => "module Tea\n  class Cup\n    def size = 2\n  end\nend\n",
    "lib/tea/pot.rb" => "require_relative \"cup\"\nmodule Tea\n  class Pot\n    LEAVES = File.join(__dir__ || \".\", \"leaves.json\")\n    ROOT = File.expand_path(\"../..\", __dir__ || \".\")\n    def pour = Cup.new.size\n  end\nend\n",
    "lib/tea/leaves.json" => "[1]\n",
    "sig/tea.rbs" => "module Tea\n  def self.pour: () -> Integer\nend\n",
    "sig/tea/cup.rbs" => "# Generated from lib/tea/cup.rb with RBS::Inline\n\nmodule Tea\n  class Cup\n    def size: () -> Integer\n  end\nend\n",
    "sig/tea/pot.rbs" => "# Generated from lib/tea/pot.rb with RBS::Inline\n\nmodule Tea\n  class Pot\n    LEAVES: String\n    ROOT: String\n    def pour: () -> Integer\n  end\nend\n",
    "test/run.rb" => "require File.expand_path(\"../lib/tea/cup\", __dir__)\nrequire \"tea/pot\"\nrequire_relative \"../lib/tea\"\n" \
                     "p [Tea.pour, File.read(Tea::Pot::LEAVES), File.exist?(File.join(Tea::Pot::ROOT, \"Steepfile\"))]\n",
    "docs/notes.md" => "See [the pot](../lib/tea/pot.rb), `lib/tea/pot.rb`, and other/lib/tea/pot.rb.\n"
  }.freeze

  def project(more = {})
    @copy = Dir.mktmpdir("move-file")
    FILES.merge(more).each do |path, text|
      full = File.join(@copy, path)
      FileUtils.mkdir_p(File.dirname(full))
      File.write(full, text)
    end
  end

  def run_it
    out, status = Open3.capture2e(RbConfig.ruby, "-Ilib", "test/run.rb", chdir: @copy)
    assert status.success?, out
    out
  end

  def texts = Dir.glob("**/*", base: @copy).select { File.file?(File.join(@copy, _1)) }.to_h { [_1, file(_1)] }

  def reasons(rows) = kind(rows, "blocker").map { _1.fetch("reason") }

  def test_every_path_follows_the_file
    project
    before = run_it
    status, rows, = tydy("move-file", "lib/tea/pot.rb", "lib/tea/kitchen", "--write")
    assert_equal 0, status, rows.inspect
    assert_equal "written", kind(rows, "result").last.fetch("verdict")
    assert_equal before, run_it
    assert_equal FILES["lib/tea.rb"].sub("tea/pot", "tea/kitchen/pot"), file("lib/tea.rb")
    assert_equal FILES["lib/tea/pot.rb"].sub('"cup"', '"../cup"').sub('"leaves', '"../leaves').sub('"../.."', '"../../.."'), file("lib/tea/kitchen/pot.rb")
    assert_equal FILES["test/run.rb"].sub("tea/pot", "tea/kitchen/pot"), file("test/run.rb")
    assert_equal FILES["docs/notes.md"].gsub(%r{(?<!other/)lib/tea/pot}, "lib/tea/kitchen/pot"), file("docs/notes.md")
    assert_equal FILES["sig/tea/pot.rbs"].sub("tea/pot", "tea/kitchen/pot"), file("sig/tea/kitchen/pot.rbs")
    refute File.exist?(File.join(@copy, "lib/tea/pot.rb"))
    refute File.exist?(File.join(@copy, "sig/tea/pot.rbs"))
  end

  def test_files_that_move_together_keep_their_paths_to_each_other
    project
    before = run_it
    status, rows, = tydy("move-file", "lib/tea/pot.rb", "lib/tea/cup.rb", "lib/tea/leaves.json", "lib/tea/kitchen", "--write")
    assert_equal 0, status, rows.inspect
    assert_equal before, run_it
    assert_equal FILES["lib/tea/pot.rb"].sub('"../.."', '"../../.."'), file("lib/tea/kitchen/pot.rb")
    assert_includes file("test/run.rb"), '"../lib/tea/kitchen/cup"'
  end

  def test_a_move_and_the_move_back_leave_no_change
    project("docs/notes.md" => "`lib/tea/pot.rb`\n")
    before = texts
    assert_equal 0, tydy("move-file", "lib/tea/pot.rb", "lib/tea/cup.rb", "lib/tea/a/b", "--write").first
    assert_equal 0, tydy("move-file", "lib/tea/a/b/pot.rb", "lib/tea/a/b/cup.rb", "lib/tea", "--write").first
    assert_equal before, texts
  end

  # `contracts.rb` beside a folder `contracts`: a require means the file and
  # a path means the folder.
  def test_a_folder_of_the_same_name_stays
    project("lib/tea/cup/a.json" => "[]\n",
            "lib/tea.rb" => FILES["lib/tea.rb"] + "module Tea\n  CUPS = File.expand_path(\"tea/cup\", __dir__ || \".\")\nend\n",
            "sig/tea.rbs" => "module Tea\n  CUPS: String\n  def self.pour: () -> Integer\nend\n",
            "test/run.rb" => "require \"tea\"\np File.directory?(Tea::CUPS)\n")
    assert_equal "true\n", run_it
    assert_equal 0, tydy("move-file", "lib/tea/cup.rb", "lib/tea/kitchen", "--write").first
    assert_equal "true\n", run_it
  end

  def refused(reason, more, files: ["lib/tea/pot.rb"], folder: "lib/tea/kitchen")
    project(more)
    before = texts
    status, rows, = tydy("move-file", *files, folder, "--write")
    assert_equal 1, status, rows.inspect
    assert reasons(rows).any? { _1.include?(reason) }, rows.inspect
    assert_equal before, texts
  end

  def test_directory_to_s_with_a_custom_directory_stays
    pot = FILES.fetch("lib/tea/pot.rb").sub("    ROOT =", "    def self.__dir__ = '/fixed/base/root'\n    ROOT =")
      .sub('File.expand_path("../..", __dir__ || ".")', 'File.expand_path("../..", __dir__.to_s)')
    refused("reads the place", { "lib/tea/pot.rb" => pot })
  end

  def test_a_local_named_like_the_directory_is_not_a_base_to_rewrite
    pot = FILES.fetch("lib/tea/pot.rb").sub("    ROOT =", "    __dir__ = '/fixed/base/root'\n    ROOT =")
    refused("local", { "lib/tea/pot.rb" => pot })
  end

  def test_the_bare_directory_may_be_a_project_method
    pot = FILES.fetch("lib/tea/pot.rb").sub("    ROOT =", "    def self.__dir__ = '/fixed/base/root'\n    ROOT =")
    refused("reads the place", { "lib/tea/pot.rb" => pot })
  end

  def test_the_directory_method_may_be_defined_from_a_symbol
    pot = FILES.fetch("lib/tea/pot.rb").sub("    ROOT =", "    define_singleton_method(:__dir__) { '/fixed/base/root' }\n    ROOT =")
      .sub('File.expand_path("../..", __dir__ || ".")', 'File.expand_path("../..", __dir__.to_s)')
    refused("reads the place", { "lib/tea/pot.rb" => pot })
  end

  def test_expand_path_uses_home_but_join_uses_a_literal_tilde
    pot = FILES.fetch("lib/tea/pot.rb")
      .sub('File.expand_path("../..", __dir__ || ".")', 'File.expand_path("~/prices", __dir__.to_s)')
      .sub('"leaves.json"', '"~/leaves.json"')
    project("lib/tea/pot.rb" => pot, "test/run.rb" => 'require "tea"; p [Tea::Pot::ROOT, File.expand_path(Tea::Pot::LEAVES)]')
    before = run_it
    status, rows, = tydy("move-file", "lib/tea/pot.rb", "lib/tea/kitchen", "--write")
    assert_equal 0, status, rows.inspect
    assert_equal before, run_it
  end

  def test_expand_path_does_not_turn_a_directory_into_a_home
    pot = FILES.fetch("lib/tea/pot.rb").sub('"../.."', '"kitchen/~/prices"')
    project("lib/tea/pot.rb" => pot, "test/run.rb" => 'require "tea"; puts Tea::Pot::ROOT')
    before = run_it
    status, rows, = tydy("move-file", "lib/tea/pot.rb", "lib/tea/kitchen", "--write")
    assert_equal 0, status, rows.inspect
    assert_equal before, run_it
  end

  def test_directory_to_s_with_a_refinement_stays
    pot = <<~RUBY + FILES.fetch("lib/tea/pot.rb").sub('File.expand_path("../..", __dir__ || ".")', 'File.expand_path("../..", __dir__.to_s)')
      module Fixed
        refine String do
          def to_s = "/fixed/base/root"
        end
      end
      using Fixed
    RUBY
    refused("reads the place", { "lib/tea/pot.rb" => pot })
  end

  def test_directory_to_s_preserves_the_root
    pot = FILES.fetch("lib/tea/pot.rb").sub('File.expand_path("../..", __dir__ || ".")', 'File.expand_path("../..", __dir__.to_s)')
    project("lib/tea/pot.rb" => pot)
    before = run_it
    status, rows, = tydy("move-file", "lib/tea/pot.rb", "lib/tea/kitchen", "--write")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/tea/kitchen/pot.rb"), 'File.expand_path("../../..", __dir__.to_s)'
    assert_equal before, run_it
  end

  def test_a_place_the_file_reads_in_another_form
    refused("reads the place of the file", { "lib/tea/pot.rb" => FILES["lib/tea/pot.rb"] + "FILES = Dir.glob(\"*.json\", base: __dir__)\n",
                                           "sig/files.rbs" => "FILES: Array[String]\n" })
  end

  def test_a_computed_require
    refused("computes a path", { "lib/tea.rb" => "%w[cup pot].each { |name| require_relative \"tea/\#{name}\" }\nmodule Tea\n  def self.pour = Pot.new.pour\nend\n" })
  end

  def test_a_pattern_that_loses_the_file
    refused("would not find", { "test/run.rb" => FILES["test/run.rb"] + "Dir[\"lib/tea/*.rb\"]\n" })
  end

  def test_a_pattern_with_no_folder_is_one_assumption
    project("test/run.rb" => FILES["test/run.rb"] + "Dir.glob(\"*.rb\", base: \"lib/tea\")\nDir.children(\"*\") if false\n")
    _, rows, = tydy("move-file", "lib/tea/pot.rb", "lib/tea/cup.rb", "lib/tea/kitchen")
    assert_equal 1, kind(rows, "assumption").count { _1.fetch("reason").include?("may list a folder") }
  end

  def test_an_autoloader
    refused("an autoloader finds", { "lib/loader.rb" => "Zeitwerk::Loader.for_gem.setup\n" })
  end

  def test_a_feature_outside_its_load_root
    refused("is outside", {}, folder: "tools")
  end

  def test_a_file_at_the_new_path
    refused("exists already", { "lib/tea/kitchen/pot.rb" => "" })
  end

  def test_a_missing_file_and_one_outside_the_project
    refused("is not a file", {}, files: ["lib/tea/jug.rb"])
    refused("is outside the project", {}, folder: "../kitchen")
  end

  # The Steepfile lists the file, so the checker no longer reads it.
  def test_a_move_out_of_what_is_checked_is_put_back
    project("Steepfile" => "target :lib do\n  signature \"sig\"\n  check \"lib/tea.rb\", \"lib/tea/pot.rb\", \"lib/tea/cup.rb\"\nend\n".sub("lib/tea/pot.rb", "lib/tea/po[t].rb"))
    before = texts
    status, rows, = tydy("move-file", "lib/tea/pot.rb", "lib/tea/kitchen", "--write")
    assert_equal 3, status, rows.inspect
    assert_equal before, texts
    refute Dir.exist?(File.join(@copy, "lib/tea/kitchen"))
  end

  # A checker prints a union in the order it read the files.
  def test_the_order_of_a_union_is_no_difference
    project
    calls = ->(type) { Tydy::Calls.new({ "files" => [{ "path" => "lib/tea.rb", "kind" => "ruby", "status" => "typed", "calls" => [{ "method_name" => "size", "return_type" => type }] }] }) }
    plan = Tydy::MoveFile.new(calls.("nil"), Tydy::Source.new(@copy, []), files: ["lib/tea/pot.rb"], folder: "lib/tea/kitchen")
    assert_empty plan.differences(calls.("::Array[(::A | (::B | ::C))]"), calls.("::Array[((::C | ::B) | ::A)]"))
    refute_empty plan.differences(calls.("::Array[(::A | ::B)]"), calls.("::Array[(::A | ::C)]"))
  end

  def test_a_path_on_an_unknown_root_is_an_assumption
    project("test/run.rb" => FILES["test/run.rb"] + "root = \".\"\nFile.exist?(\"\#{root}/lib/tea/pot.rb\")\n")
    status, rows, = tydy("move-file", "lib/tea/pot.rb", "lib/tea/kitchen")
    assert_equal 0, status
    assert_equal ["docs/notes.md", "test/run.rb"], kind(rows, "assumption").map { _1.fetch("path") }.sort
    assert_equal 1, tydy("move-file", "lib/tea/pot.rb", "lib/tea/kitchen", "--strict").first
  end
end
