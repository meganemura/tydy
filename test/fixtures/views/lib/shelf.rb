# frozen_string_literal: true

class Shelf
  def total
    3
  end

  def weight
    2
  end

  def label
    "shelf"
  end

  def /(parts)
    total / parts
  end
end

class Crate
  def weight
    1
  end
end

class Counter
  def initialize(shelf)
    @shelf = shelf
  end

  def summary
    "#{@shelf.total} items"
  end
end
