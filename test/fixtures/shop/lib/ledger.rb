# frozen_string_literal: true

require_relative "ledger/entry"

# A class in a file of its name, as an autoloader finds it.
class Ledger
  def enter(amount)
    Entry.new(amount)
  end
end
