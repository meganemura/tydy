# The second argument changes the binding read by the first.
class Tea
  def label(name)
    name
  end
end

class Ticket
  def pair(name, tea)
    tea.label(name)
  end

  def run
    name = "tea"
    change = -> { name = "jam"; Tea.new }
    pair(name, change.call)
  end
end
