class Pen
  def label = "pen"
  def cap = Cap.new
end

class Quill < Pen
end

class Cap
  def label = "cap"
end

class Cup
  def label = "cup"
  def cap = Cup.new
end

class Desk
  def pick(list)
  end
end
