# frozen_string_literal: true

require "test_helper"

# A rename through calls with no type, where nothing but the method's family
# has the name. Each counterexample is a program in which the old call works
# and the renamed one would not, so the rename has to refuse it.
class SoleNameTest < Minitest::Test
  include FixtureProject

  PICKUP = "Order#ready_for_pickup?"

  def add(path, text)
    full = File.join(copy("sole"), path)
    FileUtils.mkdir_p(File.dirname(full))
    File.write(full, text)
  end

  def rename(target = PICKUP, name = "collectable_now?", *options)
    tydy("rename", target, name, *options, fixture: "sole")
  end

  def refused(target = PICKUP, name = "collectable_now?")
    status, lines, err = rename(target, name)
    assert_equal 1, status, "#{lines.inspect} #{err}"
    assert_includes kind(lines, "blocker").map { _1["path"] }, "lib/board.rb", lines.inspect
    kind(lines, "blocker").filter_map { _1["fix"] }.join("\n")
  end

  def test_renames_the_call_and_says_what_that_takes_for_granted
    status, lines, = rename(PICKUP, "collectable_now?", "--write")

    assert_equal 0, status, lines.inspect
    assert_equal %w[written checked], kind(lines, "result").first.values_at("verdict", "proof")
    assert_includes file("lib/board.rb"), "thing.collectable_now? ?"
    assert_includes file("lib/order.rb"), "def collectable_now?"
    assumed = kind(lines, "assumption").find { _1["path"] == "lib/board.rb" }
    assert_equal 4, assumed["line"]
    assert_includes assumed["reason"], "reaches ::Order#ready_for_pickup? or an object with no such method"
  end

  def test_an_attribute_and_a_method_with_arguments
    [["Order#parcel_weight", "grams_on_scale", "thing.grams_on_scale"], ["Order#handover_note", "counter_greeting", "thing.counter_greeting(\"Ann\")"]].each do |target, name, call|
      status, lines, = rename(target, name, "--write")

      assert_equal 0, status, lines.inspect
      assert_includes file("lib/board.rb"), call
    end
  end

  # A local, a comment, a title, and an object whose members are written out
  # give nothing the name.
  def test_words_that_name_no_method_change_nothing
    add("lib/fake.rb", "# ready_for_pickup? is a word here\nraise \"no ready_for_pickup? yet\" if OpenStruct.new(open: 1).open == \"\xFF\"\n")
    add("test/board_test.rb", "test \"ready_for_pickup? says no\" do\nend\n")
    add("README.md", "`ready_for_pickup?` says whether to come.\n")
    status, lines, = rename

    assert_equal 0, status, lines.inspect
  end

  def test_strict_refuses_the_call
    status, lines, = rename(PICKUP, "collectable_now?", "--strict")

    assert_equal 1, status
    assert_equal [["lib/board.rb", 4]], kind(lines, "blocker").map { [_1["path"], _1["line"]] }
  end

  # Each file gives some object the name, or calls the method by it.
  {
    "a member of an OpenStruct" => ["lib/fake.rb", "Board.new.call_out(OpenStruct.new(ready_for_pickup?: 7))\n"],
    "a symbol" => ["lib/fake.rb", "NAMES = [:ready_for_pickup?]\n"],
    "a string" => ["lib/fake.rb", "NAMES = [\"ready_for_pickup?\"]\n"],
    "an array of words" => ["lib/fake.rb", "NAMES = %i[open ready_for_pickup?]\n"],
    "code in a heredoc" => ["lib/fake.rb", "Object.class_eval <<~CODE\n  def ready_for_pickup? = 7\nCODE\n"],
    "a def in a test" => ["test/fake.rb", "class Stand\n  def ready_for_pickup? = true\nend\n"],
    "a def on one object" => ["test/fake.rb", "stand = Object.new\ndef stand.ready_for_pickup? = true\n"],
    "an alias" => ["lib/fake.rb", "class Stand\n  def ok = 1\n  alias ready_for_pickup? ok\nend\n"],
    "a member of a Struct" => ["lib/fake.rb", "Stand = Struct.new(:ready_for_pickup)\n"],
    "a column in the schema" => ["db/schema.rb", "create_table(:parcels) { |t| t.boolean \"ready_for_pickup\" }\n"],
    "a column in SQL" => ["db/structure.sql", "CREATE TABLE parcels (\n  ready_for_pickup? boolean\n);\n"],
    "a value of a YAML file" => ["config/states.yml", "states:\n  - ready_for_pickup\n"],
    "a key of a JSON file" => ["config/states.json", "{\"ready_for_pickup\": true}\n"],
    "a script in the page" => ["app/assets/board.js", "fetch(\"/x\").then(r => r[\"ready_for_pickup?\"])\n"],
    "a template with a key" => ["app/views/a.html.erb", "<%= draw(ready_for_pickup: 1) %>\n"],
    "a template in Ruby" => ["app/views/a.json.jbuilder", "json.ready_for_pickup? 1\n"],
    "a matcher of RSpec" => ["spec/order_spec.rb", "it { expect(order).to be_ready_for_pickup }\n"],
    "a name with an interpolated end" => ["lib/fake.rb", "STATES = [:pickup]\nSTATES.each { |s| Stand.define_method(\"ready_for_\#{s}?\") { 7 } }\n"],
    "a name with an interpolated start" => ["lib/fake.rb", "class Stand\n  %w[ready open].each { |s| define_method(\"\#{s}_for_pickup?\") { 7 } }\nend\n"],
    "a name joined from two strings" => ["lib/fake.rb", "STATES = [:ready]\nStand.define_method(STATES.first.to_s + \"_for_pickup?\") { 7 }\n"],
    "a text that asks for a kind of a value" => ["lib/fake.rb", "Board.new.call_out(\"ready_for_pickup\".inquiry)\n"],
    "a class that answers any name" => ["lib/fake.rb", "class Stand\n  def method_missing(name, *) = name.end_with?(\"?\") ? 7 : super\nend\n"],
    "an object with members from data" => ["lib/fake.rb", "Board.new.call_out(OpenStruct.new(JSON.parse(gets)))\n"],
    "a pattern over names" => ["lib/fake.rb", "Order.instance_methods.grep(/\\Aready_/)\n"],
    "respond_to?" => ["lib/fake.rb", "p 1 if thing.respond_to?(:ready_for_pickup?)\n"]
  }.each do |what, (path, text)|
    define_method("test_refuses_for_#{what.gsub(/\W+/, "_")}") do
      add(path, text)
      refused
    end
  end

  def test_refuses_a_declaration_of_another_class
    add("sig/stand.rbs", "class Stand\n  def ready_for_pickup?: () -> bool\nend\n")
    refused
  end

  def test_refuses_a_new_name_that_something_has
    refused(PICKUP, "frozen?")
    add("lib/fake.rb", "class Stand\n  def collectable_now? = 7\nend\n")
    refused
  end

  # Ruby and the gems spell `bytesize`, so an object of theirs may have it.
  def test_refuses_a_name_that_a_library_spells
    %w[lib/order.rb lib/board.rb sig/shop.rbs].each { |f| add(f, File.read(File.join(copy("sole"), f)).gsub("parcel_weight", "bytesize")) }
    refused("Order#bytesize", "grams_on_scale")
  end

  def test_refuses_a_writer_called_on_anything
    add("lib/fake.rb", "class Fake\n  def set(thing) = thing.parcel_weight = 3\nend\n")
    refused("Order#parcel_weight", "grams_on_scale")
  end

  # A builder takes a value for a name of its output, which no def here does.
  def test_refuses_arguments_that_no_def_takes
    add("lib/board.rb", "class Board\n  def call_out(thing) = thing.ready_for_pickup?(3)\nend\n")
    refused
  end

  def test_refuses_a_call_on_the_self_of_a_block
    add("lib/board.rb", "class Board\n  def call_out(thing) = thing.instance_exec { ready_for_pickup? }\nend\n")
    status, = rename
    assert_equal 1, status
  end

  def test_refuses_outside_the_bundle_of_the_project
    add("Gemfile.lock", "GEM\n  specs:\n")
    refused
  end
end
