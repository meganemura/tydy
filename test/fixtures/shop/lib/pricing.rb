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

class Invoice
  # @rbs tax: Integer?
  #: (Integer, ?tax: Integer?) -> Integer
  def payable(yen, tax: nil)
    yen + (tax || 0)
  end

  def amounts
    [payable(100), payable(200, tax: 20)]
  end
end

class Estimate
  def payable(yen, tax: nil)
    yen
  end

  def amount
    payable(30)
  end
end
