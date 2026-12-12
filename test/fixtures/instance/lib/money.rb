class Money
  def initialize(amount)
    @amount = amount
  end

  def amount
    @amount
  end

  def self.price_tag(money, unit)
    money.amount.to_s + unit
  end
end

class Label
  def self.price_tag(text, unit)
    text + unit
  end
end

class Receipt
  def price(money, unit)
    Money.price_tag(money, unit)
  end

  def label
    Label.price_tag("tea", " bag")
  end
end
