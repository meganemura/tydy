# frozen_string_literal: true

require_relative "test_helper"

class DataKeywordsTest < Minitest::Test
  include FixtureProject

  PATH = "lib/quote.rb"
  SIG = "sig/quote.rbs"
  ARGS = ["data-keywords", "#{PATH}:28", "--write"].freeze

  def test_order_even_when_both_members_are_integers
    tydy()
    text = original(PATH).sub("size(w, h)", "size(values)").sub("w, h", "values.shift.to_i, values.shift.to_i")
    File.write(File.join(@copy, PATH), text)
    File.write(File.join(@copy, SIG), original(SIG).sub("(Integer, Integer)", "(Array[Integer])"))
    status, lines, = tydy(*ARGS)
    assert_equal 0, status, lines.inspect
    assert_equal "checked", lines.last.dig("result", "proof")
    assert_equal text.sub("values.shift.to_i, values.shift.to_i", "width: values.shift.to_i, height: values.shift.to_i"), file(PATH)
    scope = Module.new
    scope.module_eval(file(PATH))
    values = [7, 3, 11]
    assert_equal({ width: 7, height: 3 }, scope.const_get(:Display).new.size(values).to_h)
    assert_equal [11], values
  end

  def test_signature_must_agree_with_the_position_and_type_of_each_member
    tydy()
    File.write(File.join(@copy, SIG), original(SIG).sub("width: Integer, height:", "width: Numeric, height:"))
    refused(original(PATH), "self.new")
  end

  def test_reopened_class
    refused(original(PATH) + "\nclass Display::Size\nend\n", "reopenings")
  end

  def test_custom_constructor
    refused(original(PATH).sub("height)", "height) { def initialize(**kw) = super(**kw) }"), "constructors")
  end

  def test_splat
    refused(original(PATH).sub("new(w, h)", "new(*[w, h])"), "positional")
  end

  def test_already_named
    refused(original(PATH).sub("new(w, h)", "new(width: w, height: h)"), "positional")
  end

  private

  def refused(text, message)
    tydy()
    File.write(File.join(@copy, PATH), text)
    status, lines, = tydy(*ARGS)
    assert_equal 1, status, lines.inspect
    assert_includes kind(lines, "blocker").first.values.join(" "), message
    assert_equal text, file(PATH)
  end
end
