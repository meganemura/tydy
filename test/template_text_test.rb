# frozen_string_literal: true

require "test_helper"

class TemplateTextTest < Minitest::Test
  def kinds(path, text, bare)
    Tydy::TemplateText.new(path, text).spellings(bare).map { [_1.line, _1.kind] }
  end

  def test_erb_text_classes_comments_and_block_locals_are_no_calls
    text = "<%# deliver later %>\n<p class=\"deliver\">We deliver.</p>\n<% @orders.each do |deliver| %>\n<%= deliver %>\n<% end %>\n<%= @order.deliver %>\n"
    assert_equal [[1, :text], [2, :text], [2, :text], [3, :local], [4, :local], [6, :code]], kinds("a.html.erb", text, "deliver")
  end

  def test_erb_that_does_not_parse_keeps_every_spelling_code
    assert_equal [[1, :code]], kinds("a.html.erb", "<% @orders.each do |deliver| %>\n", "deliver")
  end

  def test_slim_ruby_is_after_a_marker_in_attributes_and_in_interpolation
    text = ".deliver\nli To deliver\n- if @order.deliver\np = deliver\ndiv class=\"x \#{deliver}\"\np Hello \#{deliver}\n| deliver\n  deliver \#{deliver}\n"
    assert_equal [[1, :text], [2, :text], [3, :code], [4, :code], [5, :unknown], [6, :code], [7, :text], [8, :text], [8, :code]],
      kinds("a.html.slim", text, "deliver")
  end

  def test_haml_ruby_is_after_a_marker
    text = "%p deliver\n.deliver\n= deliver\n%a{href: deliver} x\n-# deliver\n"
    assert_equal [[1, :text], [2, :text], [3, :code], [4, :unknown], [5, :text]], kinds("a.html.haml", text, "deliver")
  end

  def test_jbuilder_is_ruby_but_its_comments
    assert_equal [[1, :text], [2, :code]], kinds("a.json.jbuilder", "# deliver\njson.deliver @order.deliver\n", "deliver").first(2)
  end
end
