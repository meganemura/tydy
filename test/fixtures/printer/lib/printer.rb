# frozen_string_literal: true

# A library that calls an optional hook on the objects it prints.
module Printer
  def self.label(object)
    object.respond_to?(:shout) ? object.shout("label") : object.to_s
  end
end
