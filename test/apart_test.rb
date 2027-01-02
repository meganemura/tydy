# frozen_string_literal: true

require "test_helper"
require "digest"

# A rename past calls with no type that the generator of the templates
# folder shows to reach no object of the method's class.
class ApartTest < Minitest::Test
  include FixtureProject

  WORD = "no gem hands the app a controller"
  CALLS = [[3, 4], [7, 4]].freeze

  def setup
    @folder = Dir.mktmpdir("tydy-apart")
  end

  def teardown
    super
    FileUtils.rm_rf(@folder)
  end

  def list(calls: CALLS, owners: ["::OrdersController"])
    root = copy("apart")
    read = Dir.glob("lib/**/*.rb", base: root).to_h { [_1, Digest::SHA256.file(File.join(root, _1)).hexdigest] }
    row = { owners: owners, assumes: WORD, calls: { update: { "lib/till.rb" => calls } } }
    File.write(File.join(@folder, "templates.json"), JSON.generate({ version: 1, templates: [], apart: { read: read, rows: [row] } }))
    File.write(File.join(@folder, "calls.json"), JSON.generate({ version: 1, files: [] }))
  end

  def rename(*options, target: "OrdersController#update")
    tydy("rename", target, "change", "--templates", @folder, *options, fixture: "apart")
  end

  def blocked(lines) = kind(lines, "blocker").map { [_1["path"], _1["line"]] }

  def test_leaves_the_listed_calls_and_says_what_that_takes_for_granted
    list
    status, lines, = rename("--write")

    assert_equal 0, status, lines.inspect
    result = kind(lines, "result").first
    assert_equal %w[written checked], result.values_at("verdict", "proof")
    assert_equal [3, 7], kind(lines, "assumption").map { _1["line"] }.uniq
    assert_equal "the receiver has no type, and #{WORD}, so the call reaches no method of ::OrdersController", kind(lines, "assumption").first["reason"]
    assert_equal original("lib/till.rb", fixture: "apart"), file("lib/till.rb")
    assert_includes file("lib/orders.rb"), "class OrdersController\n  def change\n"
  end

  def test_strict_refuses_each_listed_call
    list
    status, lines, = rename("--strict")

    assert_equal 1, status
    assert_equal [["lib/till.rb", 3], ["lib/till.rb", 7]], blocked(lines).uniq
  end

  def test_a_call_that_is_not_listed_refuses
    list(calls: [[3, 4]])
    status, lines, = rename

    assert_equal 1, status
    assert_equal [["lib/till.rb", 7]], blocked(lines).uniq
  end

  def test_a_class_that_is_not_listed_refuses
    list
    status, lines, = rename(target: "Refund#update")

    assert_equal 1, status
    assert_equal [["lib/till.rb", 3], ["lib/till.rb", 7]], blocked(lines).uniq
  end

  def test_a_row_says_for_itself_whether_it_speaks_of_a_class_or_of_its_objects
    opened = lambda do
      root = copy("apart")
      { "lib/orders.rb" => "class OrdersController\n  def self.update = 1\nend\n", "sig/twin.rbs" => "class OrdersController\n  def self.update: () -> Integer\nend\n" }.each do |path, text|
        File.write(File.join(root, path), text, mode: "a")
      end
    end
    opened.call
    list(owners: ["singleton(::OrdersController)"])
    status, lines, = rename(target: "OrdersController.update")
    assert_equal 0, status, lines.inspect
    assert_equal [3, 7], kind(lines, "assumption").map { _1["line"] }.uniq
    status, lines, = rename
    assert_equal 1, status
    assert_equal [["lib/till.rb", 3], ["lib/till.rb", 7]], blocked(lines).uniq

    list
    status, lines, = rename(target: "OrdersController.update")
    assert_equal 1, status
    assert_equal [["lib/till.rb", 3], ["lib/till.rb", 7]], blocked(lines).uniq
  end

  def test_a_text_that_changed_or_came_after_the_list_refuses
    list
    path = File.join(copy("apart"), "lib/orders.rb")
    File.write(path, "#{File.read(path)}\n")
    status, lines, = rename

    assert_equal 1, status
    assert_equal "write the templates folder again: lib/orders.rb is not as its generator read it", kind(lines, "blocker").first["fix"]

    list
    File.write(File.join(copy("apart"), "lib/later.rb"), "LATER = 1\n")
    status, lines, = rename

    assert_equal 1, status
    assert_equal "write the templates folder again: lib/later.rb is not as its generator read it", kind(lines, "blocker").first["fix"]
  end
end
