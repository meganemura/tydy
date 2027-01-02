# A method named by a literal: by an alias, and by send and its kin on a
# typed receiver, on an untyped one, and on a receiver that may also be
# another class with a method of the same name.
class Crate
  def weight
    1
  end

  def tare
    0
  end

  alias heft weight
end

class Barrel
  def tare
    2
  end
end

class Dock
  def load(crate)
    [crate.send(:weight), crate.public_send(:weight), crate.__send__(:weight), crate.method(:weight).call]
  end

  def stray(either, loose)
    [either.send(:tare),
     loose.send(:tare)]
  end
end
