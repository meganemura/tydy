# frozen_string_literal: true

# The desk that is open now, or nil where none is.
class Desk
  OPEN = [Desk.new]

  def self.open = OPEN.find(&:ready?)

  def ready? = true

  def refresh = self

  def label = "desk"
end
