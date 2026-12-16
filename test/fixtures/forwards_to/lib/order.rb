class Order
  def self.recent(limit)
    Relation.new(limit)
  end

  # Stands for an Active Record relation, which answers the model's class
  # methods by calling them on the model.
  class Relation
    def initialize(limit)
      @limit = limit
    end
  end
end

class Report
  def latest(relation)
    relation.recent(5)
  end

  def either(source)
    source.recent(3)
  end

  def direct
    Order.recent(1)
  end
end
