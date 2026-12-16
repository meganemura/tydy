# A method that a test replaces with a Mocha double, on a typed subject,
# on every instance of its class, on a subject that may be another class,
# on an untyped one, and through a hash of names.
class Lamp
  def glow
    1
  end

  def self.make
    new
  end
end

class Torch
  def glow
    2
  end
end

class LampTest
  def doubles(lamp, lit)
    lamp.stubs(:glow)
    lamp.expects(:glow)
    Lamp.any_instance.stubs(:glow)
    lit.stubs(:glow)
    Lamp.stubs(:make)
  end

  def strays(either, loose, lamp, bright)
    either.stubs(:glow)
    loose.stubs(:glow)
    lamp.stubs(glow: 3)
    bright.stubs(:glow)
  end
end
