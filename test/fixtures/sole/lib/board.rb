# The board above the counter takes anything it is handed.
class Board
  def call_out(thing)
    thing.ready_for_pickup? ? "come" : "wait"
  end

  def weigh(thing)
    thing.parcel_weight
  end

  def note(thing)
    thing.handover_note("Ann")
  end
end
