class Shelf
  def owner
    Owner.new if rand > 0.5
  end

  def crate
    Crate.new if rand > 0.5
  end
end

class Owner
  def label
    "owner"
  end
end

class Crate
end

class Badge
  def label
    "badge"
  end
end

class Window
  def show(shelf)
    shelf.owner.label
  end
end
