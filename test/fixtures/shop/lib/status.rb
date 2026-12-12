# The default covers symbols that have no explicit price.
class Status
  def price(status)
    case status
    when :paid, :void then 1
    else nil
    end
  end

  def count(status)
    return 2 if status == :open
    case status
    when :paid then 1
    else nil
    end
  end
end
