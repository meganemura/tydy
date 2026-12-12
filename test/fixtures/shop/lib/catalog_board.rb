class CatalogBoard
  def heading(book) = book.title
end

class Booklet
  def title = "Teas"
  def prefixed(prefix) = prefix + title
end

class Brochure
  def title = "Gifts"
  def prefixed(prefix) = prefix + title
end

class IndexCard
  def title = 1
  def prefixed(number) = number.to_s
end
