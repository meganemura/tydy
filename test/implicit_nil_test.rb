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

  def run_case(body, blocked: true, destination: "heading", rescue_error: true)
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
      assert kind(rows, "blocker").any? { _1["fix"].include?("implicitly-returns-nil") }, rows.inspect
      assert_equal source, file("lib/desk.rb")
      assert_equal sig, file("sig/desk.rbs")
    else
      assert_includes file("lib/desk.rb"), ".#{destination}"
    end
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
