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

  # Near the name, and none of it: other words, a call through a reader, two
  # words of a sentence, and a pattern that needs other letters.
  def test_texts_that_cannot_make_the_name
    add("lib/fake.rb", "puts \"\#{what}_for_later\", \"\#{size}x\#{size}\", format(\"%s_label\", what)\nready.for.pickup\nputs [\"we are\", \"ready for pickup now\"].join(\", \")\n")
    add("notes/list.txt", "Say when it is ready for pickup.\n")
    status, lines, = rename

    assert_equal 0, status, lines.inspect
  end

  # Places that give methods names which the text shows to be others.
  def test_definers_whose_names_are_shown
    add("lib/fake.rb", <<~'RUBY')
      class Stand < Base
        NAMES = %i[open closed].freeze
        LABELS = ["long".freeze, "short".freeze].freeze
        LABELS.each { |label| define_method(label) { 3 } }
        attr_accessor(*NAMES)
        NAMES.each_with_index { |name, index| define_method("#{name}_today?") { index } }
        NAMES.each_with_object([]) { |name, log| define_method(name) { log } }
        %w[small].each { define_method(_1) { 1 } }
        %w[large].each { define_method(it) { 2 } }
        { north: 1, south: 2 }.each { |side, number| define_method(side) { number } }
        [["left", 1]].each { |(side, number)| define_method(side) { number } }
        def self.made_for_counter(name, as: :plain)
          class_eval <<~CODE
            def #{name}_#{as} = "#{name}"
          CODE
          define_singleton_method(:"#{name}_kinds") { 7 }
        end
        made_for_counter :paper
        made_for_counter "card".freeze, as: :thick
        Row = Struct.new(:left, "right", keyword_init: true)
        enum :state, %w[waiting done].index_by(&:itself), prefix: true
        validates :state, presence: true
        scope :late, -> { where(state: names) }
        extend ERB::DefMethod
        def setup = 7
        def receive(thing) = thing
      end
      Stand.new.receive(names)
      load "lib/order.rb"
    RUBY
    add("test/stand_test.rb", "class StandTest\n  setup { def_erb_method(names) }\nend\n")
    status, lines, = rename

    assert_equal 0, status, lines.inspect
  end

  {
    "outside_tests" => ["lib/stand.rb", ""],
    "eval" => ["test/stand.rb", %q{class_eval "def self.setup(&work) = class_exec('ready', &work)"}],
    "symbol" => ["test/stand.rb", "define_singleton_method(:setup) { |&work| class_exec('ready', &work) }"],
    "string" => ["spec/stand.rb", "define_singleton_method('setup') { |&work| class_exec('ready', &work) }"],
    "alias" => ["features/stand.rb", "class << self; alias setup run; end"],
    "alias_method" => ["lib/stand_test.rb", "singleton_class.alias_method(:setup, :run)"],
    "list" => ["lib/stand_spec.rb", "%i[setup].each { |key| define_singleton_method(key) { |&work| class_exec('ready', &work) } }"]
  }.each do |kind, (path, definition)|
    define_method("test_refuses_shadowed_setup_#{kind}") do
      add(path, <<~RUBY)
        class Stand < Base
          extend ERB::DefMethod
          def self.run(&work) = class_exec("ready", &work)
          #{definition}
          setup { |one| def_erb_method(one + "_for_pickup?()", "x.erb") }
        end
      RUBY
      refused
    end
  end

  def test_refuses_library_macro_despite_scope_in_same_file
    add("lib/stand.rb", <<~RUBY)
      class Shelf < Base
        scope :def_erb_method, -> { all }
      end
      class Stand
        extend ERB::DefMethod
        def self.fill(one) = def_erb_method(one + "_for_pickup?()", "x.erb")
        fill("ready")
      end
    RUBY
    refused
  end

  # What a test lists stays in the test.
  def test_a_list_of_methods_in_a_test
    add("test/list_test.rb", "p Order.instance_methods.size\n")
    add("lib/fake.rb", "p(/pickup/)\n")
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
    "a helper changing a method parameter" => ["lib/fake.rb", "class Stand\n  def self.flip(s) = s.replace('?pukcip_rof_ydaer'.reverse)\n  def self.made_for_counter(s)\n    flip(s)\n    define_method(s) { true }\n  end\n  made_for_counter('a')\nend\n"],
    "a changed element of a constant" => ["lib/fake.rb", "class Stand\n  N = ['a']\n  N.first.replace('?pukcip_rof_ydaer'.reverse)\n  N.each { |n| define_method(n) { true } }\nend\n"],
    "a changed element through first" => ["lib/fake.rb", "class Stand\n  names = ['a']\n  names.first.replace('?pukcip_rof_ydaer'.reverse)\n  names.each { |n| define_method(n) { true } }\nend\n"],
    "a changed element through a subscript" => ["lib/fake.rb", "class Stand\n  names = ['a']\n  names[0].replace('?pukcip_rof_ydaer'.reverse)\n  names.each { |n| define_method(n) { true } }\nend\n"],
    "a changed element of a frozen constant" => ["lib/fake.rb", "class Stand\n  N = ['a'].freeze\n  N.first.replace('?pukcip_rof_ydaer'.reverse)\n  N.each { |n| define_method(n) { true } }\nend\n"],
    "a helper changing an element" => ["lib/fake.rb", "class Stand\n  def self.flip(s) = s.replace('?pukcip_rof_ydaer'.reverse)\n  names = ['a']\n  flip(names.first)\n  names.each { |n| define_method(n) { true } }\nend\n"],
    "a helper changing a local" => ["lib/fake.rb", "class Stand\n  def self.flip(s) = s.replace('?pukcip_rof_ydaer'.reverse)\n  n = 'a'\n  flip(n)\n  define_method(n) { true }\nend\n"],
    "a modified numbered parameter" => ["lib/fake.rb", "class Stand\n  ['a'].each { _1.replace('?pukcip_rof_ydaer'.reverse); define_method(_1) { true } }\nend\n"],
    "a modified it parameter" => ["lib/fake.rb", "class Stand\n  ['a'].each { it.replace('?pukcip_rof_ydaer'.reverse); define_method(it) { true } }\nend\n"],
    "a modified first element beside an accumulator" => ["lib/fake.rb", "class Stand\n  ['a'].each_with_object([]) { _1.replace('?pukcip_rof_ydaer'.reverse); define_method(_1) { true } }\nend\n"],
    "a block parameter passed to a mutator" => ["lib/fake.rb", "class Stand\n  def self.alter(s) = s.replace('?pukcip_rof_ydaer'.reverse)\n  ['a'].each { |key| alter(key); define_method(key) { true } }\nend\n"],
    "a method named by the accumulator" => ["lib/fake.rb", "class Stand\n  [:a].each_with_object('?pukcip_rof_ydaer'.reverse) { |_, name| define_method(name) { true } }\nend\n"],
    "a method named by the numbered accumulator" => ["lib/fake.rb", "class Stand\n  [:a].each_with_object('?pukcip_rof_ydaer'.reverse) { define_method(_2.to_sym) { true } }\nend\n"],
    "a method named by the destructured accumulator" => ["lib/fake.rb", "class Stand\n  [:a].each_with_object(['?pukcip_rof_ydaer'.reverse]) { |_, (name,)| define_method(name) { true } }\nend\n"],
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
    "respond_to?" => ["lib/fake.rb", "p 1 if thing.respond_to?(:ready_for_pickup?)\n"],
    "a hole filled from outside" => ["lib/fake.rb", "Stand.define_method(\"\#{ENV.fetch(\"PART\")}_for_pickup?\") { 7 }\n"],
    "a hole filled with a part of a class name" => ["lib/fake.rb", "Stand.define_method(\"\#{Already.name[2..].downcase}_for_pickup?\") { 7 }\n"],
    "a hole with a block in it" => ["lib/fake.rb", "Stand.define_method(\"\#{all.find { |one| one }}_for_pickup?\") { 7 }\n"],
    "a hole with a hash and a brace in a string" => ["lib/fake.rb", "Stand.define_method(\"\#{{ a: \"}\" }[key]}_for_pickup?\") { 7 }\n"],
    "format" => ["lib/fake.rb", "Stand.define_method(format(\"%s_for_pickup?\", one)) { 7 }\n"],
    "a percent" => ["lib/fake.rb", "Stand.define_method(\"ready_for_%<what>s?\" % one) { 7 }\n"],
    "a join of a list written out" => ["lib/fake.rb", "Stand.define_method([one, \"for\", \"pickup?\"].join(\"_\")) { 7 }\n"],
    "a join of lists of words" => ["lib/fake.rb", "[%w[ready for pickup], %w[open for all]].each { |one| Stand.define_method(one.join(\"_\")) { 7 } }\n"],
    "dashes" => ["lib/fake.rb", "Stand.define_method(\"ready-for-pickup\".tr(\"-\", \"_\")) { 7 }\n"],
    "camel case" => ["lib/fake.rb", "Stand.define_method(\"readyForPickup\".underscore) { 7 }\n"],
    "capital letters" => ["lib/fake.rb", "Stand.define_method(\"READY_FOR_PICKUP\".downcase) { 7 }\n"],
    "spaces" => ["lib/fake.rb", "Stand.define_method(\"Ready for pickup\".parameterize(separator: \"_\")) { 7 }\n"],
    "a longer name" => ["lib/fake.rb", "Stand.define_method(:show_ready_for_pickup.to_s.delete_prefix(\"show_\")) { 7 }\n"],
    "a short key" => ["lib/fake.rb", "def self.stand(ready_for_pickup) = OpenStruct.new(ready_for_pickup:)\n"],
    "the parameters of a method" => ["lib/fake.rb", "class Stand\n  def self.make(ready_for_pickup) = 1\n  method(:make).parameters.each { |_, one| define_method(one) { 7 } }\nend\n"],
    "a macro with the name of a title" => ["lib/fake.rb", "class Stand\n  def self.feature(name) = define_method(name) { 7 }\n  feature \"ready_for_pickup?\"\nend\n"],
    "a program that puts writes" => ["lib/fake.rb", "File.open(\"made.rb\", \"w\") { |f| f.puts \"class Stand; def ready_for_pickup? = 7; end\" }\n"],
    "define_method of method_missing" => ["lib/fake.rb", "Stand.define_method(:method_missing) { |name, *| name }\n"],
    "an alias of method_missing" => ["lib/fake.rb", "class Stand\n  def any(name, *) = name\n  alias method_missing any\nend\n"],
    "a list in a text file" => ["fields.txt", "ready_for_pickup?\n"],
    "a heading of a CSV" => ["fields.csv", "Order,Ready for pickup\n1,2\n"],
    "a file in a folder with a dot" => [".shop/fields", "ready_for_pickup?\n"],
    "the names of files" => ["lib/fake.rb", "Dir[\"parts/*\"].each { |one| Stand.define_method(File.basename(one, \".*\").tr(\"-\", \"_\")) { 7 } }\n"],
    "a link of a page" => ["app/views/a.html.erb", "<a href=\"/orders?sort=ready_for_pickup\">x</a>\n"],
    "a field of a page" => ["app/views/a.html.erb", "<input name=\"order[ready_for_pickup]\">\n"],
    "a name added up" => ["lib/fake.rb", "%w[ready].each { |one| Stand.define_method(one + \"_for\" + \"_pickup?\") { 7 } }\n"],
    "a name with a part replaced" => ["lib/fake.rb", "Stand.define_method(\"open_for_pickup?\".sub(\"open\", \"ready\")) { 7 }\n"],
    "a string changed in place" => ["lib/fake.rb", "%w[ready].each { |one|\n  one << \"_for_pickup?\"\n  Stand.define_method(one) { 7 }\n}\n"],
    "a list changed in place" => ["lib/fake.rb", "NAMES = %w[ready]\nNAMES << ENV.fetch(\"NAME\")\nNAMES.each { |one| Stand.define_method(one) { 7 } }\n"],
    "a Struct of a list from a call" => ["lib/fake.rb", "Stand = Struct.new(*File.read(\"fields\").split.map(&:to_sym))\n"],
    "a Struct under another name" => ["lib/fake.rb", "Base = Struct\nStand = Base.new(*names)\n"],
    "accessors of a list from a call" => ["lib/fake.rb", "class Stand\n  attr_accessor(*names)\nend\n"],
    "code from a file" => ["lib/fake.rb", "Stand.class_eval(File.read(\"stand.txt\"))\n"],
    "code with a whole part left open" => ["lib/fake.rb", "Stand.class_eval(\"\#{body}\\n\")\n"],
    "a definer run by send" => ["lib/fake.rb", "Stand.send(:define_method, name) { 7 }\n"],
    "a definer held as a value" => ["lib/fake.rb", "%i[define_method].each { |one| Stand.send(one, name) { 7 } }\n"],
    "a definer under another name" => ["lib/fake.rb", "class Stand\n  class << self\n    alias made define_method\n  end\n  made(name) { 7 }\nend\n"],
    "a macro of the project with a value from a call" => ["lib/fake.rb", "class Stand\n  def self.made_for_counter(name) = define_method(name) { 7 }\n  made_for_counter names.first\nend\n"],
    "a macro of the project run by its name" => ["lib/fake.rb", "class Stand\n  def self.made_for_counter(name) = define_method(name) { 7 }\n  send(:made_for_counter, ARGV.first)\nend\n"],
    "a macro of a library with a value from a call" => ["lib/fake.rb", "class Stand < Base\n  monetize names.first\nend\n"],
    "an association with a hole" => ["lib/fake.rb", "class Stand < Base\n  KINDS.each { |kind| has_many :\"\#{kind}_for\" }\nend\n"],
    "states from a call" => ["lib/fake.rb", "class Stand < Base\n  enum :state, states.index_by(&:itself)\nend\n"],
    "a file of another kind that is loaded" => ["lib/fake.rb", "load \"stand.txt\"\n"],
    "Ruby under vendor" => ["vendor/stand/lib/stand.rb", "class Stand\n  def ready_for_pickup? = 7\nend\n"],
    "a name whose parts are all shown" => ["lib/fake.rb", "A = \"ready_for\"\nB = \"pickup\"\nStand.define_method(\"\#{A}_\#{B}?\") { 7 }\n"],
    "an accessor whose parts are all shown" => ["lib/fake.rb", "class Stand\n  %w[ready open].each { |a| %w[pickup sale].each { |b| attr_reader :\"\#{a}_for_\#{b}\" } }\nend\n"],
    "code in two strings" => ["lib/fake.rb", "Stand.class_eval(\"def ready_for\" \"_pickup? = 7\")\n"],
    "a macro of a library in a method of the class" => ["lib/fake.rb", "require \"erb\"\nclass Stand\n  extend ERB::DefMethod\n  def self.fill(one) = def_erb_method(one + \"_for_pickup?()\", \"x.erb\")\nend\n"],
    "a macro of a library in the block of another" => ["lib/fake.rb", "require \"erb\"\nclass Stand\n  extend ERB::DefMethod\n  %w[ready].each { |one| tap { def_erb_method(one + \"_for_pickup?()\", \"x.erb\") } }\nend\n"],
    "a macro of a library in a block of a test of its own" => ["lib/fake.rb", "require \"erb\"\nclass Stand\n  extend ERB::DefMethod\n  def self.test(one) = yield\n  test(\"ready\") { %w[ready].each { |one| def_erb_method(one + \"_for_pickup?()\", \"x.erb\") } }\nend\n"],
    "a list of methods and a test in two files" => ["lib/fake.rb", "NAMES = Order.instance_methods\n", "lib/pick.rb", "NAMES.select { _1.end_with?(\"_pickup?\") }\n"]
  }.each do |what, files|
    define_method("test_refuses_for_#{what.gsub(/\W+/, "_")}") do
      files.each_slice(2) { |path, text| add(path, text) }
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
