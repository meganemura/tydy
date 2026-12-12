# Tags are printed with the space around their labels trimmed.
class PriceTag
  def print_label(label)
    text = label.strip #: String
    text.upcase
  end
end
