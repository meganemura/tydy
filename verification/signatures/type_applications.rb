# frozen_string_literal: true

# Observe the arguments returned by Steep independently of the editor.
require "steep"
require_relative "../support/direct_shop"

module TypeApplications
  module_function

  def observe_all(dir)
    applications = []
    method = Steep::AST::Node::TypeApplication.instance_method(:types)
    probe = TracePoint.new(:return) do |event|
      result = event.return_value
      raise "unresolved type application" unless result.is_a?(Array)
      loc = event.self.location
      applications << [loc.buffer.name.to_s, loc.start_pos, result.map { _1.value.to_s }]
    end
    probe.enable(target: method) { Tydy::SteepCalls.check(dir.to_s) }
    applications.uniq.map(&:last)
  end

  def observe(dir)
    values = observe_all(dir)
    raise "expected one resolved type application" unless values.one?
    values.first
  end
end
