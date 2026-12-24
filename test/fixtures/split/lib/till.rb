# frozen_string_literal: true

require_relative "till/coin"

# The shop's till, in one file that has grown too long.
module Till
  def self.round(price)
    price.round
  end

  # What a customer pays for.
  class Receipt
    CURRENCY = "JPY"
    RATES = { food: 8, other: 10 }.freeze #: Hash[Symbol, Integer]

    # Receipts are numbered from here.
    FIRST = 100
    START = FIRST + Till.round(0.4)

    def self.numbered(lines)
      new(lines, START)
    end

    def self.empty
      new([], START)
    end

    attr_reader :lines, :number

    def initialize(lines, number)
      @lines = lines
      @number = number
    end

    # What the lines cost, before tax.
    def net
      lines.sum { |line| line.price * line.count }
    end

    def tax
      lines.sum { |line| tax_of(line) }
    end

    # @return the whole price
    def total
      net + tax
    end

    def print
      note = <<~TEXT
        Receipt #{number}

        Total: #{total} #{CURRENCY}
      TEXT
      note + footer
    end

    def to_s = print

    private

    def tax_of(line)
      line.price * line.count * rate(line.kind) / 100
    end

    def rate(kind)
      RATES.fetch(kind)
    end

    def footer
      "Thank you\n"
    end

    def shout(text) = text.upcase
    private_constant :RATES
  end

  Line = Struct.new(:price, :count, :kind)

  LAST = Receipt.empty.number
end

puts Till::Receipt.numbered([Till::Line.new(100, 2, :food)]).print if $PROGRAM_NAME == __FILE__
