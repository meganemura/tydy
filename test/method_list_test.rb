# frozen_string_literal: true

require "test_helper"

class MethodListTest < Minitest::Test
  include FixtureProject

  def project(expr)
    copy
    ruby = <<~CODE
      class Shelf
        def title = "tea"
        def listed
          #{expr}
        end
      end
    CODE
    sig = "class Shelf\n  def title: () -> String\n  def listed: () -> bool\nend\n"
    File.write(File.join(@copy, "lib/shelf.rb"), ruby)
    File.write(File.join(@copy, "sig/shelf.rbs"), sig)
    [ruby, sig]
  end

  def test_membership_can_change_for_either_spelling
    ["self.methods.include?(:title)", "public_methods.member?(:heading)",
     "Shelf.instance_methods(false).include?(:title)",
     "[:title].intersect?(methods)",
     "methods.any? { |m| m == :title }",
     "methods.any? { _1 == :title }",
     "methods.any? { it == :title }",
     "methods.none? { |m| :heading == m }",
     "list = methods; key = :title; list.include?(key)",
     "methods.map(&:to_s).include?('title')"].each do |expr|
      ruby, sig = project(expr)
      status, rows, = tydy("rename", "Shelf#title", "heading", "--write")
      assert_equal 1, status, rows.inspect
      assert kind(rows, "blocker").any? { _1["reason"].include?("method list is tested") }, rows.inspect
      assert_equal ruby, file("lib/shelf.rb")
      assert_equal sig, file("sig/shelf.rbs")
    end
  end

  def test_data_and_queries_for_other_names_stay_separate
    project("methods.include?(:size) || [:price].include?(:title)")
    status, rows, = tydy("rename", "Shelf#title", "heading", "--write")
    assert_equal 0, status, rows.inspect
  end
end
