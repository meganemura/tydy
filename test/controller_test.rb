# frozen_string_literal: true

require_relative "test_helper"

class ControllerTest < Minitest::Test
  include FixtureProject

  RUBY_PATH = "lib/orders.rb"
  SIG = "sig/orders.rbs"
  ARGS = ["pull-up", "OrdersController#create", "--write"].freeze

  def test_application_controller_through_an_intermediate_parent
    refused
  end

  def test_direct_parent
    tydy(fixture: "controllers")
    [RUBY_PATH, SIG].each do |path|
      File.write(File.join(@copy, path), file(path).sub("OrdersController < StoreController", "OrdersController < ApplicationController"))
    end
    refused
  end

  def test_controller_without_application_controller
    prepare("ActionController::Base")
    refused
  end

  def test_api_without_another_known_subclass
    prepare("ActionController::API", sibling: false)
    refused
  end

  def test_an_unrelated_controller_and_a_route_literal_are_allowed
    prepare("StoreRoot")
    File.write(File.join(@copy, "routes.rb"), "ACTION = :create\n")
    status, lines, = tydy(*ARGS)
    assert_equal 0, status, lines.inspect
    assert_includes file(RUBY_PATH), "class StoreController < StoreRoot\n  def create"
    assert_includes kind(lines, "assumption").last.fetch("reason"), "every subclass"
  end

  private

  def prepare(root, sibling: true)
    tydy(fixture: "controllers")
    [RUBY_PATH, SIG].each do |path|
      text = file(path).gsub("ApplicationController", root)
      text = "module ActionController\nend\n\n" + text if root.include?("::")
      text = text.sub(/class ReturnsController.*?end/m, "") unless sibling
      File.write(File.join(@copy, path), text)
    end
  end

  def refused
    tydy(fixture: "controllers")
    before = [file(RUBY_PATH), file(SIG)]
    status, lines, = tydy(*ARGS)
    assert_equal 1, status, lines.inspect
    blocker = kind(lines, "blocker").first
    assert_includes blocker.fetch("reason"), "Rails action"
    assert_includes blocker.fetch("fix"), "private helper"
    assert_empty kind(lines, "edit")
    assert_equal before, [file(RUBY_PATH), file(SIG)]
  end
end
