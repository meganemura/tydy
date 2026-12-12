class Parcel
  attr_reader :width, :height

  def initialize(width, height)
    @width = width
    @height = height
  end
end

class Shipping
  def quote(parcel)
    area(parcel.width, parcel.height)
  end

  def preview(box)
    area(box.width, box.height)
  end

  private

  def area(w, h)
    w * h
  end
end

class Map
  def area(size) = size
  def preview = area(5)
end
