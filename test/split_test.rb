# frozen_string_literal: true

# A class that grew too long for one file. The fixture runs code while its
# class loads, so a member that code reaches must stay. Each written case runs
# the program after, since a member that comes too late raises.
require "test_helper"

class SplitTest < Minitest::Test
  include FixtureProject

  RECEIPT = "Till::Receipt"
  NEW = "lib/till/receipt_tax.rb"

  def split(*args) = tydy("split", *args, fixture: "split")

  def words(extra = "")
    copy("split")
    File.write(File.join(@copy, "lib/words.rb"), <<~RUBY)
      module Words
        module_function
        def one = "one"
        def two = one
        #{extra}
      end
    RUBY
    File.write(File.join(@copy, "sig/words.rbs"), <<~RBS)
      module Words
        def self?.one: () -> String
        def self?.two: () -> String
      end
    RBS
  end

  def words_result
    out, status = Open3.capture2e(RbConfig.ruby, "-r./lib/words", "-e",
      "p [Words.two, Words.private_instance_methods(false).include?(:two)]", chdir: @copy)
    assert status.success?, out
    out
  end

  def test_split_does_not_replace_a_later_singleton_method_with_a_module_function
    words('def self.two = "later"')
    assert_equal "[\"later\", true]\n", words_result
    assert_match(/module_function|defines/, reason("Words", NEW, "two", "--write"))
    assert_equal "[\"later\", true]\n", words_result
  end

  def test_split_does_not_repeat_a_custom_module_function
    words
    path = File.join(@copy, "lib/words.rb")
    File.write(path, <<~RUBY + File.read(path))
      module Words
        def self.module_function
          puts "called"
        end
      end
    RUBY
    assert_match(/module_function/, reason("Words", NEW, "two", "--write"))
  end

  def test_split_keeps_both_sides_of_a_module_function
    words
    before = words_result
    assert_equal "[\"one\", true]\n", before
    status, rows, err = split("Words", NEW, "two", "--write")
    assert_equal 0, status, err + rows.inspect
    assert_includes file(NEW), "  module_function\n"
    assert_equal before, words_result
  end

  # The copy with one text of a file changed.
  def with(from, to, path: "lib/till.rb")
    copy("split")
    text = file(path)
    assert_includes text, from
    File.write(File.join(@copy, path), text.sub(from) { to })
  end

  def run_it
    out, status = Open3.capture2e(RbConfig.ruby, "lib/till.rb", chdir: @copy)
    assert status.success?, out
    out
  end

  # The refusal of a plan, which writes nothing.
  def reason(*args)
    status, rows, err = split(*args)
    assert_equal 1, status, err + rows.inspect
    refute File.exist?(File.join(@copy, args.fetch(1))) unless args.fetch(1) == "lib/till/coin.rb"
    kind(rows, "blocker").fetch(0).fetch("reason")
  end

  def test_members_move_to_a_file_that_opens_the_class_again
    copy("split")
    before = run_it
    text = file("lib/till.rb")
    status, rows, err = split(RECEIPT, NEW, "tax..print,tax_of,rate", "--write")
    assert_equal 0, status, err + rows.inspect
    assert_equal before, run_it
    assert_equal <<~RUBY, file(NEW)
      # frozen_string_literal: true

      # Additional definitions for Till::Receipt.
      module Till
        class Receipt
          def tax
            lines.sum { |line| tax_of(line) }
          end

          # @return the whole price
          def total
            net + tax
          end

          def print
            note = <<~TEXT
              Receipt \#{number}

              Total: \#{total} \#{CURRENCY}
            TEXT
            note + footer
          end

          private

          def tax_of(line)
            line.price * line.count * rate(line.kind) / 100
          end

          def rate(kind)
            RATES.fetch(kind)
          end
        end
      end
    RUBY
    left = file("lib/till.rb")
    assert_includes left, "  LAST = Receipt.empty.number\nend\n\nrequire_relative \"till/receipt_tax\"\n\nputs "
    assert_includes left, "    end\n\n    def to_s = print\n\n    private\n\n    def footer\n"
    # Each line is in one of the two files, and none is new but the require.
    assert_equal ["require_relative \"till/receipt_tax\"\n"], left.lines - text.lines
    assert_empty text.lines - left.lines - file(NEW).lines
    assert_equal ["tydy split Till::Receipt lib/till/receipt_tax.rb tax..print,tax_of,rate"], kind(rows, "result").map { _1["command"] }
  end

  def test_what_hides_a_constant_goes_with_it
    copy("split")
    before = run_it
    status, rows, err = split(RECEIPT, NEW, "RATES,.numbered,shout", "--write")
    assert_equal 0, status, err + rows.inspect
    assert_equal before, run_it
    assert_includes file(NEW), "    RATES = { food: 8, other: 10 }.freeze #: Hash[Symbol, Integer]\n\n    def self.numbered(lines)\n"
    assert_includes file(NEW), "    private\n\n    def shout(text) = text.upcase\n    private_constant :RATES\n  end\nend\n"
    refute_includes file("lib/till.rb"), "RATES ="
    refute_match(/\n\n\n/, file("lib/till.rb"))
  end

  def pens(between: "", body: 'def label = "pen"', after: "")
    copy("split")
    File.write(File.join(@copy, "lib/pens.rb"), <<~RUBY)
      module Pens
        Pen = Data.define(:price)
        #{between}
        class Pen
          #{body}
        end
        #{after}
        class Ink; end
      end
    RUBY
    File.write(File.join(@copy, "sig/pens.rbs"), <<~RBS)
      module Pens
        class Pen < Data
          def label: () -> String
        end
        class Ink
        end
      end
    RBS
  end

  def pen_result
    out, status = Open3.capture2e(RbConfig.ruby, "-r./lib/pens", "-e",
      "pen = Pens::Pen.new(9); p [pen.price, pen.label]", chdir: @copy)
    assert status.success?, out
    out
  end

  def test_split_stays_before_code_that_needs_the_data_class
    pens(after: "SAMPLE = Pen.new(9).label")
    assert_equal "[9, \"pen\"]\n", pen_result
    assert_match(/Pen/, reason("Pens", NEW, "Pen", "--write"))
    assert_equal "[9, \"pen\"]\n", pen_result
  end

  def test_split_keeps_the_order_of_a_data_class_and_other_load_time_code
    pens(between: "ORIGINAL = Pen.instance_methods(false)")
    assert_match(/Pen/, reason("Pens", NEW, "Pen", "--write"))
    pens(body: 'def label = "pen"; puts :first', after: "puts :last")
    assert_match(/Pen/, reason("Pens", NEW, "Pen", "--write"))
  end

  def test_split_does_not_change_which_data_constant_is_used
    pens(after: "Data = Struct")
    assert_match(/Data|Pen/, reason("Pens", NEW, "Pen", "--write"))
  end

  def test_split_does_not_move_data_past_a_parallel_or_conditional_assignment
    ["Data, = [Struct]", "Pens::Data, = [Struct]", "Data &&= Struct"].each do |assignment|
      pens(after: assignment)
      before = pen_result
      assert_match(/Data/, reason("Pens", NEW, "Pen", "--write"))
      assert_equal before, pen_result
    end
  end

  def test_split_does_not_reverse_writes_to_the_class_name
    ["Pen, = [String]", "Pens::Pen, = [String]", "Pen &&= String", "Pens::Pen ||= String"].each do |assignment|
      pens(after: assignment)
      before = file("lib/pens.rb")
      assert_match(/Pen/, reason("Pens", NEW, "Pen", "--write"))
      assert_equal before, file("lib/pens.rb")
    end
  end

  def test_split_moves_the_data_definition_before_its_methods
    pens
    before = pen_result
    status, rows, err = split("Pens", NEW, "Pen", "--write")
    assert_equal 0, status, err + rows.inspect
    assert_operator file(NEW).index("Pen = Data.define"), :<, file(NEW).index("class Pen")
    refute_includes file("lib/pens.rb"), "class Pen"
    assert_equal before, pen_result
  end

  def test_a_nested_class_gets_its_own_file
    with("LAST = Receipt.empty.number", "LAST = 100")
    before = run_it
    status, rows, err = split("Till", "lib/till/receipt.rb", "Receipt", "--write")
    assert_equal 0, status, err + rows.inspect
    assert_equal before, run_it
    assert_equal "# frozen_string_literal: true\n\n# Additional definitions for Till.\nmodule Till\n  # What a customer pays for.\n  class Receipt\n", file("lib/till/receipt.rb").lines.first(6).join
    refute_includes file("lib/till.rb"), "class Receipt"
    # A second split of the class is told which opening it means.
    status, rows, err = split(RECEIPT, NEW, "tax", "--in", "lib/till/receipt.rb", "--write")
    assert_equal 0, status, err + rows.inspect
    assert_equal before, run_it
    assert_includes file("lib/till/receipt.rb"), "end\n\nrequire_relative \"receipt_tax\"\n"
  end

  def test_successive_splits_share_one_group_of_requires
    copy("split")
    before = run_it
    %w[tax footer].each do |name|
      path = "lib/till/#{name}.rb"
      status, rows, err = split(RECEIPT, path, name, "--in", "lib/till.rb", "--write")
      assert_equal 0, status, err + rows.inspect
      assert_equal before, run_it
    end
    assert_includes file("lib/till.rb"), "end\n\nrequire_relative \"till/footer\"\nrequire_relative \"till/tax\"\n\nputs "
  end

  def test_a_plan_writes_nothing
    status, rows, = split(RECEIPT, NEW, "tax")
    assert_equal 0, status
    assert_equal "possible", kind(rows, "result").fetch(0)["verdict"]
    assert_equal original("lib/till.rb", fixture: "split"), file("lib/till.rb")
    refute File.exist?(File.join(@copy, NEW))
  end

  # `FIRST` is read by the next constant, `round` by the same line, and the
  # last line of the module makes a receipt and asks its number.
  def test_a_member_that_loading_reaches_stays
    assert_match(/reads FIRST/, reason(RECEIPT, NEW, "FIRST"))
    assert_match(/calls \.round/, reason("Till", NEW, ".round"))
    assert_match(/calls \.empty/, reason(RECEIPT, NEW, ".empty"))
    assert_match(/Till::Receipt\.empty, which runs while the class loads, calls initialize/, reason(RECEIPT, NEW, "initialize"))
    assert_match(/calls number/, reason(RECEIPT, NEW, "number"))
  end

  def test_an_alias_and_a_computed_name
    with("    def to_s = print\n", "    def to_s = print\n    alias show print\n")
    assert_match(/`alias show print` runs while the class loads/, reason(RECEIPT, NEW, "print"))
    with("    alias show print\n", "    public(*[:net].map(&:to_sym))\n")
    assert_match(/calls public with a name the text does not say/, reason(RECEIPT, NEW, "shout"))
  end

  def test_a_class_opened_again_below_stays
    with("  LAST = Receipt.empty.number", "  class Tray\n    def coins = COINS\n  end\n\n  class Tray\n    def full? = true\n  end\n  LAST = 1")
    assert_match(/loads opens Tray again/, reason("Till", NEW, "Tray"))
  end

  def test_two_definitions_keep_their_order
    with("module Till\n", "module Till\n  class Receipt\n    def net = 0\n  end\n", path: "lib/till/coin.rb")
    assert_match(/defines net 2 times/, reason(RECEIPT, NEW, "net", "--in", "lib/till.rb"))
  end

  def test_what_reads_its_own_place_stays
    with("def shout(text) = text.upcase", "def shout(text) = text + __FILE__")
    assert_match(/__FILE__ in shout would name another place/, reason(RECEIPT, NEW, "shout"))
  end

  def test_a_range_that_holds_a_statement_is_named
    with("    def tax\n", "    puts \"loading\" if $DEBUG\n\n    def tax\n")
    assert_match(/the range holds `puts "loading"/, reason(RECEIPT, NEW, "net..total"))
  end

  def test_names_that_are_not_there_and_a_file_that_is
    assert_match(/no one body of Till::Receipt holds nothing/, reason(RECEIPT, NEW, "tax,nothing"))
    assert_match(/already exists/, reason(RECEIPT, "lib/till/coin.rb", "tax"))
    assert_match(/no Ruby file of the project opens Till::Nobody/, reason("Till::Nobody", NEW, "tax"))
  end

  def test_an_autoloader_finds_no_constant_in_such_a_file
    with("module Till\n", "Zeitwerk::Loader.new if defined?(Zeitwerk)\nmodule Till\n", path: "lib/till/coin.rb")
    assert_match(/an autoloader reads the project's files/, reason(RECEIPT, NEW, "tax"))
  end

  # A `new` in the body of the class makes the object there and then.
  def test_an_object_made_while_loading_may_be_asked_for_its_text
    assert_match(/Ruby may call its to_s by itself/, reason(RECEIPT, NEW, "to_s"))
  end
end
