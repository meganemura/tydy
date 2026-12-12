class Price
  def quote(amount, express)
    express ? amount + 5 : amount
  end

  def rates(amount, fast)
    [quote(amount, true), quote(amount, false), quote(amount, fast)]
  end
end

class Label
  def quote(amount, marked)
    marked ? amount.to_s : "sale"
  end

  def sample
    quote(8, false)
  end
end

class Desk
  def estimate(item)
    item.quote(8, true)
  end
end
