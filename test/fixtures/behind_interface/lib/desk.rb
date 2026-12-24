class Order
  attr_reader :total

  def initialize(total)
    @total = total
  end

  def receipt
    "order"
  end
end

class Refund
  def total
    -5
  end

  def receipt
    "refund"
  end
end

class Shelf
  def total
    12
  end
end

class Printer
  def print(paper)
    "#{paper.receipt}: #{paper.total}"
  end

  def reprint(paper)
    "#{paper.receipt}: #{paper&.total}"
  end

  def count(shelf)
    shelf.total
  end
end
