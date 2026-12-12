# Bundles list several codes. A single code has a path through the catalog.
class ProductCode
  def describe(text)
    parts = text.split(" & ")
    return parts.join(" + ") if parts.size > 1

    parts = text.delete_prefix("::").split("::")
    parts.pop if parts.last == "Item"
    parts.join("/")
  end

  def captured
    count = 1
    current = -> { count }
    count = 2
    [count, current.call]
  end
end
