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
  def kinds_and_literals(path, text, bare)
    Tydy::TemplateText.new(path, text).spellings(bare).map { [_1.line, _1.kind, _1.literal] }
  end

  # A key with no value calls the method of its name.
  def test_a_key_with_no_value_is_a_call
    [["a.html.erb", "<%= row(deliver:) %><%= { deliver: } %><%= row(deliver: 1) %>\n"], ["a.html.erb", "<% row(deliver:, { deliver: }) do %><%= row deliver: 1 %>\n"],
     ["a.json.jbuilder", "json.merge!({ deliver: }, deliver:, one: 1)\nrow deliver: 1\n"]].each do |path, text|
      found = Tydy::TemplateText.new(path, text).spellings("deliver")
      assert_equal [[:code, true], [:code, true], [:literal, false]], found.map { [_1.kind, _1.shorthand] }, text
    end
    assert_equal [[1, :local], [1, :local]], kinds("a.html.erb", "<% deliver = 1 %><%= { deliver: } %>\n", "deliver")
  end

  def test_a_spelling_in_a_string_or_a_symbol_of_the_ruby_is_a_literal
    text = "<% if action_name == \"deliver\" %>x<% end %>\n<%= link_to \"x\", deliver: 1 %>\n<%= \"deliver now\" %><%= @order.deliver %>\n"
    assert_equal [[1, :literal, "deliver"], [2, :literal, "deliver"], [3, :literal, "deliver now"], [3, :code, nil]],
      kinds_and_literals("a.html.erb", text, "deliver")
    assert_equal [[1, :literal, "deliver"], [2, :code, nil]], kinds_and_literals("a.html.slim", "- if action_name == \"deliver\"\n  p = @order.deliver\n", "deliver")
  end

  def test_an_operator_is_spelled_where_the_ruby_calls_it
    text = "<%= a / b %>\n<%= link_to \"/\", \"/x\" %>\n<% x = [] %>\n<p>1/2</p>\n"
    assert_equal [[1, :code], [2, :literal]], kinds("a.html.erb", text, "/")
    assert_equal [[2, :code]], kinds("a.html.erb", "<% x = [] %>\n<%= y[1] %>\n<p>[x]</p>\n", "[]")
  end

  def test_an_operator_in_ruby_that_does_not_parse_stays_code
    assert_equal [[1, :code], [2, :code]], kinds("a.html.slim", "- @rows.each do |row| total = row / 2\n  = total / 2\np 1/2\n", "/")
  end

  def test_a_template_that_yields_is_ruby_that_parses
    text = "<%= yield %>\n<%= link_to \"/\", \"/x\" %><%= a / b %>\n<%= deliver %>\n<% @orders.each do |deliver| %><%= deliver %><% end %>\n"
    assert_equal [[2, :literal, "/"], [2, :code, nil]], kinds_and_literals("a.html.erb", text, "/")
    assert_equal [[3, :code], [4, :local], [4, :local]], kinds("a.html.erb", text, "deliver")
  end

  def test_a_ruby_comment_in_a_tag_is_no_code_up_to_the_tag
    text = "<% # deliver later %>\n<%= @order.deliver %><% # c %><%= deliver %>\n"
    assert_equal [[1, :text], [2, :code], [2, :code]], kinds("a.html.erb", text, "deliver")
    assert_equal [[1, :text], [2, :code], [2, :text]], kinds("a.html.slim", "- # deliver later\n= @order.deliver # deliver\n", "deliver")
  end

  def test_a_name_with_a_question_mark_is_another_method
    text = "<% if @order.deliver? %><%= @order.deliver %><% end %>\n<%= @order.deliver!=1 %>\n"
    assert_equal [[1, :code], [2, :code]], kinds("a.html.erb", text, "deliver")
    assert_equal [[1, :code]], kinds("a.html.erb", text, "deliver?")
  end

end
