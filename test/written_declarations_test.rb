# frozen_string_literal: true

# A generator can write a library's classes into the project's own
# signature files. Such a declaration is the project's only where the
# project's Ruby writes the method in that owner.
require "test_helper"

class WrittenDeclarationsTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/post.rb"), <<~RUBY)
      class Post < Record
        def to_param
          "post"
        end

        def title
          "title"
        end
      end

      class Record
        def title
          "record"
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/post.rbs"), <<~RBS)
      class Post < Record
        def to_param: () -> String
        def title: () -> String
      end
    RBS
    # As a generator writes a library's class: declared here, written in
    # no Ruby of the project, except for the one method it reopens.
    File.write(File.join(@copy, "sig/record.rbs"), <<~RBS)
      class Record
        def to_param: () -> String
        def title: () -> String
      end
    RBS
  end

  def test_a_declaration_no_ruby_of_the_project_writes_is_a_library_one
    status, rows, err = tydy("refs", "Post#to_param")
    assert_equal 1, status, "#{err}\n#{rows.inspect}"
    assert_includes rows.filter_map { _1.dig("blocker", "reason") }, "::Record#to_param is declared by a library, which tydy does not change"
  end

  def test_a_method_the_project_writes_in_the_owner_stays_the_project_one
    status, rows, err = tydy("rename", "Post#title", "heading", "--write")
    assert_equal 0, status, "#{err}\n#{rows.inspect}"
    assert_equal "written", rows.last.dig("result", "verdict")
    assert_includes file("lib/post.rb"), "def heading\n    \"record\""
  end
end
