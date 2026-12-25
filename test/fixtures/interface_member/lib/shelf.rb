module Shelved
  def place
    "shelf of " + label
  end
end

class Book
  include Shelved

  def label
    "book"
  end

  def lend
    label + " from " + place
  end
end

class Desk
  def show(book)
    book.place + book.label
  end

  def by_name(book)
    book.send(:lend)
  end
end
