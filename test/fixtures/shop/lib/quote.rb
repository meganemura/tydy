# One expression reaches the same readers as the helper, another reaches
# different readers, and the third advances an enumerator twice.
class Quote
  def amount(row)
    row.price * row.qty
  end

  def estimate(row)
    row.price * row.qty
  end

  def consume(rows)
    rows.next.price * rows.next.qty
  end

  private

  def line_total(item)
    item.price * item.qty
  end
end

QuoteRow = Data.define(:price, :qty)
EstimateRow = Data.define(:price, :qty)

class Display
  def size(w, h)
    Size.new(w, h)
  end

  Size = Data.define(:width, :height)
end
