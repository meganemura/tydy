# frozen_string_literal: true

require "test_helper"
require "rbconfig"

# A rename that reaches templates: their text, classes, comments, and
# locals are no places; their calls are places only through the compiled
# templates the caller hands tydy.
class TemplatesTest < Minitest::Test
  include FixtureProject

  COMPILER = File.expand_path("support/compile_views.rb", __dir__)
  LIB = File.expand_path("../lib", __dir__)

  def setup
    @compiled = Dir.mktmpdir("tydy-compiled")
  end

  def teardown
    super
    FileUtils.rm_rf(@compiled)
  end

  def compile_command
    [RbConfig.ruby, "-I", LIB, COMPILER, ".", @compiled].join(" ")
  end

  def compile
    system(RbConfig.ruby, "-I", LIB, COMPILER, ".", @compiled, chdir: copy("views"), exception: true)
  end

  def test_without_compiled_templates_only_template_ruby_blocks
    status, lines, = tydy("rename", "Shelf#total", "amount", fixture: "views")

    assert_equal 1, status
    assert_equal [
      ["views/shelves/_badge.html.erb", 1], ["views/shelves/list.html.slim", 3], ["views/shelves/list.html.slim", 5],
      ["views/shelves/show.html.erb", 3], ["views/shelves/show.html.erb", 4], ["views/shelves/show.html.erb", 7]
    ], kind(lines, "blocker").map { [_1["path"], _1["line"]] }
  end

  def test_renames_template_calls_and_checks_the_templates_compiled_after_the_write
    compile
    status, lines, = tydy("rename", "Shelf#total", "amount", "--templates", @compiled, "--write", "--compile", compile_command, fixture: "views")

    assert_equal 0, status, lines.inspect
    assert_equal "written", kind(lines, "result").first["verdict"]
    assert_equal original("views/shelves/show.html.erb", fixture: "views").gsub("@shelf.total", "@shelf.amount"), file("views/shelves/show.html.erb")
    assert_includes file("views/shelves/show.html.erb"), "<div class=\"shelf-total\">The total is below.</div>"
    assert_includes file("views/shelves/show.html.erb"), "do |total| %>\n  <span><%= total %></span>"
    assert_equal ".shelf-total\np The total of every shelf\n= @shelf.amount\n- [@shelf].each do |shelf|\n  p = shelf.amount\n",
      file("views/shelves/list.html.slim")
    assert_equal "<em><%= shelf.amount %></em>\n", file("views/shelves/_badge.html.erb")
  end

  def test_a_write_to_a_template_needs_a_command_that_compiles_it_again
    compile
    status, lines, = tydy("rename", "Shelf#total", "amount", "--templates", @compiled, "--write", fixture: "views")

    assert_equal 1, status
    assert_equal ["the write changes a template, and no command compiles the templates after it"], kind(lines, "blocker").map { _1["reason"] }.uniq
    assert_equal original("views/shelves/list.html.slim", fixture: "views"), file("views/shelves/list.html.slim")
  end

  def test_puts_the_files_back_when_the_compiler_fails_after_the_write
    compile
    status, lines, = tydy("rename", "Shelf#total", "amount", "--templates", @compiled, "--write", "--compile", "false", fixture: "views")

    assert_equal 3, status, lines.inspect
    assert_equal original("lib/shelf.rb", fixture: "views"), file("lib/shelf.rb")
    assert_equal original("views/shelves/list.html.slim", fixture: "views"), file("views/shelves/list.html.slim")
  end

  def test_refuses_a_line_whose_calls_reach_the_target_and_another_method
    compile
    status, lines, = tydy("rename", "Shelf#weight", "heft", "--templates", @compiled, fixture: "views")

    assert_equal 1, status
    assert_equal [["views/shelves/weights.html.erb", 1]], kind(lines, "blocker").map { [_1["path"], _1["line"]] }
  end

  def test_a_call_to_a_helper_reaches_the_method_the_view_forwards_to
    compile
    status, lines, = tydy("rename", "Counter#summary", "caption", "--templates", @compiled, "--write", "--compile", compile_command, fixture: "views")

    assert_equal 0, status, lines.inspect
    assert_includes file("views/shelves/show.html.erb"), "<p><%= caption %></p>"
  end

  def test_a_later_line_can_call_a_helper_when_a_render_omits_the_local
    path = "views/shelves/_optional.html.erb"
    File.write(File.join(copy("views"), path), "\n<%= summary %>\n")
    compile
    status, rows, = tydy("rename", "Counter#summary", "caption", "--templates", @compiled, "--write", "--compile", compile_command, fixture: "views")

    assert_equal 1, status, rows.inspect
    blocker = kind(rows, "blocker").find { _1["path"] == path && _1["line"] == 2 }
    assert_equal "check whether every render supplies summary as a local. If omitted, the name may call a helper", blocker.fetch("fix")
    assert_equal "\n<%= summary %>\n", file(path)
    assert_equal original("lib/shelf.rb", fixture: "views"), file("lib/shelf.rb")
  end

  def test_refuses_a_template_the_caller_could_not_compile
    compile
    manifest = File.join(@compiled, "templates.json")
    json = JSON.parse(File.read(manifest))
    json["templates"].find { _1["path"] == "views/shelves/list.html.slim" }.then { _1.delete("compiled") && _1["reason"] = "it renders only in a layout" }
    File.write(manifest, JSON.generate(json))
    status, lines, = tydy("rename", "Shelf#total", "amount", "--templates", @compiled, fixture: "views")

    assert_equal 1, status
    assert_equal [["views/shelves/list.html.slim", 3], ["views/shelves/list.html.slim", 5]], kind(lines, "blocker").map { [_1["path"], _1["line"]] }
    assert_includes kind(lines, "blocker").first["reason"], "it was not compiled: it renders only in a layout"
  end

  def test_refuses_a_template_the_compiled_folder_does_not_hold
    compile
    File.write(File.join(copy("views"), "views/shelves/new.html.erb"), "<%= @shelf.total %>\n")
    status, lines, = tydy("rename", "Shelf#total", "amount", "--templates", @compiled, fixture: "views")

    assert_equal 1, status
    assert_equal [["views/shelves/new.html.erb", 1, "the compiled templates hold no text for this template, which names total"]],
      kind(lines, "blocker").map { [_1["path"], _1["line"], _1["reason"]] }
  end
  def test_a_literal_in_a_template_is_data_as_in_a_ruby_file
    compile
    status, lines, = tydy("rename", "Shelf#label", "title", "--templates", @compiled, "--write", "--compile", compile_command, fixture: "views")

    assert_equal 0, status, lines.inspect
    assert_equal original("views/shelves/label.html.erb", fixture: "views").sub("@shelf.label", "@shelf.title"), file("views/shelves/label.html.erb")
    assert_equal [["views/shelves/label.html.erb", 1, "a literal \"label\" spells the name"], ["views/shelves/label.html.erb", 2, "a literal \"label\" spells the name"],
                  ["views/shelves/label.html.erb", 2, "a literal \"label\" spells the name"]],
      kind(lines, "assumption").map { [_1["path"], _1["line"], _1["reason"]] }
  end

  def test_strict_blocks_a_literal_in_a_template
    compile
    status, lines, = tydy("rename", "Shelf#label", "title", "--templates", @compiled, "--strict", fixture: "views")

    assert_equal 1, status
    assert_equal [["views/shelves/label.html.erb", 1], ["views/shelves/label.html.erb", 2]],
      kind(lines, "blocker").map { [_1["path"], _1["line"]] }
  end

  # `/` is a division only where the Ruby calls it, and `[]` alone is an
  # empty array: text, an empty array, and a division of another class are
  # no places.
  def test_an_operator_is_spelled_only_where_the_template_calls_it
    compile
    status, lines, = tydy("refs", "Shelf#/", "--templates", @compiled, fixture: "views")

    assert_equal 1, status
    assert_equal [["lib/shelf.rb", 16, "def"], ["sig/shelf.rbs", 5, "signature"], ["views/shelves/label.html.erb", 3, "template call"]],
      kind(lines, "reference").map { [_1["path"], _1["line"], _1["kind"]] }
    assert_equal [""], kind(lines, "blocker").map { _1["path"] }
    assert_equal 2, kind(lines, "result").first["elsewhere"]
  end

end
