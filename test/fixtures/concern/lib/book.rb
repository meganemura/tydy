# The concern of an app: a library's ActiveSupport::Concern builds the module
# ClassMethods from the block.
module Readable
  extend ActiveSupport::Concern

  class_methods do
    def titled(title) = "Book: #{title}"
  end
end

module Ordered
  extend ActiveSupport::Concern

  class_methods do
    def first_place = 1

    private def place_after(place) = place + 1
  end
end

class Book
  include Readable
  include Ordered

  def self.sample = "#{titled("Ruby")} #{first_place} #{place_after(1)}"
end
