# frozen_string_literal: true

# A send whose name is made at run time keeps the rename's assumption only
# when it can reach the method by its receiver's type and possible names.
require "test_helper"

class RunTimeNameTest < Minitest::Test
  include FixtureProject

  def test_a_receiver_can_include_two_unrelated_modules
    source = <<~RUBY
      module Sale
        def title = "tea"
      end
      module Label
      end
      class Shelf
        include Sale
        include Label
      end
      class Desk
        def read(item)
          key = :heading
          item.public_send(key) rescue "missing"
        end
      end
    RUBY
    sig = <<~RBS
      module Sale
        def title: () -> String
      end
      module Label
      end
      class Shelf
        include Sale
        include Label
      end
      class Desk
        def read: (Label) -> String
      end
    RBS
    File.write(File.join(@copy, "lib/desk.rb"), source)
    [sig, sig.sub("  include Sale\n", "")].each do |signature|
      File.write(File.join(@copy, "sig/desk.rbs"), signature)
      status, rows, = tydy("rename", "Sale#title", "heading", "--strict", "--write")
      assert_equal 1, status, rows.inspect
      assert_includes kind(rows, "blocker").map { [_1["line"], _1["reason"]] }, [13, "public_send names a method at run time"]
      assert_equal source, file("lib/desk.rb")
      assert_equal signature, file("sig/desk.rbs")
    end
  end

  def test_parentheses_do_not_change_which_receivers_reach_the_method
    calls = Tydy::Calls.check(@copy, command: [ENV.fetch("TYDY_TEST_CHECKER", "steep")])
    desk = calls.files.find { _1["path"] == "lib/desk.rb" }
    send_call = desk.fetch("calls").find { _1["method_name"] == "send" && _1.dig("start", "line") == 12 }
    path = File.join(@copy, "calls.json")
    {
      "::Robot | ::Desk" => false,
      "(::Robot | ::Desk)" => false,
      "(::Robot | (::Desk | ::Shelf))" => true,
      "(::Robot | untyped)" => true,
      "::Robot | ::Missing" => true,
      "::Robot | Shelf" => true,
      "::Robot?" => true,
      "::Robot)" => true,
      "::Array[::Robot] & ::Array[::Desk]" => true
    }.each do |type, reaches|
      send_call["receiver_type"] = type
      File.write(path, JSON.generate(calls.json))
      status, rows, = tydy("refs", "Shelf#title", "--calls", path)
      assert_equal 0, status, rows.inspect
      lines = kind(rows, "assumption").select { _1["reason"].end_with?("names a method at run time") }.map { _1["line"] }
      assert_equal reaches, lines.include?(12), type
    end
  end

  def test_a_class_object_can_receive_the_renamed_singleton_method
    source = <<~RUBY
      class Sale
        def self.title = "tea"
      end
      class Desk
        def read(item)
          key = :heading
          item.public_send(key) rescue "missing"
        end
      end
    RUBY
    File.write(File.join(@copy, "lib/desk.rb"), source)
    %w[Class Module Object].each do |type|
      sig = <<~RBS
        class Sale
          def self.title: () -> String
        end
        class Desk
          def read: (#{type}) -> String
        end
      RBS
      File.write(File.join(@copy, "sig/desk.rbs"), sig)
      status, rows, = tydy("rename", "Sale.title", "heading", "--strict", "--write")
      assert_equal 1, status, rows.inspect
      assert_includes kind(rows, "blocker").map { _1["reason"] }, "public_send names a method at run time"
      assert_equal source, file("lib/desk.rb")
      assert_equal sig, file("sig/desk.rbs")
    end
  end

  def test_a_block_call_must_end_at_the_block_or_its_own_closing_parenthesis
    ruby = "lib/desk.rb"
    File.write(File.join(@copy, ruby), file(ruby).sub("robot.send(name)", "robot.send(name) { 9 }"))
    calls = Tydy::Calls.check(@copy, command: [ENV.fetch("TYDY_TEST_CHECKER", "steep")])
    desk = calls.files.find { _1["path"] == ruby }
    entry = desk.fetch("calls").find { _1["method_name"] == "send" && _1.dig("start", "line") == 12 }
    path = File.join(@copy, "calls.json")
    close = file(ruby).lines.fetch(11).index(")") + 1
    [["block", close, false], ["block", close - 1, true], ["send", close, true], ["block", close + 6, false]].each do |node, column, reaches|
      entry["node"] = node
      entry.fetch("end")["column"] = column
      File.write(path, JSON.generate(calls.json))
      status, rows, = tydy("refs", "Shelf#title", "--calls", path)
      assert_equal 0, status, rows.inspect
      assert_equal reaches, kind(rows, "assumption").any? { _1["line"] == 12 }, [node, column].inspect
    end
  end

  def test_a_constant_can_hold_the_target_even_with_space_before_the_dot
    sig = <<~RBS
      class Sale
        def self.title: () -> String
      end
      Choice: singleton(Sale)
      class Desk
        def read: () -> String
      end
    RBS
    File.write(File.join(@copy, "sig/desk.rbs"), sig)
    [".", " .", "\n      .", "&."].each do |op|
      source = <<~RUBY
        class Sale
          def self.title = "tea"
        end
        Choice = Sale
        class Desk
          def read
            key = :heading
            Choice#{op}public_send(key) rescue "missing"
          end
        end
      RUBY
      File.write(File.join(@copy, "lib/desk.rb"), source)
      status, rows, = tydy("rename", "Sale.title", "heading", "--strict", "--write")
      assert_equal 1, status, rows.inspect
      assert_includes kind(rows, "blocker").map { _1["reason"] }, "public_send names a method at run time"
      assert_equal source, file("lib/desk.rb")
      assert_equal sig, file("sig/desk.rbs")
    end
  end

  def test_super_can_supply_a_selector_not_passed_by_direct_callers
    sig = <<~RBS
      class Shelf
        def title: () -> String
        def price: () -> String
      end
      class Desk
        def read: (Shelf, Symbol) -> String
        def both: (Shelf) -> String
      end
      class Child < Desk
        def read: (Shelf, Symbol) -> String
      end
    RBS
    File.write(File.join(@copy, "sig/desk.rbs"), sig)
    [
      "def read(item, key) = super",
      "def read(item, key) = super(item, key)",
      "def read(item, key) = [key].map { super(item, _1) }.first",
      "define_method(:read) { |item, key| super(item, key) }"
    ].each do |implementation|
      ruby = <<~RUBY
        class Shelf
          def title = "tea"
          def price = "3"
        end
        class Desk
          def read(item, key)
            item.public_send(key) rescue "missing"
          end
          def both(item)
            read(item, :price)
            Child.new.read(item, :heading)
          end
        end
      RUBY
      child = "class Child < Desk\n  #{implementation}\nend\n"
      # A plugin may supply an implementation outside the checked paths.
      # Steep cannot type super in a define_method block.
      if implementation.start_with?("define_method")
        File.write(File.join(@copy, "plugin.rb"), child)
      else
        ruby += child
      end
      File.write(File.join(@copy, "lib/desk.rb"), ruby)
      [[], ["--strict"]].each do |flags|
        status, rows, = tydy("rename", "Shelf#title", "heading", *flags, "--write")
        assert_equal 1, status, rows.inspect
        assert_includes kind(rows, "blocker").map { _1["reason"] }, "public_send names a method at run time"
        assert_equal ruby, file("lib/desk.rb")
        assert_equal sig, file("sig/desk.rbs")
        scope = Module.new
        scope.module_eval(file("lib/desk.rb"))
        scope.module_eval(file("plugin.rb")) if implementation.start_with?("define_method")
        assert_equal "missing", scope.const_get(:Desk).new.both(scope.const_get(:Shelf).new)
      end
    end
  end

  def test_unresolved_capture_preserves_known_hits_and_prevents_strict_proof
    source = file("lib/desk.rb") + <<~RUBY
      class Desk
        def capture(object, operation, key)
          object.public_send(operation, key)
        end
        def example(object, key)
          capture(object, :fetch, key)
        end
      end
    RUBY
    File.open(File.join(@copy, "sig/desk.rbs"), "a") do |sig|
      sig.puts "class Desk", "  def capture: (untyped, Symbol, Symbol) -> untyped",
               "  def example: (untyped, Symbol) -> untyped", "end"
    end
    File.write(File.join(@copy, "lib/desk.rb"), source)
    assert_includes run_time_lines("Shelf#title", "heading"), 49
    [["title", "heading", "--strict"], ["price", "cost"]].each do |name, target, *flags|
      status, rows, = tydy("rename", "Shelf#" + name, target, *flags, "--write")
      assert_equal 1, status, rows.inspect
      assert kind(rows, "blocker").any? { _1["line"] == 49 }, rows.inspect
      assert_equal source, file("lib/desk.rb")
    end
  end

  def test_a_parameter_can_request_a_method_handle
    ruby = file("lib/desk.rb").sub("by_parameter(shelf, :price)", <<~'SOURCE')
      by_parameter(shelf, :price)
      capture(:method, :"\x62y_parameter").call(shelf, :heading)
    SOURCE
    ruby += "class Desk\n  def capture(operation, key) = public_send(operation, key)\nend\n"
    File.open(File.join(@copy, "sig/desk.rbs"), "a") do |sig|
      sig.puts "class Desk", "  def capture: (Symbol, Symbol) -> untyped", "end"
    end
    [ruby, ruby.sub(':"\x62y_parameter"', ':by_parameter')].each do |source|
      File.write(File.join(@copy, "lib/desk.rb"), source)
      status, rows, = tydy("rename", "Shelf#title", "heading", "--write")
      assert_equal 1, status, rows.inspect
      assert kind(rows, "blocker").any? { _1["line"] == 49 }, rows.inspect
      assert_equal source, file("lib/desk.rb")
    end
  end

  def test_evaluated_definitions_can_only_leave_an_assumption
    ruby = file("lib/desk.rb") + <<~'SOURCE'
      class Helpers
        def self.install(name)
          class_eval("def #{name}; 1; end")
        end
        install(:other)
      end
    SOURCE
    File.write(File.join(@copy, "lib/desk.rb"), ruby)
    File.open(File.join(@copy, "sig/desk.rbs"), "a") do |sig|
      sig.puts "class Helpers", "  def self.install: (Symbol) -> untyped", "end"
    end
    assert_includes run_time_lines("Shelf#title", "heading"), 49
    status, rows, = tydy("rename", "Shelf#title", "heading", "--strict", "--write")
    assert_equal 1, status
    assert kind(rows, "blocker").any? { _1["line"] == 49 }, rows.inspect
    assert_equal ruby, file("lib/desk.rb")
  end

  def test_forwarding_a_block_does_not_create_a_symbol_proc
    source = file("lib/desk.rb") + <<~RUBY
      def forward(&block)
        [1].each(&block)
      end
      def anonymous(&)
        [1].each(&)
      end
    RUBY
    File.write(File.join(@copy, "lib/desk.rb"), source)
    assert_equal [20], run_time_lines("Shelf#title", "heading")
  end

  def test_indirect_callers_can_hide_a_second_selector

    [
      'send(:"\x62y_parameter", shelf, :heading)',
      'public_send("by_" "parameter", shelf, :heading)',
      'send(:__send__, "by_" "parameter", shelf, :heading)',
      'method("by_" "parameter").call(shelf, :heading)',
      ':"\x62y_parameter".to_proc.call(self, shelf, :heading)',
      '("by_" "parameter").to_sym.to_proc.call(self, shelf, :heading)',
      ':"\x62y_parameter".send(:to_proc).call(self, shelf, :heading)',
      'proc { |&fn| fn.call(self, shelf, :heading) }.call(&:"\x62y_parameter")',
      'proc { |&fn| fn.call(self, :"\x62y_parameter", shelf, :heading) }.call(&:send)',
      'op = :method; send(op, :"\x62y_parameter").call(shelf, :heading)',
      'op = :method; key = :"\x62y_parameter"; send(op, key).call(shelf, :heading)'
    ].each do |extra|
      original = file("lib/desk.rb")
      source = original.sub("by_parameter(shelf, :price)", "by_parameter(shelf, :price)\n    #{extra}")
      File.write(File.join(@copy, "lib/desk.rb"), source)
      status, rows, = tydy("rename", "Shelf#title", "heading", "--write")
      assert_equal 1, status, rows.inspect
      assert kind(rows, "blocker").any? { _1["line"] == 49 && _1["reason"] == "send names a method at run time" }, rows.inspect
      assert_equal source, file("lib/desk.rb")
      File.write(File.join(@copy, "lib/desk.rb"), original)
    end
  end

  def test_an_alias_can_pass_a_selector_missing_from_direct_calls
    source = <<~RUBY
      class Shelf
        def title = "tea"
        def price = "3"
      end
      class Desk
        def read(item, key)
          item.public_send(key) rescue "missing"
        end
        alias fetch read
        def both(item)
          read(item, :price)
          fetch(item, :heading)
        end
      end
    RUBY
    sig = <<~RBS
      class Shelf
        def title: () -> String
        def price: () -> String
      end
      class Desk
        def read: (Shelf, Symbol) -> String
        alias fetch read
        def both: (Shelf) -> String
      end
    RBS
    File.write(File.join(@copy, "sig/desk.rbs"), sig)
    [
      "alias fetch read",
      "alias_method :fetch, :read",
      'class_eval("alias fetch read")',
      'module_eval("alias " + "fetch read")',
      'send(:class_eval, "alias fetch read")',
      'send(:alias_method, :fetch, :"\x72ead")',
      'send(:__send__, :alias_method, :fetch, "re" "ad")',
      'method(:alias_method).call(:fetch, :"\x72ead")'
    ].each do |declaration|
      ruby = source.sub("alias fetch read", declaration)
      File.write(File.join(@copy, "lib/desk.rb"), ruby)
      [[], ["--strict"]].each do |flags|
        status, rows, = tydy("rename", "Shelf#title", "heading", *flags, "--write")
        assert_equal 1, status, rows.inspect
        assert_includes kind(rows, "blocker").map { _1["reason"] }, "public_send names a method at run time"
        assert_equal ruby, file("lib/desk.rb")
        assert_equal sig, file("sig/desk.rbs")
      end
    end
  end

  def test_chained_callers_do_not_hide_a_computed_argument
    source = <<~RUBY
      class Shelf
        def title = "tea"
        def price = 3
      end
      class Desk
        def pick(field)
          Shelf.new.send(field)
          self
        end
        def both(name)
          pick(name).pick(:price)
        end
      end
    RUBY
    sig = <<~RBS
      class Shelf
        def title: () -> String
        def price: () -> Integer
      end
      class Desk
        def pick: (Symbol) -> Desk
        def both: (Symbol) -> Desk
      end
    RBS
    File.write(File.join(@copy, "lib/desk.rb"), source)
    File.write(File.join(@copy, "sig/desk.rbs"), sig)
    assert_equal [7], run_time_lines("Shelf#title", "heading")
    status, rows, = tydy("rename", "Shelf#title", "heading", "--strict", "--write")
    assert_equal 1, status, rows.inspect
    assert_equal source, file("lib/desk.rb")
  end

  def test_strict_checks_each_send_in_a_chain_with_a_shared_start
    source = <<~RUBY
      class Shelf
        def title = "tea"
      end
      class Robot
        def shelf = Shelf.new
      end
      class Desk
        def read(robot, first, second)
          "棚"; robot.send(first).send(second)
          robot.send(first).send(second)
        end
      end
    RUBY
    sig = <<~RBS
      class Shelf
        def title: () -> String
      end
      class Robot
        def shelf: () -> Shelf
      end
      class Desk
        def read: (Robot, Symbol, Symbol) -> untyped
      end
    RBS
    File.write(File.join(@copy, "lib/desk.rb"), source)
    File.write(File.join(@copy, "sig/desk.rbs"), sig)
    assert_equal [9, 10], run_time_lines("Shelf#title", "heading")
    assert_equal [9, 9, 10, 10], run_time_lines("Robot#shelf", "rack")
    status, rows, = tydy("rename", "Shelf#title", "heading", "--strict", "--write")
    assert_equal 1, status, rows.inspect
    assert_equal source, file("lib/desk.rb")
    assert_equal sig, file("sig/desk.rbs")
  end

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/desk.rb"), <<~RUBY)
      class Shelf
        def title = "tea"
        def price = 3
      end

      class Robot
        def ping = "beep"
      end

      class Desk
        def by_receiver(robot, name)
          robot.send(name)
        end

        def by_self(name)
          send(name)
        end

        def by_untyped(thing, name)
          thing.send(name)
        end

        def by_constant(name)
          Math.send(name, 1.0)
        end

        def by_block(shelf)
          %i[price].each { |n| shelf.send(n) }
        end

        def by_hash(shelf)
          { cost: :price }.each { |_label, n| shelf.send(n) }
        end

        def by_interpolation(shelf)
          [:pri].each { |n| shelf.public_send("\#{n}ce") }
        end

        def by_prefix(shelf, part)
          shelf.send("raw_\#{part}")
        end

        def by_local(shelf)
          field = :price
          shelf.send(field)
        end

        def by_parameter(shelf, field)
          shelf.send(field)
        end

        def caller(shelf)
          by_parameter(shelf, :price)
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/desk.rbs"), <<~RBS)
      class Shelf
        def title: () -> String
        def price: () -> Integer
      end

      class Robot
        def ping: () -> String
      end

      class Desk
        def by_receiver: (Robot robot, Symbol name) -> untyped
        def by_self: (Symbol name) -> untyped
        def by_untyped: (untyped thing, Symbol name) -> untyped
        def by_constant: (Symbol name) -> untyped
        def by_block: (Shelf shelf) -> untyped
        def by_hash: (Shelf shelf) -> untyped
        def by_interpolation: (Shelf shelf) -> untyped
        def by_prefix: (Shelf shelf, String part) -> untyped
        def by_local: (Shelf shelf) -> untyped
        def by_parameter: (Shelf shelf, Symbol field) -> untyped
        def caller: (Shelf shelf) -> untyped
      end
    RBS
  end

  def test_strict_points_to_both_runtime_messages_after_a_multibyte_character
    row = '    "茶"; thing.send(name); thing.send(name)'
    path = "lib/desk.rb"
    File.write(File.join(@copy, path), file(path).sub("    thing.send(name)", row))
    before = [file(path), file("sig/desk.rbs")]
    status, lines, = tydy("rename", "Shelf#title", "heading", "--strict", "--write")
    assert_equal 1, status, lines.inspect
    calls = kind(lines, "blocker").select { _1["reason"] == "send names a method at run time" }
    columns = [row.index("send") + 1, row.rindex("send") + 1]
    assert_equal columns, calls.map { _1["fix"][/column (\d+)/, 1].to_i }
    assert_equal before, [file(path), file("sig/desk.rbs")]
  end

  def test_a_chained_send_is_reported_on_the_line_of_the_message
    path = "lib/desk.rb"
    File.write(File.join(@copy, path), file(path).sub("thing.send(name)", "thing\n      .send(name)"))
    assert_equal [21], run_time_lines("Shelf#title", "heading")
    status, lines, = tydy("rename", "Shelf#title", "heading", "--strict")
    assert_equal 1, status
    call = kind(lines, "blocker").find { _1["reason"] == "send names a method at run time" }
    assert_equal 21, call.fetch("line")
    assert_includes call.fetch("fix"), "receiver"
    refute_includes call.fetch("fix"), "leave out"
  end

  def run_time_lines(method, new_name)
    status, lines, err = tydy("rename", method, new_name)
    assert_includes [0, 1], status, err
    kind(lines, "assumption").select { _1["reason"].end_with?("names a method at run time") }.map { _1["line"] }
  end

  def test_a_name_no_value_spells_and_a_receiver_of_another_class_need_no_assumption
    # Only the untyped receiver can still reach Shelf#title.
    assert_equal [20], run_time_lines("Shelf#title", "heading")
  end

  def test_known_dispatch_names_block_even_without_strict
    assert_equal [20], run_time_lines("Shelf#price", "cost")
    original = file("lib/desk.rb")
    status, rows, = tydy("rename", "Shelf#price", "cost", "--write")
    assert_equal 1, status
    calls = kind(rows, "blocker").select { _1["reason"].end_with?("names a method at run time") }
    assert_equal [28, 32, 36, 45, 49], calls.map { _1["line"] }.sort
    assert_equal original, file("lib/desk.rb")
  end

  def test_the_new_name_counts_too
    assert_equal [20, 40], run_time_lines("Shelf#title", "raw_title")
  end

  def test_a_receiver_of_a_class_that_answers_the_method_keeps_it
    assert_includes run_time_lines("Robot#ping", "pong"), 12
  end
end
