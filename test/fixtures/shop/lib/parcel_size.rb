class ParcelSize
  def old_area(w, h) = area(w, h)
  def area(w, h) = w * h

  def front(w, h)
    old_area(w, h)
  end

  def side(w, h)
    old_area(w, h)
  end
end

class EnvelopeSize
  def old_area(w, h) = w + h
  def front(w, h) = old_area(w, h)
end
