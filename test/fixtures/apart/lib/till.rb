class Till
  def close(order)
    order.update
  end

  def twice(order)
    order.update.update
  end
end
