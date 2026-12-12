# frozen_string_literal: true

module Bazaar
  RATE = 10

  class Stall
    LIMIT = 3

    def initialize(price)
      @price = price
    end

    attr_reader :price

    # The price with levy.
    def gross = price + levy

    def levy = price * RATE / 100

    def capped = [price, LIMIT].min

    def shown = "#{@price} yen"

    def open_stall = "open"
  end
end

Bazaar::Stall.new(100).gross
ROUTES = { "/stall" => "bazaar/stall#open_stall" }.freeze
