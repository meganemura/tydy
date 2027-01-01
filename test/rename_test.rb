# frozen_string_literal: true

require "test_helper"

class RenameTest < Minitest::Test
  include FixtureProject

  def test_indirect_enumerator_dispatch_can_capture_the_destination
    copy
    source = <<~RUBY
      Bin.new.send(:to_enum, :mass).each {}
      Bin.new.public_send("enum_for", "mass").each {}
      Bin.new.__send__(:send, :enum_for, :mass)
      Bin.new.method((:to_enum)).call(:mass)
      Bin.new.public_method("enum_for").call(:mass)
      Bin.new.send((:enum_for), :mass)
      Bin.new.send(:to_enum, :payload)
      Bin.new.send(*[:to_enum, :mass])
      Bin.new.send(*[:public_send, *[:enum_for, :mass]])
      Bin.new.method(*[:to_enum]).call(:mass)
      Bin.new.send(*[:to_enum, :payload])
      Bin.new.send(*([:to_enum, :mass]))
      Bin.new.send(*(([:send, *([:enum_for, :mass])])))
      Bin.new.method(*(([:to_enum]))).call(:mass)
      Bin.new.send(*[:to_enum, :tare])
      Bin.new.send(:to_enum, :tare)
    RUBY
    source = "class Bin; def payload = 1; end\n" + source
    File.write(File.join(@copy, "lib/bin.rb"), source)
    File.write(File.join(@copy, "sig/bin.rbs"), "class Bin\n  def payload: () -> Integer\nend\n")
    status, rows, = tydy("rename", "Bin#payload", "mass", "--write")
    assert_equal 1, status, rows.inspect
    assert_equal (1..14).to_a, kind(rows, "blocker").map { _1["line"] - 1 }.uniq.sort
    assert_equal source, file("lib/bin.rb")
  end

  def test_enumerators_can_invoke_a_literal_method_when_consumed
    copy
    source = original("lib/crate.rb") + <<~RUBY
      Crate.new.to_enum(:weight).each {}
      Crate.new.enum_for("weight").each {}
    RUBY
    File.write(File.join(@copy, "lib/crate.rb"), source)
    status, rows, = tydy("rename", "Crate#weight", "mass", "--write")

    assert_equal 1, status, rows.inspect
    assert_equal %w[enum_for to_enum].map { "#{_1}(:weight) names the method by a literal" },
      kind(rows, "blocker").map { _1["reason"] }.sort
    assert_equal source, file("lib/crate.rb")
    assert_equal original("sig/crate.rbs"), file("sig/crate.rbs")
  end

  def test_enumerators_can_compute_or_capture_the_destination_name
    copy
    source = original("lib/crate.rb") + <<~RUBY
      Crate.new.to_enum(("wei" + "ght").to_sym)
      Crate.new.enum_for(:mass)
      Crate.new.to_enum
      Crate.new.enum_for(:tare)
    RUBY
    File.write(File.join(@copy, "lib/crate.rb"), source)
    %w[mass each].each do |name|
      status, rows, = tydy("rename", "Crate#weight", name, "--write")
      assert_equal 1, status, rows.inspect
      assert_equal [1, name == "mass" ? 2 : 3], kind(rows, "blocker").map { _1["line"] - original("lib/crate.rb").lines.size }.sort
      assert_equal source, file("lib/crate.rb")
    end
  end

  def test_an_untyped_receiver_points_to_the_failing_call_in_its_own_chain
    copy
    source = <<~RUBY
      class Parcel
        def label = "post"
        def refresh = self
        def read(item)
          missing; item.refresh.label
        end
      end
    RUBY
    File.write(File.join(@copy, "lib/parcel.rb"), source)
    File.write(File.join(@copy, "sig/parcel.rbs"), <<~RBS)
      class Parcel
        def label: () -> String
        def refresh: () -> self
        def read: (Parcel?) -> untyped
      end
    RBS
    status, rows, = tydy("rename", "Parcel#label", "caption", "--write")
    assert_equal 1, status, rows.inspect
    fix = kind(rows, "blocker").first.fetch("fix")
    assert_includes fix, "Ruby::NoMethod"
    assert_includes fix, "refresh"
    assert_includes fix, "line 5, column 19"
    refute_includes fix, "missing"
    assert_equal source, file("lib/parcel.rb")
  end

  def test_an_unresolved_call_points_to_its_own_argument_error
    copy
    File.write(File.join(@copy, "lib/checkout.rb"), <<~RUBY)
      class Checkout
        def charge(rate) = rate
        def run
          missing; charge(
            "free"
          )
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/checkout.rbs"), <<~RBS)
      class Checkout
        def charge: (Integer) -> Integer
        def run: () -> untyped
      end
    RBS
    status, rows, = tydy("rename", "Checkout#charge", "bill", "--write")
    assert_equal 1, status, rows.inspect
    fix = kind(rows, "blocker").first.fetch("fix")
    assert_includes fix, "Ruby::ArgumentTypeMismatch"
    assert_includes fix, "line 5"
    refute_includes fix, "missing"
    assert_includes file("lib/checkout.rb"), "def charge"
  end

  def test_a_subclass_created_in_a_block_can_capture_the_new_name
    copy
    File.write(File.join(@copy, "lib/special.rb"), "Special = Class.new(Item) { def price_total = 42 }\n")
    status, rows, = tydy("rename", "Item#total", "price_total", "--write")

    assert_equal 1, status, rows.inspect
    assert_equal "refused", rows.last.dig("result", "verdict")
    assert_includes kind(rows, "blocker").map { _1["reason"] }, "Class.new defines price_total inside its block"
    assert_equal original("lib/shop.rb"), file("lib/shop.rb")
    assert_equal original("sig/shop.rbs"), file("sig/shop.rbs")
  end

  [":available", '"available"'].each_with_index do |literal, i|
    define_method("test_refuses_a_scope_named_by_literal_#{i}") do
      copy
      File.write(File.join(@copy, "lib/catalog.rb"), <<~RUBY)
        class Catalog
          scope #{literal}, -> { all }
        end

        class Store
          def products = Catalog.available
        end
      RUBY
      File.write(File.join(@copy, "sig/catalog.rbs"), <<~RBS)
        class Catalog
          def self.available: () -> Array[Item]
        end

        class Store
          def products: () -> Array[Item]
        end
      RBS
      before = [file("lib/catalog.rb"), file("sig/catalog.rbs")]
      status, lines, = tydy("rename", "Catalog.available", "in_stock", "--write")

      assert_equal 1, status, lines.inspect
      assert kind(lines, "blocker").any? { _1["reason"].include?("scope") }, lines.inspect
      assert_equal before, [file("lib/catalog.rb"), file("sig/catalog.rbs")]
    end
  end

  def test_refuses_a_missing_method_delegated_under_its_own_signature
    copy
    File.write(File.join(@copy, "lib/wrapper.rb"), <<~RUBY)
      class Wrapper
        # @dynamic total
        attr_reader :item
        delegate_missing_to :item
      end

      class Receipt
        def cost(wrapper) = wrapper.total
      end
    RUBY
    File.write(File.join(@copy, "sig/wrapper.rbs"), <<~RBS)
      class Wrapper
        attr_reader item: Item
        def total: () -> Integer
      end

      class Receipt
        def cost: (Wrapper) -> Integer
      end
    RBS
    status, lines, = tydy("rename", "Item#total", "price_total", "--strict", "--write")

    assert_equal 1, status, lines.inspect
    assert kind(lines, "blocker").any? { _1["reason"].include?("delegate_missing_to") }, lines.inspect
    assert_equal original("lib/shop.rb"), file("lib/shop.rb")
    assert_equal original("sig/shop.rbs"), file("sig/shop.rbs")
  end

  def test_renames_the_method_and_every_override_and_leaves_the_same_name_elsewhere
    status, lines, = tydy("rename", "Item#total", "price_total", "--write")
    result = kind(lines, "result").first

    assert_equal 0, status
    assert_equal "written", result["verdict"]
    assert_equal "proven", result["proof"]
    assert_equal ["::Item#total", "::Gift#total"], result["family"]
    assert_equal 1, result["elsewhere"]
    assert_equal original("lib/shop.rb")
      .sub("def total\n    @price", "def price_total\n    @price")
      .sub("def total\n    0", "def price_total\n    0")
      .sub("item.total", "item.price_total"), file("lib/shop.rb")
    assert_includes file("sig/shop.rbs"), "class Gift < Item\n  def price_total: () -> Integer"
    assert_includes file("lib/shop.rb"), "def box_total\n    Box.new.total"
  end

  def test_plans_without_writing
    status, lines, = tydy("rename", "Box#total", "box_price")

    assert_equal 0, status
    assert_equal "renamable", kind(lines, "result").first["verdict"]
    assert_equal [["lib/shop.rb", 20, "def"], ["lib/shop.rb", 45, "call"], ["sig/shop.rbs", 12, "signature"]],
      kind(lines, "edit").map { [_1["path"], _1["line"], _1["kind"]] }
    assert_equal original("lib/shop.rb"), file("lib/shop.rb")
  end

  def test_a_misspelled_method_cannot_produce_a_successful_empty_rename
    [[], ["--write"]].each do |flags|
      status, lines, = tydy("rename", "Item#totall", "price_total", *flags)
      assert_equal 1, status, lines.inspect
      assert_includes kind(lines, "blocker").first.fetch("reason"), "could not find ::Item#totall"
      result = lines.last.fetch("result")
      assert_equal 0, result["edits"]
      assert_equal "refused", result["verdict"]
      refute result.key?("proof")
      assert_equal original("lib/shop.rb"), file("lib/shop.rb")
      assert_equal original("sig/shop.rbs"), file("sig/shop.rbs")
    end
  end

  def test_an_inherited_method_can_have_no_local_references
    status, lines, = tydy("refs", "Item#class")
    assert_equal 0, status, lines.inspect
    assert_equal 0, lines.last.dig("result", "references")
    assert lines.last.dig("result", "complete")

    status, lines, = tydy("rename", "Item#class", "item_class", "--write")
    assert_equal 1, status, lines.inspect
    assert_includes kind(lines, "blocker").first.fetch("reason"), "no editable occurrence"
  end

  def test_a_method_with_no_callers_can_still_be_renamed
    status, lines, = tydy("rename", "Sticker#text", "caption", "--write")
    assert_equal 0, status, lines.inspect
    assert_equal "written", lines.last.dig("result", "verdict")
    assert_includes file("lib/sticker.rb"), "def caption"
    assert_includes file("sig/sticker.rbs"), "def caption:"
  end

  def test_the_inner_call_of_a_chain_with_the_same_name_and_start
    tydy()
    File.write(File.join(@copy, "lib/sticker.rb"), <<~RUBY, mode: "a")
      class Board
        def text = Sticker.new
        def display = text.text
      end
    RUBY
    File.write(File.join(@copy, "sig/sticker.rbs"), <<~RBS, mode: "a")
      class Board
        def text: () -> Sticker
        def display: () -> String
      end
    RBS

    status, lines, = tydy("rename", "Board#text", "sticker", "--write")
    assert_equal 0, status, lines.inspect
    assert_equal "proven", lines.last.dig("result", "proof")
    assert_includes file("lib/sticker.rb"), "def display = sticker.text"
    assert_includes file("sig/sticker.rbs"), "def sticker: () -> Sticker"
  end

  def test_refuses_a_call_on_an_untyped_receiver_and_says_where_the_type_was_lost
    status, lines, = tydy("rename", "Line#label", "name", "--members", "--write")

    assert_equal 1, status
    assert_equal [{ "path" => "lib/shop.rb", "line" => 56, "reason" => "the receiver is untyped, so the call may reach ::Line#label",
                    "fix" => "the parameter thing of ::Report#loose is untyped in its signature: give it a type" }],
      kind(lines, "blocker")
    assert_equal original("lib/shop.rb"), file("lib/shop.rb")
  end

  def test_numbered_block_parameter_has_no_assignment_to_annotate
    copy
    source = original("lib/shop.rb").sub("thing.label", "thing.each { _1.label }")
    File.write(File.join(@copy, "lib/shop.rb"), source)

    status, lines, = tydy("rename", "Line#label", "name", "--members", "--write")

    assert_equal 1, status
    assert_equal ["the block parameter _1 gets no type from the method that yields it: annotate the block or give that method a signature"],
      kind(lines, "blocker").map { _1["fix"] }
    assert_equal source, file("lib/shop.rb")
  end

  def test_refuses_a_name_the_class_already_answers_to
    status, lines, = tydy("rename", "Cart#sum", "lines")

    assert_equal 1, status
    assert_equal ["::Cart#lines already exists"], kind(lines, "blocker").map { _1["reason"] }
  end

  # The checker types the receiver of send, public_send, __send__, and
  # method, and the RBS says which method the name reaches on that type.
  # An alias in a class of the family names the method of that class.
  def test_renames_a_literal_name_that_a_typed_receiver_or_an_alias_of_the_class_reaches
    status, lines, = tydy("rename", "Crate#weight", "mass", "--write")

    assert_equal 0, status, lines.inspect
    assert_equal({ "def" => 1, "alias" => 1, "named call" => 4, "signature" => 2 }, kind(lines, "edit").map { _1["kind"] }.tally)
    assert_includes file("lib/crate.rb"), "[crate.send(:mass), crate.public_send(:mass), crate.__send__(:mass), crate.method(:mass).call]"
    assert_includes file("lib/crate.rb"), "alias heft mass"
    assert_includes file("sig/crate.rbs"), "alias heft mass"
  end

  def test_refuses_a_literal_name_on_an_untyped_receiver_and_on_one_that_may_reach_another_method
    status, lines, = tydy("rename", "Crate#tare", "mass", "--write")

    assert_equal 1, status
    assert_equal [[28, "send(:tare) names the method by a literal"], [29, "send(:tare) names the method by a literal"]],
      kind(lines, "blocker").map { [_1["line"], _1["reason"]] }
    assert_equal original("lib/crate.rb"), file("lib/crate.rb")
  end

  def test_refuses_a_name_on_a_descendant_that_inherits_the_old_method
    tydy()
    # Cart#sum knows only Item. The same call can dispatch to a SaleItem.
    ruby = original("lib/shop.rb") + <<~RUBY
      class SaleItem < Item
        def price_total = 0
      end
    RUBY
    rbs = original("sig/shop.rbs") + <<~RBS
      class SaleItem < Item
        def price_total: () -> Integer
      end
    RBS
    File.write(File.join(@copy, "lib/shop.rb"), ruby)
    File.write(File.join(@copy, "sig/shop.rbs"), rbs)

    status, lines, = tydy("rename", "Item#total", "price_total", "--write")
    assert_equal 1, status, lines.inspect
    assert_equal "refused", lines.last.dig("result", "verdict")
    assert_equal ["::SaleItem#price_total already exists"], kind(lines, "blocker").map { _1["reason"] }
    assert_equal ruby, file("lib/shop.rb")
    assert_equal rbs, file("sig/shop.rbs")
  end

  def test_a_reopened_descendant_can_intercept_the_new_name_outside_the_steepfile
    tydy()
    ruby = original("lib/shop.rb") + "class SaleItem < Item\nend\n"
    rbs = original("sig/shop.rbs") + "class SaleItem < Item\nend\n"
    extension = "class SaleItem\n  def price_total = 0\nend\n"
    files = { "lib/shop.rb" => ruby, "sig/shop.rbs" => rbs, "extension.rb" => extension }
    files.each { |path, text| File.write(File.join(@copy, path), text) }

    status, lines, = tydy("rename", "Item#total", "price_total", "--write")
    assert_equal 1, status, lines.inspect
    assert_equal "refused", lines.last.dig("result", "verdict")
    assert_equal [{ "path" => "extension.rb", "line" => 2, "reason" => "::SaleItem#price_total already exists in Ruby",
                    "fix" => "choose another name" }], kind(lines, "blocker")
    files.each { |path, text| assert_equal text, file(path) }
  end

  def test_a_ruby_only_subclass_can_intercept_a_call_typed_as_its_parent
    tydy()
    extension = "class SaleItem < Item\n  def price_total = 0\nend\n"
    File.write(File.join(@copy, "extension.rb"), extension)
    status, lines, = tydy("rename", "Item#total", "price_total", "--write")
    assert_equal 1, status, lines.inspect
    assert_equal "refused", lines.last.dig("result", "verdict")
    assert_equal [{ "path" => "extension.rb", "line" => 1,
                    "reason" => "::SaleItem may inherit from ::Item but is missing from its RBS descendants",
                    "fix" => "declare the subclass and its superclass in RBS and check the file" }], kind(lines, "blocker")
    assert_equal original("lib/shop.rb"), file("lib/shop.rb")
    assert_equal original("sig/shop.rbs"), file("sig/shop.rbs")
    assert_equal extension, file("extension.rb")
  end

  def test_a_missing_intermediate_class_blocks_a_nested_receiver
    tydy()
    extension = <<~RUBY
      module Offers
        class SaleItem < ::Item
        end
        class Special < SaleItem
          def price_total = 0
        end
      end
    RUBY
    File.write(File.join(@copy, "extension.rb"), extension)
    status, lines, = tydy("rename", "Item#total", "price_total", "--write")
    assert_equal 1, status, lines.inspect
    assert_equal ["::Offers::SaleItem may inherit from ::Item but is missing from its RBS descendants"],
      kind(lines, "blocker").map { _1["reason"] }
    assert_equal original("lib/shop.rb"), file("lib/shop.rb")
  end

  def test_a_different_receiver_or_method_kind_does_not_intercept_the_new_name
    tydy()
    extension = "class Item\n  def self.price_total = 0\nend\nclass Box\n  def price_total = 0\nend\n"
    File.write(File.join(@copy, "extension.rb"), extension)

    status, lines, = tydy("rename", "Item#total", "price_total", "--write")
    assert_equal 0, status, lines.inspect
    assert_equal "written", lines.last.dig("result", "verdict")
    assert_equal extension, file("extension.rb")
  end

  def test_refuses_a_method_that_observes_its_own_name_even_inside_a_block
    tydy()
    %w[__method__ __callee__].each do |read|
      ruby = original("lib/sticker.rb").sub('"sale"', "1.times.map { #{read} }.join")
      File.write(File.join(@copy, "lib/sticker.rb"), ruby)
      status, lines, = tydy("rename", "Sticker#text", "caption", "--write")
      assert_equal 1, status, lines.inspect
      assert_equal ["#{read} observes the method name"], kind(lines, "blocker").map { _1["reason"] }
      assert_equal ruby, file("lib/sticker.rb")
      assert_equal original("sig/sticker.rbs"), file("sig/sticker.rbs")
    end
  end

  def test_only_an_undeclared_instance_variable_needs_a_declaration
    tydy()
    File.write(File.join(@copy, "lib/shop.rb"), original("lib/shop.rb").sub("thing.label", "[@missing.label, @known.label]"))
    File.write(File.join(@copy, "sig/shop.rbs"), original("sig/shop.rbs").sub("class Report\n", "class Report\n  @known: untyped\n"))

    status, lines, = tydy("refs", "Line#label", "--members")
    assert_equal 1, status
    assert_equal [
      "the type is lost at ivar at line 56 in ::Report#loose: declare the instance variable in the class's RBS",
      "the type is lost at ivar at line 56 in ::Report#loose"
    ], kind(lines, "blocker").map { _1["fix"] }
  end

  def test_refuses_a_name_a_template_spells
    status, lines, = tydy("rename", "Cart#box_total", "boxed")

    assert_equal 1, status
    assert_equal [["views/cart.html.erb", 1]], kind(lines, "blocker").map { [_1["path"], _1["line"]] }
  end

  def test_refuses_a_data_member_unless_asked_because_its_name_is_data_too
    status, lines, = tydy("rename", "Line#count", "amount", "--write")

    assert_equal 1, status
    assert_match(/to_h, members, inspect/, kind(lines, "blocker").first["reason"])
  end

  def test_renames_a_data_member_with_its_keywords_and_signature_as_checked
    status, lines, = tydy("rename", "Line#count", "amount", "--members", "--write")

    assert_equal 0, status
    assert_equal "checked", kind(lines, "result").first["proof"]
    assert_includes file("lib/shop.rb"), "Line = Data.define(:label, :amount)"
    assert_includes file("lib/shop.rb"), 'Line.new(label: "tea", amount: 2), Line.new(label: "cup", amount: 1)'
    assert_includes file("lib/shop.rb"), "line.amount"
    assert_includes file("sig/shop.rbs"), "def self.new: (String label, Integer amount) -> instance\n              | (label: String, amount: Integer) -> instance"
    assert_includes file("sig/shop.rbs"), "def self.members: () -> [ :label, :amount ]"
  end

  def test_keyword_offsets_in_a_utf8_signature_buffer
    text = "class Bundle\n  def self.new: (é: String, part: Integer) -> instance\nend\n"
    buffer = RBS::Buffer.new(name: Pathname("bundle.rbs"), content: text)
    _, _, declarations = RBS::Parser.parse_signature(buffer)
    # The CLI reads binary files. Exercise the same edit on a UTF-8 buffer.
    plan = Tydy::Rename.allocate
    plan.instance_variable_set(:@target, Tydy::Target.parse("Bundle#part"))
    plan.instance_variable_set(:@new_name, "piece")
    plan.instance_variable_set(:@edits, [])
    plan.send(:keyword_signature, "bundle.rbs", text, declarations.first.members.first)
    assert_equal ["part"], plan.edits.map { text.byteslice(_1.from..._1.to) }
  end

  def test_data_keyword_after_a_multibyte_literal
    copy
    path = File.join(@copy, "sig/shop.rbs")
    before = File.read(path).sub("label: String, count:", 'label: String | "é", count:')
    File.write(path, before)

    status, lines, err = tydy("rename", "Line#count", "amount", "--members", "--write")

    assert_equal 0, status, [lines, err].inspect
    assert_includes File.read(path), 'label: String | "é", amount: Integer'
    assert_includes File.read(path), "def self.members: () -> [ :label, :amount ]"
  end

  def test_refs_lists_every_reference_and_says_whether_the_list_is_complete
    status, lines, = tydy("refs", "Item#total")

    assert_equal 0, status
    assert_equal true, kind(lines, "result").first["complete"]
    assert_equal 5, kind(lines, "reference").size
  end

  def test_refs_keeps_the_target_first_and_orders_overrides_independently_of_load_order
    tydy()
    File.write(File.join(@copy, "lib/shop.rb"), "\nclass Bundle < Item\n  def total = 1\nend\n", mode: "a")
    File.write(File.join(@copy, "sig/shop.rbs"), "\nclass Bundle < Item\n  def total: () -> Integer\nend\n", mode: "a")
    status, lines, = tydy("refs", "Item#total")

    assert_equal 0, status
    assert_equal ["::Item#total", "::Bundle#total", "::Gift#total"], lines.last.dig("result", "family")
  end

  def test_a_usage_error_exits_two
    status, _, err = tydy("rename", "total")

    assert_equal 2, status
    assert_match(/rename takes METHOD and NEW/, err)
  end
  def test_a_method_that_hides_kernel_is_one_method_alone_and_says_what_it_assumes
    status, lines, = tydy("rename", "Door#open", "unlocks?", "--write")
    result = kind(lines, "result").first

    assert_equal 0, status
    assert_equal ["::Door#open"], result["family"]
    assert_equal "proven", result["proof"]
    assert_includes kind(lines, "assumption").map { _1["reason"] },
      "::Door#open hides ::Kernel#open; library code that runs with ::Door as self and calls open without a receiver reaches ::Kernel#open after the rename"
    assert_includes file("lib/shop.rb"), "unlocks?(key) ? \"in\""
    assert_includes file("sig/shop.rbs"), "private def unlocks?: (String key) -> bool"
    assert_equal original("script/log.rb"), file("script/log.rb")
  end

  def test_a_call_on_another_receiver_in_an_unread_file_blocks_only_a_public_method
    status, lines, = tydy("rename", "Label#tag", "badge")

    assert_equal 1, status
    assert_equal [["script/log.rb", 2, "a call of tag in a file the type checker did not read"]],
      kind(lines, "blocker").map { [_1["path"], _1["line"], _1["reason"]] }
  end
  def test_lists_the_places_of_a_predicate
    tydy("rename", "Door#open", "unlocks?", "--write")
    status, lines, = tydy("refs", "Door#unlocks?")

    assert_equal 0, status
    assert_equal [["lib/shop.rb", 102, "call"], ["lib/shop.rb", 107, "def"], ["sig/shop.rbs", 58, "signature"]],
      kind(lines, "reference").map { [_1["path"], _1["line"], _1["kind"]] }
  end
end
