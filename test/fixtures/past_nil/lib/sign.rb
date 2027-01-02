# frozen_string_literal: true

class Sign
  # Raises where no desk is open.
  def text
    Desk.open.refresh.label
  end
end
