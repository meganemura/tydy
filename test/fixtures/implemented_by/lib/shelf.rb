module Headed
  def heading
    "# " + title
  end
end

class Article
  def title
    "article"
  end
end

class Page < Article
  include Headed
end

class Section < Article
  include Headed

  def title
    "section"
  end
end

class Note
  def title
    "note"
  end
end
