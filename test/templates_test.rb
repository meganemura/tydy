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

  # A key with no value calls the method, and the reader of the hash asks for
  # the key as it was.
  def test_a_key_with_no_value_in_a_template_keeps_its_name
    page = File.join(copy("views"), "views/shelves/show.html.erb")
    File.write(page, "#{File.read(page)}<p><%= { summary: }.fetch(:summary) %></p>\n<p><%= format(\"%<summary>s\", summary:) %></p>\n")
    compile
    status, lines, = tydy("rename", "Counter#summary", "caption", "--templates", @compiled, "--write", "--compile", compile_command, fixture: "views")

    assert_equal 0, status, lines.inspect
    assert file("views/shelves/show.html.erb").end_with?("<p><%= caption %></p>\n<p><%= { summary: caption }.fetch(:summary) %></p>\n<p><%= format(\"%<summary>s\", summary: caption) %></p>\n"), file("views/shelves/show.html.erb")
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

  def test_a_helper_can_supply_a_bare_argument_when_a_render_omits_the_local
    root = copy("views")
    path = "views/shelves/_count.html.erb"
    File.write(File.join(root, path), "<%= display(total) %>\n")
    File.write(File.join(root, "views/shelves/mixed.html.erb"), <<~ERB)
      <%= render "shelves/count", total: 3 %>
      <%= render "shelves/count" %>
    ERB
    ruby = "module GreetingHelper\n  def total = 7\nend\n"
    File.write(File.join(root, "lib/greeting.rb"), ruby)
    compile
    view = File.read(File.join(@compiled, "#{path}.rb"))[/class (View\d+)/, 1]
    File.write(File.join(root, "sig/greeting.rbs"), <<~RBS)
      module GreetingHelper
        def total: () -> Integer
      end
      class #{view}
        include GreetingHelper
      end
    RBS
    status, rows, = tydy("rename", "GreetingHelper#total", "amount", "--templates", @compiled, "--write", "--compile", compile_command, fixture: "views")
    assert_equal 1, status, rows.inspect
    assert_includes kind(rows, "blocker").map { _1["path"] }, path
    assert_equal ruby, file("lib/greeting.rb")
  end

  def rename_nested_field(text)
    path = "views/shelves/summary.json.jbuilder"
    File.write(File.join(copy("views"), path), text)
    File.write(File.join(@copy, "sig/field.rbs"), "class Crate\n  def total: (Integer) -> String\nend\n")
    compile
    yield File.join(@compiled, "#{path}.rb") if block_given?
    status, rows, = tydy("rename", "Shelf#total", "amount", "--templates", @compiled, "--write", "--compile", compile_command, fixture: "views")
    [status, rows, file(path)]
  end

  def test_a_jbuilder_field_and_its_argument_have_the_same_name
    status, rows, text = rename_nested_field("# payload\n  @crate.total @shelf.total\nnil;\n")
    assert_equal 0, status, rows.inspect
    assert_equal "# payload\n  @crate.total @shelf.amount\nnil;\n", text
  end

  # The folder says what a value with no type stands on, and the place of the
  # value in both trees says which of the two it is.
  def rename_untyped_value(text, listed: true)
    FileUtils.rm_rf(@copy) if @copy
    @copy = nil
    path = "views/shelves/summary.json.jbuilder"
    File.write(File.join(copy("views"), path), text)
    File.write(File.join(@copy, "sig/field.rbs"), "class Crate\n  def total: (Integer) -> String\nend\n")
    script = File.join(@compiled, "..", "#{File.basename(@compiled)}-place.rb")
    File.write(script, <<~'RUBY')
      require "digest"
      require "json"
      *compiler, folder, path, listed = ARGV
      system(*compiler, folder, exception: true)
      calls = %w[total amount].to_h do |name|
        places = File.readlines(File.join(folder, "#{path}.rb")).each_with_index.filter_map { |line, i| [i + 1, line.index("loose.#{name}")] if line.include?("loose.#{name}") }
        [name, { "#{path}.rb" => places }]
      end
      within = listed == "true" ? [{ classes: ["::Shelf"], assumes: "the folder says so", calls: calls }] : []
      read = Dir.glob("**/*.rb").to_h { [_1, Digest::SHA256.file(_1).hexdigest] }
      manifest = File.join(folder, "templates.json")
      File.write(manifest, JSON.generate(JSON.parse(File.read(manifest)).merge("apart" => { read: read, rows: [], within: within })))
    RUBY
    command = [RbConfig.ruby, script, RbConfig.ruby, "-I", LIB, COMPILER, ".", @compiled, path, listed.to_s]
    system(*command, chdir: @copy, exception: true)
    status, rows, err = tydy("rename", "Shelf#total", "amount", "--templates", @compiled, "--write", "--compile", command.join(" "), fixture: "views")
    [status, file(path), [rows, err].inspect]
  ensure
    FileUtils.rm_f(script) if script
  end

  def test_a_jbuilder_field_takes_a_value_that_the_folder_places
    source = "loose = params\n@crate.total loose.total\nnil;\n"
    status, text, said = rename_untyped_value(source)
    assert_equal 0, status, said
    assert_equal source.sub("loose.total", "loose.amount"), text
    status, text, said = rename_untyped_value(source, listed: false)
    assert_equal 1, status, said
    assert_equal source, text
    apart = "loose = params\n@crate.total(1); loose.total\nnil;\n"
    status, text, said = rename_untyped_value(apart)
    assert_equal 1, status, said
    assert_includes said, "does not say which is which"
    assert_equal apart, text
  end

  def test_separate_calls_on_one_jbuilder_line_are_still_ambiguous
    source = "# payload\n@crate.total(1); @shelf.total\nnil;\n"
    status, rows, text = rename_nested_field(source)
    assert_equal 1, status, rows.inspect
    assert_equal source, text
  end

  def test_a_shifted_compiled_line_keeps_the_refusal
    source = "# payload\n@crate.total @shelf.total\nnil;\n"
    status, rows, text = rename_nested_field(source) do |path|
      File.write(path, File.read(path).sub("@crate.total", " @crate.total"))
    end
    assert_equal 1, status, rows.inspect
    assert_equal source, text
  end

  def rename_with_count_partial(expression, partial: "_count.html.erb", view_base: "", project_only: false)
    path = "views/shelves/#{partial}"
    text = partial.end_with?(".jbuilder") ? "#{expression}\n" : "<%= #{expression} %>\n"
    File.write(File.join(copy("views"), path), text)
    compile
    generated = File.read(File.join(@compiled, "#{path}.rb")).lines.first
    view = generated[/class (View\d+)/, 1]
    File.write(File.join(@copy, "sig/view.rbs"), "class #{view}#{view_base}\nend\n")
    if project_only
      Dir.mktmpdir { |dir| FileUtils.mv(File.join(@compiled, "sig"), dir) }
      unless view_base.empty?
        File.write(File.join(@copy, "sig/base.rbs"), "module ActionView\n  class Base\n  end\nend\n")
      end
      calls = File.join(@compiled, "calls.json")
      File.write(calls, JSON.generate(JSON.parse(File.read(calls)).except("targets")))
    end
    assert_includes generated, "total = local_assigns[:total]; "
    assert_equal 1, generated.scan(expression.lines.first.chomp).size
    status, rows, = tydy("rename", "Shelf#total", "amount", "--templates", @compiled, "--write", "--compile", compile_command, fixture: "views")
    assert_equal text, file(path)
    [status, rows, path]
  end

  def test_the_project_can_declare_the_view_base_without_generated_signatures
    status, rows, = rename_with_count_partial("display(total)", project_only: true, view_base: " < ::ActionView::Base")
    assert_equal 0, status, rows.inspect
  end

  def test_an_empty_project_view_alone_cannot_prove_the_ancestry
    status, rows, path = rename_with_count_partial("display(total)", project_only: true)
    assert_equal 1, status, rows.inspect
    assert_includes kind(rows, "blocker").map { _1["path"] }, path
  end

  def test_a_view_can_inherit_the_method_only_in_the_generated_signatures
    status, rows, path = rename_with_count_partial("display(total)", partial: "_inherited_count.html.erb")
    assert_equal 1, status, rows.inspect
    assert_includes kind(rows, "blocker").map { _1["path"] }, path
  end

  def test_a_view_can_inherit_the_method_when_a_render_omits_the_local
    status, rows, path = rename_with_count_partial("display(total)", view_base: " < Shelf")
    assert_equal 1, status, rows.inspect
    assert_includes kind(rows, "blocker").map { _1["path"] }, path
  end

  def test_a_compiler_local_in_a_jbuilder_argument_is_left
    status, rows, path = rename_with_count_partial("display(total)", partial: "_count.json.jbuilder")
    assert_equal 0, status, rows.inspect
    assert_equal "written", kind(rows, "result").first["verdict"]
    refute kind(rows, "edit").any? { _1["path"] == path }
  end

  def test_a_compiler_local_binding_and_one_argument_read_are_not_calls
    status, rows, path = rename_with_count_partial("display(total)")
    assert_equal 0, status, rows.inspect
    assert_equal "written", kind(rows, "result").first["verdict"]
    refute kind(rows, "edit").any? { _1["path"] == path }
    assert_includes file("lib/shelf.rb"), "def amount"
  end

  # The local that the first line binds is read on the second.
  def rename_with_a_later_local(target: "Shelf#total", view_body: "")
    path = "views/shelves/_later.html.erb"
    File.write(File.join(copy("views"), path), "<p>Here</p>\n<%= display(total) if total %>\n")
    compile
    view = File.read(File.join(@compiled, "#{path}.rb"))[/class (View\d+)/, 1]
    File.write(File.join(@copy, "sig/view.rbs"), "class #{view}#{view_body}\nend\n")
    yield if block_given?
    status, rows, = tydy("rename", target, "amount", "--templates", @compiled, "--write", "--compile", compile_command, fixture: "views")
    [status, kind(rows, "blocker").map { [_1["path"], _1["line"]] }, [path, 2], rows]
  end

  def test_a_local_on_a_later_line_is_left
    status, blocked, _, rows = rename_with_a_later_local
    assert_equal [0, []], [status, blocked], rows.inspect
    assert_includes file("lib/shelf.rb"), "def amount"
  end

  def test_a_local_on_a_later_line_can_stand_for_a_method_of_the_view
    status, blocked, place, = rename_with_a_later_local(view_body: " < Shelf")
    assert_equal 1, status
    assert_includes blocked, place
  end

  def test_a_local_on_a_later_line_can_stand_for_another_method_of_the_view
    status, blocked, place, = rename_with_a_later_local(view_body: "\n  def total: () -> Integer")
    assert_equal 1, status
    assert_includes blocked, place
  end

  def test_a_local_on_a_later_line_can_stand_for_a_helper
    status, blocked, place, = rename_with_a_later_local(target: "CountHelper#total") do
      File.write(File.join(@copy, "lib/count.rb"), "module CountHelper\n  def total = 7\nend\n")
      File.write(File.join(@copy, "sig/count.rbs"), "module CountHelper\n  def total: () -> Integer\nend\n")
    end
    assert_equal 1, status
    assert_includes blocked, place
  end

  def test_a_local_on_a_later_line_can_stand_for_a_forwarded_method
    path = "views/shelves/_later_forwarded.html.erb"
    File.write(File.join(copy("views"), path), "<p>Here</p>\n<%= display(summary) if summary %>\n")
    compile
    status, rows, = tydy("rename", "Counter#summary", "caption", "--templates", @compiled, "--write", "--compile", compile_command, fixture: "views")
    assert_equal 1, status
    assert_includes kind(rows, "blocker").map { [_1["path"], _1["line"]] }, [path, 2]
  end

  def test_a_compiler_local_can_contribute_to_a_dynamic_method_name
    status, rows, path = rename_with_count_partial("@shelf.public_send(('to' + 'tal') * total)")
    assert_equal 1, status
    assert_includes kind(rows, "blocker").map { _1["path"] }, path
  end

  def test_a_jbuilder_local_can_contribute_to_a_method_lookup
    status, rows, path = rename_with_count_partial("@shelf.method(('to' + 'tal') * total).call", partial: "_count.json.jbuilder")
    assert_equal 1, status
    assert_includes kind(rows, "blocker").map { _1["path"] }, path
  end

  def test_a_jbuilder_local_can_build_a_symbol_proc
    status, rows, path = rename_with_count_partial("(('to' + 'tal') * total).to_sym.to_proc.call(@shelf)", partial: "_count.json.jbuilder")
    assert_equal 1, status
    assert_includes kind(rows, "blocker").map { _1["path"] }, path
  end

  def test_a_local_read_cannot_hide_method_enumeration_on_a_later_line
    expression = "display(total)\n@shelf.public_methods.include?(('to' + 'tal').to_sym)"
    status, rows, path = rename_with_count_partial(expression, partial: "_count.json.jbuilder")
    assert_equal 1, status
    assert_includes kind(rows, "blocker").map { _1["path"] }, path
  end

  def test_a_local_and_a_forwarded_helper_can_share_a_name
    path = "views/shelves/_forwarded.html.erb"
    File.write(File.join(copy("views"), path), "<%= display(summary) %>\n")
    compile
    status, rows, = tydy("rename", "Counter#summary", "caption", "--templates", @compiled, "--write", "--compile", compile_command, fixture: "views")
    assert_equal 1, status
    assert_includes kind(rows, "blocker").map { _1["path"] }, path
  end

  def test_a_compiler_local_cannot_hide_a_call_on_an_explicit_receiver
    status, rows, path = rename_with_count_partial("display(@shelf.total)")
    assert_equal 1, status, rows.inspect
    assert_equal [[path, 1]], kind(rows, "blocker").map { [_1["path"], _1["line"]] }
    assert_equal original("lib/shelf.rb", fixture: "views"), file("lib/shelf.rb")
  end

  def test_a_compiler_local_does_not_explain_an_extra_read
    status, rows, path = rename_with_count_partial("display(total)", partial: "_extra_count.html.erb")
    assert_equal 1, status, rows.inspect
    assert_equal [[path, 1]], kind(rows, "blocker").map { [_1["path"], _1["line"]] }
    assert_equal original("lib/shelf.rb", fixture: "views"), file("lib/shelf.rb")
  end
end
