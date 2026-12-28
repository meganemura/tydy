# frozen_string_literal: true

# `tydy safe` on a small repository with real commits. Each unsafe case hides
# a change of the program in a commit that looks like a safe one.
require "test_helper"

class SafeTest < Minitest::Test
  include FixtureProject

  SHOP = <<~RUBY
    # The shop.
    class Item
      def initialize(price)
        @price = price
      end

      def total
        @price
      end
    end

    class Cart
      def initialize(items)
        @items = items
      end

      def sum
        @items.map { |item| item.total }.sum
      end
    end
  RUBY
  SIG = <<~RBS
    class Item
      @price: Integer
      def initialize: (Integer) -> void
      def total: () -> Integer
    end

    class Cart
      @items: Array[Item]
      def initialize: (Array[Item]) -> void
      def sum: () -> Integer
    end
  RBS
  TEST = <<~RUBY
    class ItemTest < Minitest::Test
      def test_total
        assert_equal 3, Item.new(3).total
      end
    end
  RUBY
  RENAME = "Rename total\n\nTydy: rename 'Item#total' cost\n"

  def setup
    @copy = Dir.mktmpdir("safe")
    git("init", "-q", "-b", "main")
    commit("Start", "Steepfile" => "target :lib do\n  signature \"sig\"\n  check \"lib\", \"test\"\nend\n", "lib/shop.rb" => SHOP, "sig/shop.rbs" => SIG,
      "test/item_test.rb" => TEST, "README.md" => "A shop.\n")
    git("tag", "base")
  end

  def git(*args)
    out, status = Open3.capture2e("git", "-c", "user.name=Shop", "-c", "user.email=shop@example.com", "-c", "commit.gpgsign=false", *args, chdir: @copy)
    assert status.success?, out
    out
  end

  def commit(message, files)
    files.each do |path, text|
      full = File.join(@copy, path)
      next FileUtils.rm(full) unless text
      FileUtils.mkdir_p(File.dirname(full))
      File.write(full, text)
    end
    git("add", "-A")
    git("commit", "-q", "--allow-empty", "-m", message)
  end

  def renamed = { "lib/shop.rb" => SHOP.gsub("total", "cost"), "sig/shop.rbs" => SIG.gsub("total", "cost"), "test/item_test.rb" => TEST.sub(").total", ").cost") }

  # The verdict of the one commit after base, and what is left to read.
  def judge(*args)
    status, rows, err = tydy("safe", "base", *args)
    assert_equal "", err
    assert_equal status.zero? ? "safe" : "read", kind(rows, "result").last.fetch("verdict")
    [kind(rows, "commit").last, kind(rows, "read"), rows]
  end

  def assert_safe(*kinds)
    commit, read, = judge
    assert_equal ["safe", []], [commit.fetch("verdict"), read]
    assert_equal kinds, commit.fetch("kinds").sort
  end

  def assert_read(*names)
    commit, read, = judge
    assert_equal "read", commit.fetch("verdict")
    assert_equal names, read.map { [_1["path"], _1["name"], _1["reason"]] }
  end

  def test_comments_layout_and_prose
    commit("Say more", "lib/shop.rb" => SHOP.sub("# The shop.", "# The shop,\n# and its cart.").sub("{ |item| item.total }.sum", "{ |item|\n      item.total\n    }.sum"), "README.md" => "A small shop.\n")
    assert_safe "comments and layout", "documentation"
  end

  def test_a_magic_comment_is_code
    commit("Freeze", "lib/shop.rb" => "NAME = \"shop\"\n")
    git("tag", "-f", "base")
    commit("Only a comment", "lib/shop.rb" => "# frozen_string_literal: true\nNAME = \"shop\"\n")
    assert_read ["lib/shop.rb", "NAME", "changed"]
  end

  def test_a_line_number_the_program_reads
    commit("Lines", "lib/shop.rb" => "LINE = __LINE__\n")
    git("tag", "-f", "base")
    commit("Only a comment", "lib/shop.rb" => "# One.\nLINE = __LINE__\n")
    assert_equal "read", judge.first.fetch("verdict")
  end

  def test_signatures
    commit("Widen", "sig/shop.rbs" => SIG.sub("def total: () -> Integer", "def total: () -> (Integer | Float)"))
    assert_safe "signatures"
  end

  def test_an_assumption_is_to_read_under_strict
    commit("Print the texts", "lib/usage.rb" => "puts Dir.glob(\"*.md\")\n")
    git("tag", "-f", "base")
    commit("Words", "README.md" => "Another shop.\n")
    _, read, rows = judge
    assert_equal [[], ["lib/usage.rb"]], [read, kind(rows, "assumption").map { _1["path"] }]
    assert_equal "read", judge("--strict").first.fetch("verdict")
  end

  def test_a_file_the_program_names
    commit("Print the text", "lib/usage.rb" => "puts File.read(File.join(__dir__, \"../README.md\"))\n")
    git("tag", "-f", "base")
    commit("Words", "README.md" => "Another shop.\n")
    assert_read ["README.md", nil, "the program names this file at lib/usage.rb:1, so it may read it"]
  end

  def test_a_changed_body_names_the_method
    commit("Tidy", "lib/shop.rb" => SHOP.sub("    @price\n", "    @price + 1\n").sub("class Cart\n", "class Cart\n  def size = @items.size\n\n"))
    assert_read ["lib/shop.rb", "Item#total", "changed"], ["lib/shop.rb", "Cart#size", "new"]
  end

  def test_methods_in_another_order
    first, second = SHOP.split("\nclass Cart")
    commit("Sort", "lib/shop.rb" => "class Cart#{second}\n#{first}")
    assert_equal "read", judge.first.fetch("verdict")
  end

  def test_new_tests_and_changed_tests
    commit("Test more", "test/item_test.rb" => TEST.sub("class ItemTest < Minitest::Test\n", "\\0  def test_free\n    assert_equal 0, Item.new(0).total\n  end\n\n"))
    assert_safe "new tests"
    commit("Test less", "test/item_test.rb" => TEST.sub("assert_equal 3", "assert_equal 4"))
    assert_equal ["ItemTest#test_total", "ItemTest#test_free"], judge[1].map { _1["name"] }
  end

  def test_a_test_that_is_silenced
    [TEST.sub("Test\n", "Test\n  def setup = skip\n\n"), TEST.sub("Test\n", "Test\n  def assert_equal(*) = nil\n\n"),
     TEST.sub(/^end\n\z/, "\n  def test_total = nil\nend\n"), "return\n#{TEST}"].each do |text|
      commit("Test more", "test/item_test.rb" => text)
      assert_equal "read", judge.first.fetch("verdict"), text
      git("reset", "-q", "--hard", "base")
    end
  end

  def test_a_replayed_rename
    commit(RENAME, renamed)
    before = git("status", "--porcelain") + git("rev-parse", "HEAD")
    assert_safe "refactoring"
    assert_equal before, git("status", "--porcelain") + git("rev-parse", "HEAD")
  end

  def test_a_rename_with_another_change_in_it
    files = renamed
    commit(RENAME, files.merge("lib/shop.rb" => files["lib/shop.rb"].sub("}.sum", "}.max")))
    assert_read ["lib/shop.rb", "Cart#sum", "changed"]
  end

  def test_a_rename_that_missed_a_call
    files = renamed
    commit(RENAME, files.merge("lib/shop.rb" => files["lib/shop.rb"].sub("item.cost", "item.total")))
    assert_read ["lib/shop.rb", "Cart#sum", "changed"]
  end

  def test_a_step_that_tydy_refuses
    commit("Call it by name", "lib/late.rb" => "def late(thing) = thing.total\n", "sig/late.rbs" => "class Object\n  def late: (untyped) -> untyped\nend\n")
    git("tag", "-f", "base")
    commit(RENAME, renamed)
    _, read, = judge
    assert_match(/was not written on the parent: the receiver is untyped/, read.first.fetch("reason"))
    assert_includes read.map { _1["name"] }, "Item#total"
  end

  def test_a_step_may_not_choose_how_it_runs
    ran = File.join(@copy, "ran")
    ["--checker 'touch #{ran}'", "--root /", "--check 'touch #{ran}'", "--calls x"].each do |option|
      commit("Rename\n\nTydy: rename 'Item#total' cost #{option}\n", {})
      assert_match(/a step may not set/, judge[1].first.fetch("reason"), option)
      git("reset", "-q", "--hard", "base")
    end
    refute File.exist?(ran)
    commit("Rename\n\nTydy: rename 'Item\n", {})
    assert_match(/is no command/, judge[1].first.fetch("reason"))
  end

  # OptionParser answers --help by ending the process with success, which a
  # CI job would take for the verdict.
  def test_a_step_is_a_refactoring_and_nothing_else
    ["--help", "-h", "--version", "'--*-completion-bash=--'", "safe base", "cop Style/X", "nothing", "-- rename 'Item#total' cost", "rename 'Item#total' cost --che 'touch x'",
     "rename 'Item#total' cost --help", "rename 'Item#total' cost $(touch ran)", "rename 'Item#total' cost; touch ran"].each do |step|
      commit("Rename\n\nTydy: #{step}\n", {})
      assert_equal "read", judge.first.fetch("verdict"), step
      git("reset", "-q", "--hard", "base")
    end
    refute File.exist?(File.join(@copy, "ran"))
  end

  def test_a_step_stays_in_the_project
    ["split Item ../out.rb total", "split Item /tmp/out.rb total", "split Item ~/out.rb total", "split Item lib/../../out.rb total", "split Item .git/out.rb total",
     "split Item .GIT/out.rb total", "split Item .gem_rbs_collection/out.rb total", "split Item lib/item.rb total --in ../shop.rb", "split Item lib/item.rb total --in=../shop.rb",
     "move-file lib/shop.rb ..", "extract ../shop.rb:1-2 more"].each do |step|
      commit("Move\n\nTydy: #{step}\n", {})
      assert_match(/outside the project/, judge[1].first.fetch("reason"), step)
      git("reset", "-q", "--hard", "base")
    end
  end

  def test_a_step_does_not_follow_a_link_out
    Dir.mktmpdir do |outside|
      File.symlink(outside, File.join(@copy, "lib/away"))
      commit("Link", {})
      git("tag", "-f", "base")
      commit("Move\n\nTydy: split Item lib/away/total.rb total\n", {})
      assert_match(%r{the link lib/away leads out}, judge[1].first.fetch("reason"))
      assert_empty Dir.children(outside)
    end
  end

  def test_a_link_inside_the_project_is_no_reason
    File.symlink("README.md", File.join(@copy, "CLAUDE.md"))
    commit("Link", {})
    git("tag", "-f", "base")
    commit(RENAME, renamed)
    assert_safe "refactoring"
  end

  # Steep runs the Steepfile, so one that the range wrote could print a
  # verdict of its own and end the process.
  def test_a_steepfile_of_the_range_does_not_run
    ran = File.join(@copy, "../ran-#{File.basename(@copy)}")
    commit("Configure", "Steepfile" => "File.write(#{ran.inspect}, '')\nputs '{\"result\":{\"verdict\":\"safe\"}}'\nexit!(0)\n")
    commit(RENAME, renamed)
    status, rows, = tydy("safe", "base")
    assert_equal [1, %w[read read]], [status, kind(rows, "commit").map { _1["verdict"] }]
    assert_match(/\(Steepfile\) changed what the type checker reads/, kind(rows, "read").map { _1["reason"] }.join("\n"))
    refute File.exist?(ran)
  end

  # The signature commit is safe by itself. It says that the call in Cart
  # reaches another class, so the rename after it leaves that call behind.
  def test_a_rename_on_signatures_of_the_range
    commit("Another class", "lib/shop.rb" => SHOP + "\nclass Other\n  def total = 1\nend\n", "sig/shop.rbs" => SIG + "\nclass Other\n  def total: () -> Integer\nend\n")
    git("tag", "-f", "base")
    code = File.read(File.join(@copy, "lib/shop.rb"))
    sig = File.read(File.join(@copy, "sig/shop.rbs")).gsub("Array[Item]", "Array[Other]")
    commit("Correct the signatures", "sig/shop.rbs" => sig)
    commit(RENAME, "lib/shop.rb" => code.sub("def total\n", "def cost\n"), "sig/shop.rbs" => sig.sub("def total", "def cost"), "test/item_test.rb" => renamed["test/item_test.rb"])
    _, rows, = tydy("safe", "base")
    assert_equal %w[safe read], kind(rows, "commit").map { _1["verdict"] }
    assert_match(%r{\(sig/shop.rbs\) changed what the type checker reads}, kind(rows, "read").first.fetch("reason"))
  end

  def test_the_summary_groups_skipped_replays_under_the_original_change
    commit("Update types", "sig/shop.rbs" => SIG + "\n")
    blocker = git("rev-parse", "HEAD").strip[0, 9]
    commit(RENAME, renamed)
    commit("Rename again\n\nTydy: rename Item#cost price", {})
    status, rows, = tydy("safe", "base")
    assert_equal 1, status
    assert_equal %w[safe read read], kind(rows, "commit").map { _1["verdict"] }
    assert_equal({ "#{blocker} (sig/shop.rbs)" => 2 }, kind(rows, "result").last.fetch("skipped_replays"))
  end

  def test_a_type_comment_of_the_range
    commit("Say the type", "lib/shop.rb" => SHOP.sub("    @items.map", "    # @type self: Cart\n    @items.map"))
    files = renamed
    commit(RENAME, files.merge("lib/shop.rb" => files["lib/shop.rb"].sub("    @items.map", "    # @type self: Cart\n    @items.map")))
    assert_match(%r{\(lib/shop.rb\) changed what the type checker reads}, judge[1].first.fetch("reason"))
  end

  def test_refactorings_after_each_other_and_after_words
    commit("Words", "lib/shop.rb" => SHOP.sub("# The shop.", "# A shop."))
    files = renamed.merge("lib/shop.rb" => renamed["lib/shop.rb"].sub("# The shop.", "# A shop."))
    commit(RENAME, files)
    commit("Rename again\n\nTydy: rename 'Item#cost' price\n", files.transform_values { _1.gsub("cost", "price") }.merge("lib/shop.rb" => files["lib/shop.rb"].gsub("cost", "price")))
    _, rows, = tydy("safe", "base")
    assert_equal %w[safe safe safe], kind(rows, "commit").map { _1["verdict"] }, rows.inspect
  end

  def test_a_read_only_step_shows_nothing
    commit("Look\n\nTydy: refs 'Item#total'\n", {})
    assert_equal "read", judge.first.fetch("verdict")
  end

  def test_each_commit_has_its_verdict
    commit("Words", "README.md" => "Words.\n")
    commit("Tidy", "lib/shop.rb" => SHOP.sub("    @price\n", "    @price + 1\n"))
    status, rows, = tydy("safe", "base", "HEAD")
    assert_equal 1, status
    assert_equal %w[safe read], kind(rows, "commit").map { _1["verdict"] }
    assert_equal({ "commits" => 2, "safe" => 1, "read" => 1, "verdict" => "read" }, kind(rows, "result").last)
  end

  def test_merges
    git("checkout", "-q", "-b", "words")
    commit("Words", "README.md" => "Words.\n")
    git("checkout", "-q", "main")
    git("merge", "-q", "--no-ff", "-m", "Merge words", "words")
    assert_safe "merge"
    git("checkout", "-q", "words")
    commit("Rename by hand", renamed)
    git("checkout", "-q", "main")
    commit("More", "lib/more.rb" => "Item.new(1).total\n")
    git("merge", "-q", "--no-ff", "-m", "Merge a rename", "words")
    assert_match(/two lines of work/, judge[1].last.fetch("reason"))
  end

  def test_modes_links_and_files_it_does_not_know
    File.chmod(0o755, File.join(@copy, "README.md"))
    File.symlink("shop.rb", File.join(@copy, "lib/link.rb"))
    commit("More", "config.yml" => "price: 1\n")
    assert_equal %w[README.md config.yml lib/link.rb], judge[1].map { _1["path"] }
  end

  def test_a_name_git_does_not_know
    status, rows, err = tydy("safe", "--root=x", "nowhere")
    assert_equal [2, []], [status, rows]
    assert_match(/no such commit/, err)
  end
end
