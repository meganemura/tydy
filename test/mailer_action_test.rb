# frozen_string_literal: true

require_relative "test_helper"

# Action Mailer answers `Notifier.welcome(...)` from its method_missing by
# running the action `Notifier#welcome`, and Rails renders the action's
# template by its name. Where the signature says so with
# `%a{mailer_action: ...}`, the class-level method is renamed with the
# action and the action's views move with it; whatever else finds them by
# the name stops the rename.
class MailerActionTest < Minitest::Test
  include FixtureProject

  FIXTURE = "mailer_action"
  RUBY = "lib/notifier.rb"
  SIG = "sig/notifier.rbs"
  VIEWS = %w[app/views/notifier/welcome.html.erb app/views/notifier/welcome.text.erb].freeze

  PREVIEW = "examples/preview.rb"
  CONTROLLER = <<~RUBY
    class PreviewController < ActionController::Base
    end
    PreviewController.view_paths = [File.expand_path("examples/preview/views")]
    puts PreviewController.view_paths
    PreviewController.new
  RUBY
  CHOOSER = "#{PREVIEW} chooses a template or a view path by name, which tydy does not follow"

  def test_the_own_view_paths_of_a_separate_controller
    edit(PREVIEW) { CONTROLLER }
    FileUtils.mkdir_p(File.join(@copy, "examples/preview/views"))
    status, lines, = tydy("rename", "Notifier#welcome", "greet_guest", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_equal CONTROLLER, file(PREVIEW)
    assert_includes file(RUBY), "    Notifier.greet_guest(name)\n"
    assert_equal ["app/views/notifier/greet_guest.html.erb", "app/views/notifier/greet_guest.text.erb"], views
  end

  def test_a_preview_can_render_a_literal_partial_from_its_own_folder
    preview = CONTROLLER + "view = PreviewController.new.view_context\nview.render(\"card\", note: 1)\n"
    edit(PREVIEW) { preview }
    edit("examples/preview/views/_card.html.erb") { "<%= note %>" }
    status, lines, = tydy("rename", "Notifier#welcome", "greet_guest", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_equal preview, file(PREVIEW)
    assert_equal "<%= note %>", file("examples/preview/views/_card.html.erb")
  end

  def test_a_preview_that_can_choose_a_template_still_stops_the_move
    edit(PREVIEW) { CONTROLLER }
    FileUtils.mkdir_p(File.join(@copy, "examples/preview/views"))
    [
      "view.render(template: selected)",
      "view.render(file: path)",
      'view.render("welcome", note: 1)',
      'view.render("greet_guest", note: 1)',
      'view.render("card", **options)',
      'view.render("card", layout: selected)',
      'view.render_to_string(template: selected)',
      "view.render(name)"
    ].each do |call|
      edit(PREVIEW) { CONTROLLER + "view = PreviewController.new.view_context\n#{call}\n" }
      assert_refused("Notifier#welcome", CHOOSER)
    end
  end

  def test_a_binstub_loads_the_executable_of_a_published_gem
    edit(PREVIEW) { CONTROLLER }
    FileUtils.mkdir_p(File.join(@copy, "examples/preview/views"))
    edit("bin/pack") { "#!/usr/bin/env ruby\nload Gem.bin_path(\"rake\", \"rake\")\n" }
    edit("bin/bundle") { "#!/usr/bin/env ruby\nload Gem.bin_path(\"bundler\", \"bundle\")\n" }
    edit("Gemfile.lock") { "GEM\n  remote: https://rubygems.org/\n  specs:\n    rake (13.3.0)\n\nBUNDLED WITH\n   4.0.13\n" }
    status, rows, = tydy("rename", "Notifier#welcome", "greet_guest", "--write", fixture: FIXTURE)
    assert_equal 0, status, rows.inspect
    assert_equal 2, kind(rows, "move").size
  end

  def test_the_executable_must_be_named_and_outside_the_application
    edit(PREVIEW) { CONTROLLER }
    FileUtils.mkdir_p(File.join(@copy, "examples/preview/views"))
    line = 'load Gem.bin_path("rake", "rake")'
    text = "#!/usr/bin/env ruby\n#{line}\n"
    edit("bin/pack") { text }
    edit("Gemfile.lock") { "PATH\n  remote: .\n  specs:\n    rake (13.3.0)\n" }
    assert_refused("Notifier#welcome", CHOOSER)
    edit("Gemfile.lock") { "GEM\n  remote: https://rubygems.org/\n  specs:\n    rake (13.3.0)\n" }
    [
      text.sub("Gem.", "other."),
      text.sub('"rake")', 'script)'),
      text.sub('"rake")', '"../preview.rb")'),
      text + "load file\n",
      text.sub(line, "Gem.define_singleton_method(:bin_path) { 'another' }\n#{line}"),
      text.sub(line, "class Gem; end\n#{line}"),
      text.sub(line, "def Gem.bin_path(*) = 'another'\n#{line}")
    ].each do |source|
      edit("bin/pack") { source }
      assert_refused("Notifier#welcome", CHOOSER)
    end
  end

  def test_the_setter_needs_a_known_controller_and_a_separate_directory
    edit(PREVIEW) { CONTROLLER }
    FileUtils.mkdir_p(File.join(@copy, "examples/preview/views"))
    [
      CONTROLLER.sub("ActionController", "ActionMailer"),
      CONTROLLER.sub("PreviewController.view_paths =", "Notifier.view_paths ="),
      CONTROLLER.sub("PreviewController.view_paths =", "owner.view_paths ="),
      CONTROLLER.sub("examples/preview/views", "app/views"),
      CONTROLLER.sub("examples/preview/views", "examples/../app/views"),
      CONTROLLER.sub('File.expand_path("examples/preview/views")', "folder"),
      CONTROLLER.sub("end", "  def self.view_paths=(paths); other(paths); end\nend"),
      CONTROLLER + "Mailer = PreviewController\n",
      CONTROLLER + "configure(template_name: name)\n",
      CONTROLLER + "Notifier.welcome('Sam')\n",
      CONTROLLER + "class PreviewController; extend Paths; end\n"
    ].each do |source|
      edit(PREVIEW) { source }
      assert_refused("Notifier#welcome", CHOOSER)
    end
  end

  def test_the_controller_example_can_run_with_the_application
    edit(PREVIEW) { CONTROLLER }
    FileUtils.mkdir_p(File.join(@copy, "examples/preview/views"))
    ['require "examples/preview"', 'load "examples/preview.rb"', "load file", "class PreviewController; end"].each do |link|
      edit("setup.rb") { link }
      assert_refused("Notifier#welcome", CHOOSER)
    end
  end

  def test_a_subdirectory_can_link_back_to_a_mailer
    edit(PREVIEW) { CONTROLLER }
    FileUtils.mkdir_p(File.join(@copy, "examples/preview/views"))
    File.symlink("../../../app/views/notifier", File.join(@copy, "examples/preview/views/notifier"))
    assert_refused("Notifier#welcome", CHOOSER)
  end

  def test_the_preview_directory_may_be_a_link_to_the_views
    edit(PREVIEW) { CONTROLLER }
    FileUtils.mkdir_p(File.join(@copy, "examples/preview"))
    File.symlink("../../app/views", File.join(@copy, "examples/preview/views"))
    assert_refused("Notifier#welcome", CHOOSER)
  end

  def test_the_action_its_class_level_calls_and_its_views_are_renamed_together
    status, lines, = tydy("rename", "Notifier#welcome", "greet_guest", "--write", fixture: FIXTURE)

    assert_equal 0, status, lines.inspect
    assert_includes file(RUBY), "  def greet_guest(name)\n"
    assert_includes file(RUBY), "    Notifier.greet_guest(name)\n"
    assert_includes file(SIG), "  def self.greet_guest: (String name) -> String\n"
    assert_includes file(SIG), "  def greet_guest: (String name) -> String\n"
    assert_equal [{ "from" => VIEWS[0], "to" => "app/views/notifier/greet_guest.html.erb" },
                  { "from" => VIEWS[1], "to" => "app/views/notifier/greet_guest.text.erb" }], kind(lines, "move")
    assert_equal ["app/views/notifier/greet_guest.html.erb", "app/views/notifier/greet_guest.text.erb"], views
    assert_equal ["::Notifier#welcome", "::Notifier.welcome"], kind(lines, "result").first["family"]
  end

  def test_an_action_with_no_template_moves_nothing
    status, lines, = tydy("rename", "Notifier#receipt", "bill", "--write", fixture: FIXTURE)

    assert_equal 0, status, lines.inspect
    assert_includes file(RUBY), "    Notifier.bill(3)\n"
    assert_empty kind(lines, "move")
    assert_equal VIEWS, views
  end

  def test_a_private_helper_is_no_action_and_moves_nothing
    status, lines, = tydy("rename", "Notifier#greeting", "salute", "--write", fixture: FIXTURE)

    assert_equal 0, status, lines.inspect
    assert_empty kind(lines, "move")
    assert_equal VIEWS, views
  end

  def test_an_unmarked_pair_keeps_the_refusal
    edit(SIG) { _1.sub("  %a{mailer_action: notifier application_mailer}\n  def self.welcome", "  def self.welcome") }
    assert_refused("Notifier#welcome", "the RBS declares ::Notifier.welcome and no def in the project makes it, so a library may pass it to the instance method")
  end

  def test_a_view_of_the_new_name_is_refused
    edit("app/views/notifier/greet_guest.text.erb") { "Hello" }
    assert_refused("Notifier#welcome", "app/views/notifier/greet_guest.text.erb already exists, and Rails would render it for the renamed action")
  end

  def test_a_template_found_through_the_parent_views_is_refused
    edit("app/views/application_mailer/receipt.text.erb") { "Total" }
    assert_refused("Notifier#receipt", "app/views/application_mailer/receipt.text.erb is the template of receipt for every mailer that inherits the application_mailer views",
                   method_name: "bill")
  end

  def test_a_locale_key_under_the_action_is_refused
    edit("config/locales/en.yml") { "en:\n  notifier:\n    welcome:\n      subject: \"Welcome\"\n" }
    assert_refused("Notifier#welcome", "config/locales/en.yml may hold keys under notifier.welcome (the mail's subject or a lazy key of its template), which Rails reads by the action's name")
  end

  def test_a_file_that_names_the_template_by_its_path_is_refused
    edit("lib/notifier.rb") { _1.sub("  def receipt(total)\n", "  def receipt(total)\n    _ = \"notifier/welcome\"\n") }
    assert_refused("Notifier#welcome", "lib/notifier.rb names the template notifier/welcome by its path")
  end

  def test_a_def_of_the_class_level_method_is_refused
    edit(RUBY) { _1.sub("  def receipt(total)\n", "  def self.welcome(name) = new.welcome(name)\n\n  def receipt(total)\n") }
    assert_refused("Notifier#welcome", "the project defines ::Notifier.welcome with a def, so Action Mailer does not answer the class-level call")
  end

  def test_the_class_level_method_alone_is_refused
    status, lines, = tydy("rename", "Notifier.welcome", "greet_guest", fixture: FIXTURE)

    assert_equal 1, status
    assert_equal ["::Notifier.welcome is the class-level call of the mailer action ::Notifier#welcome"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_an_annotation_on_a_class_with_no_such_action_is_refused
    edit(SIG) { _1.sub("  def receipt: (Integer total) -> String\n", "") }
    edit(RUBY) { _1.sub("  def receipt(total)\n    \"Total \#{total}\"\n  end\n", "").sub("    Notifier.receipt(3)\n", "    \"\"\n") }
    status, lines, = tydy("rename", "Notifier#welcome", "greet_guest", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
  end

  def test_a_mailer_that_overrides_the_action_moves_its_own_views
    edit(RUBY) { _1 + "\nclass ShopNotifier < Notifier\n  def welcome(name)\n    \"Shop: \#{name}\"\n  end\nend\n" }
    edit(SIG) { _1 + "\nclass ShopNotifier < Notifier\n  %a{mailer_action: shop_notifier notifier application_mailer}\n  def self.welcome: (String name) -> String\n\n  def welcome: (String name) -> String\nend\n" }
    edit("app/views/shop_notifier/welcome.text.erb") { "Shop" }
    status, lines, = tydy("rename", "Notifier#welcome", "greet_guest", "--write", fixture: FIXTURE)

    assert_equal 0, status, lines.inspect
    assert_includes file(SIG), "  %a{mailer_action: shop_notifier notifier application_mailer}\n  def self.greet_guest: (String name) -> String\n"
    assert_includes views, "app/views/shop_notifier/greet_guest.text.erb"
  end

  private

  def views
    Dir.glob("app/views/**/*.erb", base: @copy).sort
  end

  def edit(path)
    copy(FIXTURE)
    full = File.join(@copy, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.write(full, yield(File.exist?(full) ? File.read(full) : ""))
  end

  def assert_refused(method, reason, method_name: "greet_guest")
    before = [file(RUBY), file(SIG), views]
    status, lines, = tydy("rename", method, method_name, "--write", fixture: FIXTURE)
    assert_equal 1, status, lines.inspect
    assert_includes kind(lines, "blocker").map { _1["reason"] }, reason
    assert_equal before, [file(RUBY), file(SIG), views]
  end
end
