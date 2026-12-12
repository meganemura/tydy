class Invoice
  def pay(amount:)
    amount
  end

  def settle(total, tax, memo, other)
    fee = 5
    return 0 unless tax
    pay(amount: 0)
  end
end
