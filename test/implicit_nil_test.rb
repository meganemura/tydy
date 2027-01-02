# frozen_string_literal: true

require "test_helper"

class ImplicitNilTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("implicit-nil")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "sig/desk.rbs"), <<~RBS)
      class Shelf
        def title: () -> String
      end
      class Desk
        def read: (Array[Shelf], Hash[Symbol, Shelf]) -> untyped
      end
    RBS
  end

  def run_case(body, blocked: true, destination: "heading", rescue_error: true, literal: false)
    source = <<~RUBY
      class Shelf
        def title = "tea"
      end
      class Desk
        def read(items, lookup)
          #{body}
        #{'rescue NoMethodError => error; error.name.to_s' if rescue_error}
        end
      end
    RUBY
    File.write(File.join(@copy, "lib/desk.rb"), source)
    sig = file("sig/desk.rbs")
    status, rows, = tydy("rename", "Shelf#title", destination, "--strict", "--write")
    assert_equal blocked ? 1 : 0, status, [body, rows].inspect
    if blocked
      assert(kind(rows, "blocker").any? do |row|
        literal ? row["reason"].include?("names the method by a literal") : row["fix"].include?("implicitly-returns-nil")
      end, rows.inspect)
      assert_equal source, file("lib/desk.rb")
      assert_equal sig, file("sig/desk.rbs")
    else
      assert_includes file("lib/desk.rb"), "#{literal ? ":" : "."}#{destination}"
    end
  end

  def test_an_interface_can_declare_both_nullable_and_regular_lookups
    signature = file("sig/desk.rbs").sub("Array[Shelf]", "_Shelves")
    File.write(File.join(@copy, "sig/desk.rbs"), signature + <<~RBS)
      interface _Shelves
        def first: %a{implicitly-returns-nil} () -> Shelf
        def fetch: (Integer) -> Shelf
      end
    RBS
    run_case("items.first.title", destination: "to_i", rescue_error: false)
    run_case("items.fetch(0).title", blocked: false)
  end

  def test_missing_elements_expose_the_failed_selector
    ["items.first.title", "items.last.title", "items[3].title", "lookup[:key].title",
     "(items.first).title", "row = items.first; row.title"].each { run_case(_1) }
  end

  def test_nil_can_answer_the_destination_without_a_handler
    run_case("items.first.title", destination: "to_i", rescue_error: false)
  end

  def test_branch_results_can_supply_the_receiver
    run_case("(case items.length; when 0 then items.first; else items.fetch(0); end).title")
    run_case("(case items.length; when 1 then items.fetch(0); else items.last; end).title")
    run_case("(begin; items.first; end).title")
    run_case("(begin; items.fetch(0); rescue IndexError; items.first; end).title")
    run_case("(items.fetch(0) rescue items.first).title")
  end

  def test_predicates_do_not_supply_the_receiver
    run_case("(case items.first; when nil then items.fetch(0); else items.fetch(1); end).title", blocked: false)
  end

  def test_ensure_does_not_supply_the_receiver
    run_case("(begin; items.fetch(0); ensure; items.first; end).title", blocked: false)
  end

  def define_picker(expression)
    File.write(File.join(@copy, "lib/picker.rb"), <<~RUBY)
      class Picker
        def self.pick(items)
          #{expression}
        end

        def self.delegate(items) = pick(items)
      end
    RUBY
    File.write(File.join(@copy, "sig/picker.rbs"), <<~RBS)
      class Picker
        def self.pick: (Array[Shelf]) -> Shelf
        def self.delegate: (Array[Shelf]) -> Shelf
      end
    RBS
  end

  def test_returned_arguments_cross_calls_and_keep_their_position
    File.write(File.join(@copy, "lib/picker.rb"), <<~RUBY)
      class Picker
        def self.pass(other, item) = item
        def self.forward(item, other) = pass(other, item)
        def self.pick(item, other) = forward(item, other)
        def self.repeat(item, stop) = stop ? item : repeat(item, true)
      end
    RUBY
    File.write(File.join(@copy, "sig/picker.rbs"), <<~RBS)
      class Picker
        def self.pass: (Shelf, Shelf) -> Shelf
        def self.forward: (Shelf, Shelf) -> Shelf
        def self.pick: (Shelf, Shelf) -> Shelf
        def self.repeat: (Shelf, bool) -> Shelf
      end
    RBS
    run_case("Picker.pick(items.first, Shelf.new).title", destination: "to_i", rescue_error: false)
    run_case("Picker.repeat(items.first, false).title", destination: "to_i", rescue_error: false)
    run_case("Picker.pick(Shelf.new, items.first).title; Picker.repeat(Shelf.new, false).title", blocked: false)
  end

  def test_defaults_can_return_earlier_arguments
    File.write(File.join(@copy, "lib/picker.rb"), <<~RUBY)
      class Picker
        def self.pick(item, copy = item, chosen: copy) = chosen
      end
    RUBY
    File.write(File.join(@copy, "sig/picker.rbs"), <<~RBS)
      class Picker
        def self.pick: (Shelf, ?Shelf, ?chosen: Shelf) -> Shelf
      end
    RBS
    run_case("Picker.pick(items.first).title", destination: "to_i", rescue_error: false)
    run_case("Picker.pick(Shelf.new, items.last).title")
    run_case("Picker.pick(items.first, Shelf.new).title; Picker.pick(items.last, chosen: Shelf.new).title", blocked: false)
  end

  def test_an_array_splat_can_supply_a_missing_argument
    File.write(File.join(@copy, "lib/picker.rb"), "class Picker; def self.pick(item) = item; end\n")
    File.write(File.join(@copy, "sig/picker.rbs"), "class Picker\n  def self.pick: (Shelf) -> Shelf\nend\n")
    run_case("Picker.pick(*[items.first]).title", destination: "to_i", rescue_error: false)
    run_case("args = [items.first]; Picker.pick(*args).title", destination: "to_i", rescue_error: false)
    run_case("args = []; args << items.first; Picker.pick(*args).title", destination: "to_i", rescue_error: false)
    run_case("args = []; other = args; other.push(items.first); Picker.pick(*args).title", destination: "to_i", rescue_error: false)
    run_case("Picker.pick(*[*[items.first]]).title", destination: "to_i", rescue_error: false)
    run_case("Picker.pick(*[*[Shelf.new]]).title; Picker.pick(*[Shelf.new]).title", blocked: false)
  end

  def test_a_double_splat_can_supply_a_missing_keyword
    File.write(File.join(@copy, "lib/picker.rb"), "class Picker; def self.pick(item:) = item; end\n")
    File.write(File.join(@copy, "sig/picker.rbs"), "class Picker\n  def self.pick: (item: Shelf) -> Shelf\nend\n")
    run_case("Picker.pick(**{item: items.first}).title", destination: "to_i", rescue_error: false)
    run_case("args = {item: items.first}; Picker.pick(**args).title", destination: "to_i", rescue_error: false)
    run_case("Picker.pick(**{item: Shelf.new}).title", blocked: false)
  end

  def test_an_omitted_argument_can_supply_a_missing_element
    File.write(File.join(@copy, "lib/picker.rb"), <<~RUBY)
      class Picker
        def self.pick(items, item = items.first) = item
        def self.named(items, item: items.last) = item
      end
    RUBY
    File.write(File.join(@copy, "sig/picker.rbs"), <<~RBS)
      class Picker
        def self.pick: (Array[Shelf], ?Shelf) -> Shelf
        def self.named: (Array[Shelf], ?item: Shelf) -> Shelf
      end
    RBS
    run_case("Picker.pick(items).title", destination: "to_i", rescue_error: false)
    run_case("Picker.named(items).title", destination: "to_i", rescue_error: false)
    run_case("Picker.pick(items, lookup[:missing]).title")
    run_case("Picker.pick(items, Shelf.new).title; Picker.named(items, item: Shelf.new).title", blocked: false)
  end

  def test_returned_keywords_are_matched_by_name
    File.write(File.join(@copy, "lib/picker.rb"), "class Picker; def self.pick(item:, other:) = item; end\n")
    File.write(File.join(@copy, "sig/picker.rbs"), "class Picker\n  def self.pick: (item: Shelf, other: Shelf) -> Shelf\nend\n")
    run_case("Picker.pick(other: Shelf.new, item: items.first).title", destination: "to_i", rescue_error: false)
    run_case("Picker.pick(other: items.first, item: Shelf.new).title", blocked: false)
  end

  def test_only_arguments_that_supply_the_receiver_block_the_rename
    File.write(File.join(@copy, "lib/picker.rb"), <<~RUBY)
      class Picker
        def self.pick(other, item)
          chosen = item
          return chosen
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/picker.rbs"), <<~RBS)
      class Picker
        def self.pick: (Shelf, Shelf) -> Shelf
      end
    RBS

    run_case("Picker.pick(Shelf.new, items.first).title", destination: "to_i", rescue_error: false)
    run_case("(items.empty? ? Picker.pick(Shelf.new, Shelf.new) : Picker.pick(Shelf.new, lookup[:missing])).title")
    run_case("Picker.pick(items.first, Shelf.new).title", blocked: false)
  end

  def test_another_method_can_return_an_implicitly_missing_element
    define_picker("items.first")
    run_case("Picker.pick(items).title", destination: "to_i", rescue_error: false)
    run_case("Picker.delegate(items).title")
    define_picker("row = items.last; return row if items.empty?; items.fetch(0)")
    run_case("Picker.delegate(items).title")
    define_picker("items.empty? ? items.first : delegate(items)")
    run_case("Picker.delegate(items).title")
  end

  def test_an_ignored_lookup_does_not_supply_the_result
    define_picker("items.first; items.fetch(0)")
    run_case("Picker.delegate(items).title", blocked: false)
  end

  def test_recursive_calls_do_not_loop
    define_picker("items.empty? ? delegate(items) : items.fetch(0)")
    run_case("Picker.delegate(items).title", blocked: false)
  end

  def test_named_dispatch_can_start_answering_on_nil
    %w[send public_send __send__ method].each do |dispatcher|
      run_case("items.first.#{dispatcher}(:title)", destination: "to_i", rescue_error: false, literal: true)
    end
    run_case('item = lookup[:key]; item.send("title")', literal: true)
  end

  def test_safe_navigation_can_skip_the_dispatcher
    run_case("items.first&.send(:title)", blocked: false, literal: true)
  end

  def test_a_fetch_can_supply_a_named_receiver
    run_case("items.fetch(0).public_send(:title)", blocked: false, literal: true)
  end

  def test_a_safe_send_skips_nil
    run_case("items.first&.title", blocked: false)
  end

  def test_an_overload_returning_an_array_is_not_the_element_lookup
    run_case("items.first(1).fetch(0).title", blocked: false)
  end

  def test_fetch_raises_before_sending_the_selector
    run_case("items.fetch(0).title", blocked: false)
  end
end
