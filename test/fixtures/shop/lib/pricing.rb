class Pricing
  # @rbs currency: Symbol
  #: (Integer, Symbol) -> [Integer, Symbol]
  def charge(amount, currency)
    [amount, currency]
  end

  def prices
    [charge(1, :jpy), charge(2, :jpy)]
  end
end

class Fee
  def charge(amount, currency)
    [amount, currency]
  end

  def fee
    charge(1, :usd)
  end
end
