# frozen_string_literal: true

require "test_helper"
require "rbconfig"

# A router calls an action by its name, and Rails renders the template of
# the action's name. Neither is a call in the project's Ruby, so a rename
# of an action goes through only where the compiled routes show the
# router's calls and the route spells the name.
class RoutesTest < Minitest::Test
  include FixtureProject

  COMPILER = File.expand_path("support/compile_routes.rb", __dir__)
  LIB = File.expand_path("../lib", __dir__)

  def setup
    @compiled = Dir.mktmpdir("tydy-routes")
  end

  def teardown
    super
    FileUtils.rm_rf(@compiled)
  end

  def compile_command
    [RbConfig.ruby, "-I", LIB, COMPILER, ".", @compiled].join(" ")
  end

  def compile
    system(RbConfig.ruby, "-I", LIB, COMPILER, ".", @compiled, chdir: copy("routes"), exception: true)
  end

  def blockers(lines)
    kind(lines, "blocker").map { [_1["path"], _1["line"], _1["reason"]] }
  end

  def test_without_compiled_routes_a_resources_action_is_refused
    status, lines, = tydy("rename", "PostsController#edit", "change", fixture: "routes")

    assert_equal 1, status
    assert_equal [["config/routes.rb", 2, "a resources route may reach edit without spelling it, and tydy does not read routes"]], blockers(lines)
  end

  def test_without_compiled_routes_another_controllers_resources_does_not_block
    status, lines, = tydy("rename", "CommentsController#show", "reveal", fixture: "routes")

    assert_equal 1, status
    assert_equal [2, 8, 8], blockers(lines).map { _1[1] }
    refute_includes blockers(lines), ["config/routes.rb", 2, "a resources route may reach show without spelling it, and tydy does not read routes"]
  end

  def test_without_compiled_routes_the_default_template_blocks
    _, lines, = tydy("rename", "PostsController#index", "listing", fixture: "routes")

    assert_includes blockers(lines), ["views/posts/index.html.erb", 1, "Rails renders this template by default for index, so its file name follows the action's name"]
  end

  def test_a_route_that_reaches_the_action_unspelled_or_by_its_resource_name_refuses
    compile
    status, lines, = tydy("rename", "PostsController#show", "reveal", "--templates", @compiled, fixture: "routes")

    assert_equal 1, status
    assert_equal [["config/routes.rb", 2, "resources on line 2 reaches show by its conventional name"]], blockers(lines)
  end

  def test_a_route_of_another_controller_is_left
    compile
    status, lines, = tydy("rename", "PostsController#edit", "change", "--templates", @compiled, fixture: "routes")

    assert_equal 0, status, lines.inspect
    assert_equal "renamable", kind(lines, "result").first["verdict"]
  end

  def test_the_default_template_refuses
    compile
    _, lines, = tydy("rename", "PostsController#index", "listing", "--templates", @compiled, fixture: "routes")

    assert_includes blockers(lines), ["views/posts/index.html.erb", 1, "Rails renders this template by default for index, so its file name follows the action's name"]
  end

  def test_renames_a_spelled_route_and_keeps_its_path
    compile
    status, lines, = tydy("rename", "PostsController#retry", "redo", "--templates", @compiled, "--write", "--compile", compile_command, fixture: "routes")

    assert_equal 0, status, lines.inspect
    assert_equal "written", kind(lines, "result").first["verdict"]
    assert_includes file("config/routes.rb"), "      post :retry, action: :redo\n"
  end

  def test_renames_the_action_of_a_to_string
    compile
    status, lines, = tydy("rename", "PostsController#archive", "stash", "--templates", @compiled, "--write", "--compile", compile_command, fixture: "routes")

    assert_equal 0, status, lines.inspect
    assert_includes file("config/routes.rb"), %(  get "old", to: "posts#stash"\n)
  end

  def test_the_name_of_a_routes_helper_is_no_spelling_of_the_action
    routes = File.join(copy("routes"), "config/routes.rb")
    File.write(routes, File.read(routes).sub(%(to: "posts#archive"), %(to: "posts#archive", :as => "archive")).sub("post :retry", "post :retry, as: :retry"))
    compile
    status, lines, = tydy("rename", "PostsController#archive", "stash", "--templates", @compiled, "--write", "--compile", compile_command, fixture: "routes")

    assert_equal 0, status, lines.inspect
    assert_includes file("config/routes.rb"), %(  get "old", to: "posts#stash", :as => "archive"\n)

    compile
    status, lines, = tydy("rename", "PostsController#retry", "redo", "--templates", @compiled, "--write", "--compile", compile_command, fixture: "routes")

    assert_equal 0, status, lines.inspect
    assert_includes file("config/routes.rb"), "      post :retry, action: :redo, as: :retry\n"
  end

  def test_a_route_write_needs_a_command_that_compiles_it_again
    compile
    status, lines, = tydy("rename", "PostsController#retry", "redo", "--templates", @compiled, "--write", fixture: "routes")

    assert_equal 1, status
    assert_equal [["config/routes.rb", 4, "the write changes a route, and no command compiles the routes after it"]], blockers(lines)
    assert_equal original("config/routes.rb", fixture: "routes"), file("config/routes.rb")
  end

  def test_an_unsettled_route_refuses_for_its_controllers
    File.write(File.join(copy("routes"), "unsettled.json"), JSON.generate([{ reason: "the action is a :action segment", controllers: ["::PostsController"], path: "config/routes.rb", line: 7 }]))
    compile
    status, lines, = tydy("rename", "PostsController#edit", "change", "--templates", @compiled, fixture: "routes")

    assert_equal 1, status
    assert_equal [["config/routes.rb", 7, "a route may reach edit by name: the action is a :action segment"]], blockers(lines)
  end

  def test_a_routes_file_that_was_not_compiled_refuses
    compile
    manifest = JSON.parse(File.read(File.join(@compiled, "templates.json")))
    manifest["routes"] = [{ "path" => "config/routes.rb", "reason" => "it draws from a gem" }]
    File.write(File.join(@compiled, "templates.json"), JSON.generate(manifest))
    status, lines, = tydy("rename", "PostsController#edit", "change", "--templates", @compiled, fixture: "routes")

    assert_equal 1, status
    assert_equal [["config/routes.rb", 1, "a route of this file may reach edit, and it was not compiled: it draws from a gem"]], blockers(lines)
  end
end
