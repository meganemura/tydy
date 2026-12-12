module Counted
end

class Box
  include Counted

  def count
    1
  end
end
