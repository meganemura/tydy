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

  MISSING = "\nclass TagsController < ApplicationController\n%s  def index: () -> Integer\nend\n"

  # `resources :tags` names an action `show` that TagsController lacks.
  def rename_beside_tags(target, new_name, hook: "", more: "", route: "  resources :tags\n")
    root = copy("routes")
    sig = File.join(root, "sig/controllers.rbs")
    File.write(sig, File.read(sig) + format(MISSING, hook) + more)
    ruby = File.join(root, "lib/controllers.rb")
    File.write(ruby, File.read(ruby) + "\nclass TagsController < ApplicationController\n  def index = 1\nend\n")
    routes = File.join(root, "config/routes.rb")
    File.write(routes, File.read(routes).sub("draw do\n") { _1 + route })
    system(RbConfig.ruby, "-I", LIB, COMPILER, ".", @compiled, chdir: root, exception: true)
    tydy("rename", target, new_name, "--templates", @compiled, "--compile", compile_command, "--write", fixture: "routes")
  end

  def test_a_route_to_an_action_that_its_controller_lacks_is_left
    status, lines, = rename_beside_tags("PostsController#edit", "change")

    assert_equal 0, status, lines.inspect
    assert_equal "written", kind(lines, "result").first["verdict"]
  end

  UNRESOLVED = "the type checker could not resolve the call (no_method) on ::TagsController"

  def test_a_route_to_an_action_that_method_missing_may_answer_refuses
    status, lines, = rename_beside_tags("PostsController#edit", "change", hook: "  def method_missing: (Symbol) -> untyped\n")

    assert_equal [1, [["config/routes.rb", 2, UNRESOLVED]]], [status, blockers(lines)]
  end

  # Rails draws two routes for `update`, PATCH and PUT, from one name.
  def test_an_action_that_resources_draws_twice_is_refused_by_its_conventional_name
    more = "\nclass NotesController < ApplicationController\n  def update: () -> Integer\nend\n"
    _, lines, = rename_beside_tags("NotesController#update", "change", more: more, route: "  resources :notes, only: :update\n")

    assert_equal [["config/routes.rb", 2, "resources on line 2 reaches update by its conventional name"]], blockers(lines)
  end

  def test_an_action_that_a_singular_resource_draws_twice_is_refused_by_its_conventional_name
    more = "\nclass NotesController < ApplicationController\n  def update: () -> Integer\nend\n"
    _, lines, = rename_beside_tags("NotesController#update", "change", more: more, route: "  resource :note, only: :update\n")

    assert_equal [["config/routes.rb", 2, "resource on line 2 reaches update by its conventional name"]], blockers(lines)
  end

  def test_an_update_in_a_list_of_resource_actions_is_fixed
    more = "\nclass NotesController < ApplicationController\n  def update: () -> Integer\nend\n"
    _, lines, = rename_beside_tags("NotesController#update", "change", more: more, route: "  resources :notes, only: %i[show update], param: :token\n")

    assert_equal [["config/routes.rb", 2, "resources on line 2 reaches update by its conventional name"]], blockers(lines)
  end

  def test_a_resource_path_does_not_fix_an_explicit_action_on_another_controller
    more = "\nclass CardsController < ApplicationController\n  def update: () -> Integer\nend\n"
    route = "  resources :tags, only: :show, path: :update; post 'save', to: 'cards#update'\n"
    status, lines, = rename_beside_tags("CardsController#update", "change", more: more, route: route)

    assert_equal 1, status
    assert_match(/this line spells update 2 times/, blockers(lines).fetch(0).last)
  end

  def test_a_resource_and_an_explicit_route_on_the_same_line_can_reach_different_controllers
    more = %w[Notes Cards].map { "\nclass #{_1}Controller < ApplicationController\n  def update: () -> Integer\nend\n" }.join
    route = "  resources :notes, only: :update; post 'save', to: 'cards#update'\n"
    status, lines, = rename_beside_tags("CardsController#update", "change", more: more, route: route)

    assert_equal 1, status
    assert_match(/1 of them on .*CardsController#update/, blockers(lines).fetch(0).last)
  end

  LAZY = "\nmodule Rails\n  class Engine\n    class LazyRouteSet\n      module MountedHelpers\n        def method_missing: (*untyped) -> untyped\n      end\n    end\n  end\nend\n"

  # Rails mixes this one into every controller while the routes are not drawn.
  def test_a_route_to_an_action_past_the_method_missing_of_lazy_routes_is_left
    status, lines, = rename_beside_tags("PostsController#edit", "change", hook: "  include Rails::Engine::LazyRouteSet::MountedHelpers\n", more: LAZY)

    assert_equal 0, status, lines.inspect
  end

  def test_a_method_missing_of_the_project_behind_the_one_of_lazy_routes_refuses
    own = "\nclass ApplicationController\n  def method_missing: (Symbol) -> untyped\nend\n"
    status, lines, = rename_beside_tags("PostsController#edit", "change", hook: "  include Rails::Engine::LazyRouteSet::MountedHelpers\n", more: LAZY + own)
    assert_equal [1, [["config/routes.rb", 2, UNRESOLVED]]], [status, blockers(lines)]
  end

  def test_a_route_to_an_action_that_action_missing_may_answer_refuses
    status, lines, = rename_beside_tags("PostsController#edit", "change", hook: "  def action_missing: (String) -> untyped\n")

    assert_equal [1, [["config/routes.rb", 2, UNRESOLVED]]], [status, blockers(lines)]
  end

  # The controller may have the module, and its RBS leave that out.
  def test_a_route_to_a_method_that_a_module_may_give_refuses
    File.write(File.join(copy("routes"), "lib/shared.rb"), "module Shared\n  def share = 1\nend\n")
    _, lines, = rename_beside_tags("Shared#share", "give", more: "\nmodule Shared\n  def share: () -> Integer\nend\n\nclass PostsController\n  include Shared\nend\n",
      route: %(  get "tags", to: "tags#share"\n))

    assert_includes blockers(lines), ["config/routes.rb", 2, UNRESOLVED]
  end

  # An action that a concern gives is the controller's too.
  def test_a_route_to_an_action_of_a_module_that_the_controller_has_is_renamed
    File.write(File.join(copy("routes"), "lib/shared.rb"), "module Shared\n  def share = 1\nend\n")
    status, lines, = rename_beside_tags("Shared#share", "give", hook: "  include Shared\n", more: "\nmodule Shared\n  def share: () -> Integer\nend\n",
      route: %(  get "tags", to: "tags#share"\n))

    assert_equal 0, status, lines.inspect
    assert_includes file("config/routes.rb"), %(get "tags", to: "tags#give"\n)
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
