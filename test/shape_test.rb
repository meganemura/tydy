# frozen_string_literal: true

require "test_helper"

# Changes of one method's shape that keep every call: delete, private,
# drop, and keyword.
class ShapeTest < Minitest::Test
  include FixtureProject

  def test_deletes_a_method_that_nothing_calls_with_its_comment_and_signature
    status, lines, = tydy("delete", "Tally#spare", "--write")

    assert_equal 0, status, lines.inspect
    assert_equal "written", kind(lines, "result").first["verdict"]
    refute_includes file("lib/shop.rb"), "spare"
    refute_includes file("lib/shop.rb"), "Nothing calls this."
    assert_includes file("lib/shop.rb"), "    amount > 10\n  end\nend\n"
    refute_includes file("sig/shop.rbs"), "spare"
  end

  def test_deletes_a_private_endless_def
    status, lines, = tydy("delete", "Basket#hollow?", "--write")

    assert_equal 0, status, lines.inspect
    refute_includes file("lib/shop.rb"), "hollow?"
    refute_includes file("sig/shop.rbs"), "hollow?"
  end

  def test_refuses_to_delete_a_method_that_a_call_reaches
    status, lines, = tydy("delete", "Tally#weigh")

    assert_equal 1, status
    assert_equal ["a call reaches ::Tally#weigh"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_makes_a_method_private_when_every_call_is_on_self
    status, lines, = tydy("private", "Tally#lines_of", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "  private def lines_of(cart, verbose)"
    assert_includes file("sig/shop.rbs"), "  private def lines_of: (Cart cart, bool verbose) -> Integer"
  end

  def test_refuses_to_make_private_a_method_called_on_another_object
    status, lines, = tydy("private", "Cart#lines")

    assert_equal 1, status
    assert_includes kind(lines, "blocker").map { _1["reason"] }, "the call has the receiver cart, which a private method refuses"
  end

  def test_drops_a_parameter_the_body_never_reads
    status, lines, = tydy("drop", "Tally#lines_of", "verbose", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "def lines_of(cart)"
    assert_includes file("lib/shop.rb"), "\#{lines_of(@cart)} lines"
    assert_includes file("sig/shop.rbs"), "  def lines_of: (::Cart cart) -> ::Integer"
  end

  def test_refuses_to_drop_a_parameter_the_body_reads
    status, lines, = tydy("drop", "Tally#weigh", "unit")

    assert_equal 1, status
    assert_equal ["the body reads unit, or passes it on with super or binding"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_turns_the_last_positional_parameter_into_a_keyword
    status, lines, = tydy("keyword", "Tally#weigh", "unit", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "def weigh(amount, unit:)"
    assert_includes file("lib/shop.rb"), "weigh(@cart.sum, unit: \"kg\")"
    assert_includes file("sig/shop.rbs"), "  def weigh: (::Integer amount, unit: ::String) -> ::String"
  end

  def test_refuses_a_keyword_for_a_parameter_before_another
    status, lines, = tydy("keyword", "Tally#weigh", "amount")

    assert_equal 1, status
    assert_equal ["amount is not the last positional parameter"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_renames_a_positional_parameter_in_the_def_the_body_and_the_signature
    status, lines, = tydy("param", "Tally#weigh", "amount", "quantity", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "def weigh(quantity, unit)\n    \"\#{quantity} \#{unit}\""
    assert_includes file("sig/shop.rbs"), "  def weigh: (::Integer quantity, ::String unit) -> ::String"
  end

  def test_renames_a_keyword_parameter_at_every_call_too
    status, lines, = tydy("param", "Tally#label_for", "by", "carrier", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "def label_for(count, carrier:)\n    \"\#{count} by \#{carrier}\""
    assert_includes file("lib/shop.rb"), "label_for(2, carrier: \"box\")"
    assert_includes file("sig/shop.rbs"), "  def label_for: (::Integer count, carrier: ::String) -> ::String"
  end

  def test_refuses_a_parameter_name_the_body_already_uses
    status, lines, = tydy("param", "Tally#weigh", "amount", "unit")

    assert_equal 1, status
    assert_equal ["unit is already a local, a parameter, or a call in ::Tally#weigh"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_puts_the_parameters_in_a_new_order_at_the_def_every_call_and_the_signature
    status, lines, = tydy("reorder", "Tally#weigh", "unit,amount", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "def weigh(unit, amount)"
    assert_includes file("lib/shop.rb"), "weigh(\"kg\", @cart.sum)"
    assert_includes file("sig/shop.rbs"), "  def weigh: (::String unit, ::Integer amount) -> ::String"
  end

  def test_refuses_an_order_that_leaves_a_parameter_out
    status, lines, = tydy("reorder", "Tally#weigh", "unit")

    assert_equal 1, status
    assert_equal ["unit is not an order of amount,unit"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_adds_a_keyword_with_a_default_and_leaves_every_call
    status, lines, = tydy("add", "Tally#weigh", "rounded", "false", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "def weigh(amount, unit, rounded: false)"
    assert_includes file("lib/shop.rb"), "weigh(@cart.sum, \"kg\")"
    assert_includes file("sig/shop.rbs"), "  def weigh: (::Integer amount, ::String unit, ?rounded: bool) -> ::String"
    assert_equal "tydy add Tally#weigh rounded false", kind(lines, "result").first["command"]
  end

  def test_refuses_a_default_it_cannot_type_without_a_type
    status, lines, = tydy("add", "Tally#weigh", "scale", "Shelf.new")

    assert_equal 1, status
    assert_equal ["the default Shelf.new is not a literal tydy can type"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_takes_the_type_of_the_default_from_type
    status, lines, = tydy("add", "Tally#weigh", "note", "\"\"", "--type", "String?", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "def weigh(amount, unit, note: \"\")"
    assert_includes file("sig/shop.rbs"), "?note: String?) -> ::String"
    assert_equal 'tydy add Tally#weigh note \"\" --type String?', kind(lines, "result").first["command"]
  end

  def test_renames_a_constant_at_its_assignment_every_reference_and_its_signature
    status, lines, = tydy("constant", "Rate::STANDARD", "FULL", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "  FULL = 10\n"
    assert_includes file("lib/shop.rb"), "food ? REDUCED : FULL"
    assert_includes file("lib/shop.rb"), "    Rate::FULL\n"
    assert_includes file("sig/shop.rbs"), "  FULL: Integer\n"
  end

  def test_refuses_a_constant_named_by_a_literal
    status, lines, = tydy("constant", "Rate::REDUCED", "LOW")

    assert_equal 1, status
    assert_equal ["const_get(:REDUCED) names REDUCED by a literal"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_refuses_a_class
    status, lines, = tydy("constant", "Rate", "Levy")

    assert_equal 1, status
    assert_equal ["::Rate is a class or a module, which an autoloader finds by its file's name"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_inlines_a_local_read_once_in_the_next_statement
    status, lines, = tydy("inline-local", "lib/shop.rb:70", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "  def receipt(tax)\n    taxed = @cart.sum * (100 + tax) / 100\n"
  end

  def test_puts_parentheses_around_a_value_that_binds_loosely
    status, lines, = tydy("inline-local", "lib/shop.rb:71", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "rounded = (subtotal * (100 + tax) / 100).round(-1)"
  end

  def test_names_a_literal_as_a_constant_of_its_class
    status, lines, = tydy("extract-constant", "lib/shop.rb:307", "1", "EXTRA", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "class Scale\n  EXTRA = 1\n\n  def load_of(weights)\n    total = weights.sum + EXTRA\n"
    assert_includes file("sig/shop.rbs"), "class Scale\n  EXTRA: ::Integer\n"
  end

  def test_refuses_to_name_a_string_of_a_file_that_does_not_freeze_its_literals
    status, lines, = tydy("extract-constant", "lib/shop.rb:308", "\"%d kg\"", "UNIT")

    assert_equal 1, status
    assert_equal ["lib/shop.rb does not freeze its string literals, so each read of the literal is another string"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_refuses_a_constant_name_that_is_taken
    status, lines, = tydy("extract-constant", "lib/shop.rb:307", "1", "STANDARD")

    assert_equal 1, status
    assert_equal ["STANDARD is a constant already"], kind(lines, "blocker").map { _1["reason"] }
    assert_empty kind(lines, "edit")
  end

  def test_puts_no_parentheses_around_a_whole_argument
    status, lines, = tydy("inline-local", "lib/shop.rb:307", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "    format(\"%d kg\", weights.sum + 1)\n"
  end

  def test_refuses_to_inline_a_value_that_runs_code_where_it_is_read_more_than_once
    status, lines, = tydy("inline-local", "lib/shop.rb:94")

    assert_equal 1, status
    assert_equal ["base is read 3 times, and its value runs code"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_extracts_an_expression_that_runs_first_into_a_local
    status, lines, = tydy("extract-local", "lib/shop.rb:71", "100 + tax", "rate", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "    subtotal = @cart.sum\n    rate = 100 + tax\n    taxed = subtotal * (rate) / 100\n"
  end

  def test_extracts_the_condition_of_an_if_which_runs_first
    status, lines, = tydy("extract-local", "lib/shop.rb:95", "base > 100", "large", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "    large = base > 100\n    return base if large\n"
  end

  def test_refuses_to_extract_a_whole_statement
    status, lines, = tydy("extract-local", "lib/shop.rb:172", "STANDARD", "full")

    assert_equal 1, status
    assert_equal ["the expression is the whole statement"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_pulls_a_method_up_to_the_superclass_with_its_comment_and_signature
    status, lines, = tydy("pull-up", "Envelope#postage", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "    \"parcel\"\n  end\n\n  # Says what the envelope weighs.\n  def postage\n    \"\#{weight} g\"\n  end\nend\n"
    assert_includes file("lib/shop.rb"), "  def weight\n    10\n  end\n\n  def stamp\n"
    assert_includes file("sig/shop.rbs"), "  def postage: () -> ::String\nend\n\nclass Envelope < Parcel"
    assert_includes kind(lines, "assumption").map { _1["reason"] }, "every subclass of ::Parcel answers postage after the move, which a framework that looks methods up by name sees"
  end

  def test_refuses_to_pull_up_a_body_whose_constant_the_superclass_cannot_see
    status, lines, = tydy("pull-up", "Envelope#stamp")

    assert_equal 1, status
    assert_equal ["STAMP may name another constant from ::Parcel"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_refuses_to_pull_up_a_body_that_calls_what_only_the_subclass_has
    status, lines, = tydy("pull-up", "Packet#flap")

    assert_equal 1, status
    assert_equal ["the body calls fold, which ::Parcel does not have"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_pushes_a_method_down_to_the_subclass_every_receiver_is_typed_as
    status, lines, = tydy("push-down", "Parcel#seal", "Envelope", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "  def stamp\n    STAMP\n  end\n\n  def seal\n    \"sealed at \#{weight} g\"\n  end\nend\n"
    assert_includes file("sig/shop.rbs"), "  def seal: () -> ::String\nend\n\nclass PostOffice"
  end

  def test_refuses_to_push_down_a_method_called_on_the_superclass
    status, lines, = tydy("push-down", "Parcel#postmark", "Envelope")

    assert_equal 1, status
    assert_equal ["a call on ::Parcel would lose the method"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_reads_an_instance_variable_through_a_private_reader
    status, lines, = tydy("encapsulate", "Till", "@cart", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "    \"\#{rounded} yen\"\n  end\n\n  private\n\n  def cart\n    @cart\n  end\nend\n"
    assert_includes file("lib/shop.rb"), "    subtotal = cart.sum\n"
    assert_includes file("sig/shop.rbs"), "  def receipt: (Integer tax) -> String\n  private def cart: () -> ::Cart\nend\n"
  end

  def test_refuses_to_encapsulate_where_a_local_has_the_reader_name
    status, lines, = tydy("encapsulate", "Shelf", "@cart")

    assert_equal 1, status
    assert_equal ["a local cart is in scope here"], kind(lines, "blocker").map { _1["reason"] }.uniq
  end

  def test_writes_the_return_type_steep_infers_where_the_signature_says_untyped
    status, lines, = tydy("annotate", "Tally#heavy?", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("sig/shop.rbs"), "  def heavy?: (::Integer amount) -> bool"
  end

  def test_refuses_to_annotate_a_body_that_steep_types_as_untyped
    status, lines, = tydy("annotate", "Report#loose")

    assert_equal 1, status
    assert_equal ["Steep infers untyped, which holds untyped"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_renames_a_class_in_ruby_and_in_the_rbs
    status, lines, = tydy("class", "Coupon", "Voucher", "--write")

    assert_equal 0, status, lines.inspect
    assert_equal "proven", kind(lines, "result").first["proof"]
    assert_includes file("lib/shop.rb"), "class Voucher\n"
    assert_includes file("lib/shop.rb"), "    Voucher.new(code)\n"
    assert_includes file("lib/shop.rb"), "coupon.is_a?(Voucher)"
    assert_includes file("lib/shop.rb"), "    Voucher.new(\"TEN\")\n"
    assert_includes file("sig/shop.rbs"), "  def redeem: (String code) -> Voucher\n"
    assert_includes file("sig/shop.rbs"), "  def accept?: (Voucher coupon) -> bool\n"
    refute_includes file("sig/shop.rbs"), "Coupon"
  end

  def test_refuses_a_class_in_a_file_of_its_name
    status, lines, = tydy("class", "Ledger", "Journal")

    assert_equal 1, status
    assert_equal ["pass --move-file to move it"], kind(lines, "blocker").map { _1["fix"] }
  end

  def test_moves_the_file_of_a_class_and_the_require_that_names_it
    status, lines, = tydy("class", "Ledger", "Journal", "--move-file", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/journal.rb"), "class Journal\n"
    refute File.exist?(File.join(@copy, "lib/ledger.rb"))
    assert_includes file("lib/shop.rb"), "require_relative \"journal\""
    assert_includes file("lib/journal.rb"), "require_relative \"journal/entry\""
    assert_includes file("lib/journal/entry.rb"), "class Journal\n"
    assert_includes file("sig/journal.rbs"), "def enter: (Integer amount) -> Journal::Entry"
    assert_includes file("sig/journal/entry.rbs"), "class ::Journal::Entry < ::Data"
    refute File.exist?(File.join(@copy, "sig/ledger"))
  end

  def test_says_in_one_line_when_the_signatures_stop_loading
    before = Tydy::Calls.new({ "files" => [{ "path" => "lib/a.rb", "kind" => "ruby", "status" => "typed" }] })
    after = Tydy::Calls.new({ "files" => [{ "path" => "lib/a.rb", "kind" => "ruby", "status" => "error" }] })

    assert_equal "the signatures do not load after the write: no Ruby file the checker typed before has a typing (1 files)", after.unloaded(before)
    assert_nil before.unloaded(before)
  end

  def test_refuses_a_class_that_only_the_rbs_declares
    status, lines, = tydy("class", "Courier", "Carrier")

    assert_equal 1, status
    assert_equal ["::Courier is not opened in the project's Ruby, so its RBS describes a library"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_turns_parameters_that_travel_together_into_a_data_object
    status, lines, = tydy("group", "Tally#weigh", "amount,unit", "Weight", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "  Weight = Data.define(:amount, :unit)\n\n  def weigh(weight)\n    \"\#{weight.amount} \#{weight.unit}\"\n"
    assert_includes file("lib/shop.rb"), "weigh(Tally::Weight.new(amount: @cart.sum, unit: \"kg\"))"
    assert_includes file("sig/shop.rbs"), "  def weigh: (::Tally::Weight weight) -> ::String\n"
    assert_includes file("sig/shop.rbs"), "    def self.new: (::Integer amount, ::String unit) -> instance\n"
    assert_includes file("sig/shop.rbs"), "    def self.members: () -> [ :amount, :unit ]\n"
    assert_includes file("sig/shop.rbs"), "    def members: () -> [ :amount, :unit ]\n"
  end

  def test_refuses_parameters_out_of_their_order
    status, lines, = tydy("group", "Tally#weigh", "unit,amount", "Weight")

    assert_equal 1, status
    assert_equal ["unit,amount are not next to each other in this order"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_renames_a_symbol_that_a_call_in_the_class_body_sends
    status, lines, = tydy("rename", "Counter#tidy", "neaten", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "  before_close :neaten\n"
    assert_equal 1, kind(lines, "assumption").count { _1["path"] == "lib/shop.rb" }
  end

  def test_renames_a_callback_named_in_a_block_of_the_class_body
    status, lines, = tydy("rename", "Bell#chime", "ring", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "    on_tick :ring\n"
    assert_includes file("lib/shop.rb"), "  def ring\n"
  end

  def test_refuses_a_name_a_gem_looks_up_as_a_hook
    Tydy::Libraries.dirs = [File.join(FIXTURES, "printer")]
    status, lines, = tydy("rename", "Label#shout", "yell")

    assert_equal 1, status
    assert_equal ["the gem printer looks up shout by name, and may call it on the project's objects as a hook"], kind(lines, "blocker").map { _1["reason"] }
  ensure
    Tydy::Libraries.dirs = nil
  end

  def test_refuses_to_delete_a_method_a_callback_names
    status, lines, = tydy("delete", "Counter#tidy")

    assert_equal 1, status
    assert_equal ["the name is also a callback, which this change does not carry"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_refuses_to_delete_an_action_a_route_string_names
    status, lines, = tydy("delete", "Bazaar::Stall#open_stall")

    assert_equal 1, status
    assert_equal ["the string \"bazaar/stall#open_stall\" names open_stall as an action, which a router calls by name"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_deletes_a_method_with_the_diagnostics_in_its_body
    status, lines, = tydy("delete", "Counter#leftover_count", "--write")

    assert_equal 0, status, lines.inspect
    refute_includes file("lib/shop.rb"), "tally_missing"
  end

  def test_refuses_a_def_that_module_function_makes_twice
    status, lines, = tydy("rename", "Gauge#level", "height")

    assert_equal 1, status
    assert_includes kind(lines, "blocker").map { _1["reason"] }, "module_function makes level an instance method and a module method from one def, and the RBS declares them apart"
  end

  def test_refuses_a_call_in_a_script_without_an_extension
    status, lines, = tydy("delete", "Till#book")

    assert_equal 1, status
    assert_equal ["a call of book in a file the type checker did not read"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_block_explains_which_name_to_pass_without_changing_the_target
    status, lines, = tydy("block", "lib/shop.rb:295", "item", "--write")

    assert_equal 1, status
    assert_equal "for &:size, pass size as the method name", kind(lines, "blocker").first["fix"]
    assert_equal original("lib/shop.rb"), file("lib/shop.rb")
  end

  def test_an_untyped_call_after_expansion_points_to_the_yielded_value
    root = copy("shop")
    sig = File.join(root, "sig/shop.rbs")
    File.write(sig, File.read(sig).sub("def sizes: (Array[String] names) -> Array[Integer]",
      "def sizes: (Array[untyped] names) -> Array[untyped]"))
    status, lines, = tydy("block", "lib/shop.rb:295", "size", "--write")

    assert_equal 3, status, lines.inspect
    assert_includes kind(lines, "difference").map { _1["key"] }, "untyped call"
    assert_equal "check the type yielded to the block before calling size on it", kind(lines, "result").first["fix"]
    assert_equal original("lib/shop.rb"), file("lib/shop.rb")
  end

  def test_writes_a_symbol_proc_out_as_a_block
    status, lines, = tydy("block", "lib/shop.rb:295", "size", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "    names.map { _1.size }\n"
  end

  def test_refuses_a_symbol_proc_at_a_call_the_checker_refuses
    status, lines, = tydy("block", "lib/shop.rb:299", "center")

    assert_equal 1, status
    assert_equal ["the type checker reports an error at the call of each_with_index"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_inlines_a_constant_that_holds_a_literal
    status, lines, = tydy("inline-constant", "Rate::STANDARD", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "class Rate\n  REDUCED = 8\n"
    assert_includes file("lib/shop.rb"), "food ? REDUCED : 10"
    assert_includes file("lib/shop.rb"), "  def tax\n    10\n  end\n"
    refute_includes file("sig/shop.rbs"), "STANDARD"
  end

  def test_refuses_to_inline_a_constant_named_by_a_literal
    status, lines, = tydy("inline-constant", "Rate::REDUCED")

    assert_equal 1, status
    assert_equal ["const_get(:REDUCED) names REDUCED by a literal"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_class_methods_can_retain_the_last_declaration_name
    copy
    ruby = file("lib/kiosk.rb").sub("const_set(:ClassMethods, Module.new(&block))", <<~CODE.strip)
      mod = const_set(:ClassMethods, Module.new)
      const_set(:RESULT, mod.module_eval(&block))
      mod
    CODE
    File.write(File.join(@copy, "lib/kiosk.rb"), ruby)
    status, rows, = tydy("rename", "Opening::ClassMethods#open_to", "admit", "--write")
    assert_equal 1, status, rows.inspect
    assert kind(rows, "blocker").any? { _1["reason"].include?("returns its name") }, rows.inspect
    assert_equal ruby, file("lib/kiosk.rb")
  end

  def test_renames_a_def_in_the_block_of_class_methods_as_a_method_of_class_methods
    copy
    ruby = file("lib/kiosk.rb").sub(/    def open_to.*$/) { |line| "#{line}\n    nil" }
    File.write(File.join(@copy, "lib/kiosk.rb"), ruby)
    status, lines, = tydy("rename", "Opening::ClassMethods#open_to", "admit", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/kiosk.rb"), "    def admit(name) = \"open to \#{name}\"\n"
    assert_includes file("lib/kiosk.rb"), "  def self.sign = admit(\"guests\")\n"
  end

  def test_refuses_to_delete_a_def_in_a_block_as_a_method_of_the_module
    status, lines, = tydy("delete", "Opening#open_to")

    assert_equal 1, status
    assert_equal ["::Opening#open_to has no def in the project"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_refuses_an_instance_method_a_class_level_method_missing_may_reach
    copy
    # Keep this open-ended method probe local to the forwarding example.
    ruby = file("lib/kiosk.rb").sub("class Notice\n", <<~RUBY)
      class Notice
        def self.respond_to_missing?(name, include_private = false)
          public_method_defined?(name) || super
        end
    RUBY
    sig = file("sig/kiosk.rbs").sub("class Notice\n", <<~RBS)
      class Notice
        def self.respond_to_missing?: (Symbol name, ?bool include_private) -> bool
    RBS
    File.write(File.join(@copy, "lib/kiosk.rb"), ruby)
    File.write(File.join(@copy, "sig/kiosk.rbs"), sig)
    status, lines, = tydy("delete", "ReceiptNotice#receipt")

    assert_equal 1, status
    assert_includes kind(lines, "blocker").map { _1["reason"] }, "::Notice.method_missing may pass a class-level call of receipt to the instance method"
  end

  def test_refuses_a_def_in_a_block_that_may_define_it_elsewhere
    status, lines, = tydy("delete", "Opening#hours")

    assert_equal 1, status
    assert_includes kind(lines, "blocker").map { _1["reason"] }, "def hours is inside a block, which may define it on another class or module"
  end

  def test_refuses_an_instance_method_whose_class_level_twin_has_no_def
    status, lines, = tydy("delete", "Poster#headline")

    assert_equal 1, status
    assert_equal ["the RBS declares ::Poster.headline and no def in the project makes it, so a library may pass it to the instance method"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_makes_a_method_that_reads_nothing_of_its_object_a_class_method
    status, lines, = tydy("static", "Tally#weigh", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "\#{Tally.weigh(@cart.sum, \"kg\")}"
    assert_includes file("lib/shop.rb"), "  def self.weigh(amount, unit)\n"
    assert_includes file("sig/shop.rbs"), "  def self.weigh: (Integer amount, String unit) -> String\n"
  end

  def test_refuses_to_make_static_a_method_that_reads_its_object
    status, lines, = tydy("static", "Shelf#caption")

    assert_equal 1, status
    assert_equal ["the body reads its object (@cart)"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_deletes_a_class_nothing_names_with_its_file_and_require
    status, lines, = tydy("delete-class", "Sticker", "--write")

    assert_equal 0, status, lines.inspect
    refute File.exist?(File.join(@copy, "lib/sticker.rb"))
    refute File.exist?(File.join(@copy, "sig/sticker.rbs"))
    refute_includes file("lib/kiosk.rb"), "sticker"
  end

  def test_missing_constant_declarations_block_rename_and_inline_before_writing
    [%w[constant Rate::MISSING FULL], %w[inline-constant Rate::MISSING]].each do |args|
      status, lines, = tydy(*args, "--write")

      assert_equal 1, status, lines.inspect
      assert_equal ["::Rate::MISSING has no constant declaration in the RBS"], kind(lines, "blocker").map { _1["reason"] }
      assert_empty kind(lines, "edit")
      %w[lib/shop.rb sig/shop.rbs].each { assert_equal original(_1), file(_1) }
    end
  end

  def test_deletes_both_reopenings_in_a_shared_file
    tydy()
    File.open(File.join(@copy, "lib/shop.rb"), "a") { _1.puts "\nclass Bell\nend" }

    status, lines, = tydy("delete-class", "Bell", "--write")

    assert_equal 0, status, lines.inspect
    refute_includes file("lib/shop.rb"), "class Bell"
    assert_includes file("lib/shop.rb"), "class Coupon"
  end

  def test_class_rename_reaches_a_nested_annotation_and_a_top_level_one
    tydy()
    File.write(File.join(@copy, "lib/labels.rb"), <<~RUBY)
      # rbs_inline: enabled
      #: Coupon
      module Labels
        class Tag
          #: () -> Coupon
          def issue = Coupon.new("TEN")
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/labels.rbs"), "module Labels\n  class Tag\n    def issue: () -> Coupon\n  end\nend\n")

    status, lines, = tydy("class", "Coupon", "Voucher", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/labels.rb"), "#: Voucher"
    assert_includes file("lib/labels.rb"), "#: () -> Voucher"
  end

  def test_deletes_a_class_that_shares_its_file
    status, lines, = tydy("delete-class", "Bell", "--write")

    assert_equal 0, status, lines.inspect
    refute_includes file("lib/shop.rb"), "class Bell"
    refute_includes file("sig/shop.rbs"), "class Bell"
  end

  def test_refuses_to_delete_a_class_the_code_names
    status, lines, = tydy("delete-class", "Ledger::Entry")

    assert_equal 1, status
    assert_equal ["the RBS names ::Ledger::Entry", "the code names ::Ledger::Entry"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_moves_a_constant_into_another_class
    status, lines, = tydy("move-constant", "Envelope::STAMP", "Parcel", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "class Parcel\n  STAMP = \"first class\"\n\n  def initialize(grams)\n"
    assert_includes file("lib/shop.rb"), "class Envelope < Parcel\n  def weight\n"
    assert_includes file("lib/shop.rb"), "    Parcel::STAMP\n"
    assert_includes file("sig/shop.rbs"), "class Parcel\n  STAMP: ::String\n"
  end

  def test_refuses_to_move_a_constant_a_literal_names
    status, lines, = tydy("move-constant", "Rate::REDUCED", "Tally")

    assert_equal 1, status
    assert_equal ["const_get(:REDUCED) names REDUCED by a literal"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_extracts_methods_into_a_module_the_class_includes
    status, lines, = tydy("extract-module", "Bazaar::Stall", "Charges", "gross,levy", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/stall.rb"), "require_relative \"charges\"\n\nmodule Bazaar\n"
    assert_includes file("lib/stall.rb"), "  class Stall\n    include Charges\n\n    LIMIT = 3\n"
    refute_includes file("lib/stall.rb"), "def gross"
    assert_equal "# frozen_string_literal: true\n\nmodule Bazaar\n  module Charges\n    # The price with levy.\n    def gross = price + levy\n\n" \
                 "    def levy = price * RATE / 100\n  end\nend\n", file("lib/charges.rb")
    assert_equal "module Bazaar\n  interface _ChargesSelf\n    def price: () -> ::Integer\n  end\n\n  module Charges : _ChargesSelf\n" \
                 "    # The price with levy.\n    def gross: () -> ::Integer\n\n    def levy: () -> ::Integer\n  end\nend\n", file("sig/charges.rbs")
    assert_includes file("sig/stall.rbs"), "  class Stall\n    include ::Bazaar::Charges\n\n    LIMIT: Integer\n"
  end

  def test_refuses_to_extract_a_method_that_reads_the_class_nesting_or_its_ivars
    status, lines, = tydy("extract-module", "Bazaar::Stall", "Charges", "capped,shown")

    assert_equal 1, status
    assert_equal ["LIMIT names Bazaar::Stall::LIMIT from Bazaar::Stall, and another from the module",
                  "shown reads @price, which the module's signature does not declare"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_groups_parameters_when_call_contains_utf8_japanese_literal
    tydy()
    path = File.join(@copy, "lib/shop.rb")
    File.write(path, File.read(path).sub('weigh(@cart.sum, "kg")', 'weigh(@cart.sum, "グラム")'))

    status, lines, err = tydy("group", "Tally#weigh", "amount,unit", "Weight")
    assert_equal 0, status, "#{err}\n#{lines.inspect}"
    assert_equal "possible", lines.last.dig("result", "verdict")

    status, lines, err = tydy("group", "Tally#weigh", "amount,unit", "Weight", "--write")
    assert_equal 0, status, "#{err}\n#{lines.inspect}"
    assert_equal %w[written checked], lines.last.fetch("result").values_at("verdict", "proof")
    assert_includes file("lib/shop.rb"), 'weigh(Tally::Weight.new(amount: @cart.sum, unit: "グラム"))'
  end

  def test_refuses_to_group_parameters_when_method_has_no_rbs_signature
    tydy()
    shop_rb = File.join(@copy, "lib/shop.rb")
    shop_rbs = File.join(@copy, "sig/shop.rbs")
    File.write(shop_rb, "# rbs_inline: enabled\n" + File.read(shop_rb).sub('weigh(@cart.sum, "kg")', "@cart.sum"))
    File.write(shop_rbs, File.read(shop_rbs).lines.reject { _1.start_with?("  def weigh:") }.join)

    status, lines, _err = tydy("group", "Tally#weigh", "amount,unit", "Weight")
    assert_equal 1, status
    assert_equal "refused", lines.last.dig("result", "verdict")
    assert_empty kind(lines, "edit")
    blocker = kind(lines, "blocker").first
    assert_includes blocker.fetch("reason"), "has no RBS signature"
    assert_includes blocker.fetch("fix"), "declare"
  end
end
