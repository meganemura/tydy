# frozen_string_literal: true

# Lexical superclass resolution stops at an inner constant declared in RBS,
# so `module Museum; class Ledger; end; class Exhibit < Ledger; end; end`
# does not falsely match top-level `::Ledger`.
require "test_helper"

class SubclassResolutionTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/ledger.rb"), <<~RUBY)
      class Ledger
        def label
          "main"
        end
      end

      module Museum
        class Ledger
        end
        class Exhibit < Ledger
        end
      end

      class Receipt
        def text
          Ledger.new.label
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/ledger.rbs"), <<~RBS)
      class Ledger
        def label: () -> String
      end
      module Museum
        class Ledger
        end
        class Exhibit < ::Museum::Ledger
        end
      end
      class Receipt
        def text: () -> String
      end
    RBS
  end

  def test_renames_top_level_class_method_when_inner_superclass_shadows_it
    status, rows, err = tydy("rename", "Ledger#label", "caption", "--write")
    assert_equal 0, status, "#{err}\n#{rows.inspect}"
    assert_equal %w[written proven], rows.last.fetch("result").values_at("verdict", "proof")
    assert_includes file("lib/ledger.rb"), "def caption\n"
    assert_includes file("lib/ledger.rb"), "Ledger.new.caption"
    assert_includes file("sig/ledger.rbs"), "def caption: () -> String"

    mod = Module.new
    mod.module_eval(file("lib/ledger.rb"), "lib/ledger.rb", 1)
    assert_same mod::Museum::Ledger, mod::Museum::Exhibit.superclass
    refute mod::Museum::Exhibit < mod::Ledger
    assert_equal "main", mod::Receipt.new.text
  end

  def test_still_refuses_when_no_inner_class_shadows_top_level_parent
    File.write(File.join(@copy, "lib/ledger.rb"), file("lib/ledger.rb").sub("  class Ledger\n  end\n", ""))
    File.write(File.join(@copy, "sig/ledger.rbs"), <<~RBS)
      class Ledger
        def label: () -> String
      end
      module Museum
        class Exhibit
        end
      end
      class Receipt
        def text: () -> String
      end
    RBS

    status, rows, _err = tydy("rename", "Ledger#label", "caption")
    assert_equal 1, status
    assert_equal "refused", rows.last.dig("result", "verdict")
    assert rows.any? { _1.dig("blocker", "reason").to_s.include?("::Museum::Exhibit may inherit from ::Ledger") }, rows.inspect
  end
end
