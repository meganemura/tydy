# A mailer of a tea house. Action Mailer answers a call of an action on
# the class from its method_missing; the signature says which class
# methods those are.
class Notifier
  def welcome(name)
    greeting(name)
  end

  def receipt(total)
    "Total #{total}"
  end

  private

  def greeting(name)
    "Welcome, #{name}"
  end
end

class Counter
  def open(name)
    Notifier.welcome(name)
  end

  def close
    Notifier.receipt(3)
  end
end
