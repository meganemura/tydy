# An invented shop: a price, items that price it, and a few ways Ruby names
# a method without calling it.
class Item
  def initialize(price)
    @price = price
  end

  def total
    @price
  end
end

class Gift < Item
  def total
    0
  end
end

class Box
  def total
    42
  end
end

Line = Data.define(:label, :count)

class Cart
  def initialize(items)
    @items = items
  end

  def sum
    @items.map { |item| item.total }.sum
  end

  def lines
    [Line.new(label: "tea", count: 2), Line.new(label: "cup", count: 1)]
  end

  def counts
    lines.map { |line| line.count }
  end

  def box_total
    Box.new.total
  end
end

class Report
  def initialize(cart)
    @cart = cart
  end

  # The argument has no type, so a call on it may reach any label.
  def loose(thing)
    thing.label
  end

  def run
    @cart.send(:sum)
  end
end

class Till
  def initialize(cart)
    @cart = cart
  end

  def receipt(tax)
    subtotal = @cart.sum
    taxed = subtotal * (100 + tax) / 100
    rounded = taxed.round(-1)
    "#{rounded} yen"
  end
end

class Label
  def initialize(name)
    @name = name
  end

  def tag(price)
    "#{shout(@name)}: #{price}"
  end

  def shout(text)
    text.upcase
  end
end

class Desk
  def price(text)
    return 0 unless text
    base = text.size
    return base if base > 100
    base + 5
  end
end

class Door
  def enter(key)
    open(key) ? "in" : "locked"
  end

  private

  def open(key)
    key == "brass"
  end
end

class Shelf
  def initialize(cart)
    @cart = cart
  end

  def summary
    "#{width(@cart, 2)} wide"
  end

  # How wide the cart's lines stand on a shelf.
  #: (Cart, Integer) -> Integer
  def width(cart, gap)
    cart.counts.sum + cart.lines.size * gap
  end

  def caption(cart)
    "#{@cart.sum} and #{cart.sum}"
  end
end

class Tally
  def initialize(cart)
    @cart = cart
  end

  def report
    "#{lines_of(@cart, true)} lines, #{weigh(@cart.sum, "kg")}"
  end

  def lines_of(cart, verbose)
    cart.lines.size
  end

  def weigh(amount, unit)
    "#{amount} #{unit}"
  end

  def shipping
    "#{label_for(2, by: "box")} #{heavy?(3)}"
  end

  def label_for(count, by:)
    "#{count} by #{by}"
  end

  def heavy?(amount)
    amount > 10
  end

  # Nothing calls this.
  def spare
    0
  end
end

class Rate
  STANDARD = 10
  REDUCED = 8

  def rate_for(food)
    food ? REDUCED : STANDARD
  end

  def lookup
    Rate.const_get(:REDUCED)
  end
end

class Kiosk
  def tax
    Rate::STANDARD
  end
end

class Parcel
  def initialize(grams)
    @grams = grams
  end

  def weight
    @grams
  end

  def seal
    "sealed at #{weight} g"
  end

  def postmark
    "parcel"
  end
end

class Envelope < Parcel
  STAMP = "first class"

  def weight
    10
  end

  # Says what the envelope weighs.
  def postage
    "#{weight} g"
  end

  def stamp
    STAMP
  end
end

class PostOffice
  def send_off(envelope)
    envelope.seal
  end

  def tag(parcel)
    parcel.postmark
  end
end

class Coupon
  def initialize(code)
    @code = code
  end

  def code
    @code
  end
end

class Till
  def redeem(code)
    Coupon.new(code)
  end

  def accept?(coupon)
    coupon.is_a?(Coupon)
  end

  def book(amount)
    Ledger.new.enter(amount).amount
  end
end

class Drawer
  def pull
    Coupon.new("TEN")
  end
end

require_relative "ledger"

class Counter
  def self.before_close(name)
    name
  end

  before_close :tidy

  def tidy
    "swept"
  end

  def leftover_count
    tally_missing
  end
end

module Gauge
  module_function

  def level(amount)
    amount
  end
end

class Meter
  def read
    Gauge.level(1)
  end
end

class Basket
  def sizes(names)
    names.map(&:size)
  end

  def mark(names)
    names.each_with_index(&:center)
  end

  private def hollow?(names) = names.empty?
end

class Scale
  def load_of(weights)
    total = weights.sum + 1
    format("%d kg", total)
  end
end

class Bell
  def self.configure
    yield
  end

  def self.on_tick(name)
    name
  end

  configure do
    on_tick :chime
  end

  def chime
    42
  end
end
