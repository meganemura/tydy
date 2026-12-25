# One order of the shop.
class Order
  attr_reader :parcel_weight

  def initialize(parcel_weight)
    @parcel_weight = parcel_weight
  end

  # Whether the customer can come: ready_for_pickup? is the shop's own word.
  def ready_for_pickup?
    parcel_weight < 20
  end

  def handover_note(name, polite: false)
    polite ? "Dear #{name}" : name
  end
end
