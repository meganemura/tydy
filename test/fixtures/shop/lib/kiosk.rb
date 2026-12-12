require_relative "sticker"

# A concern in the way ActiveSupport::Concern builds one: the block of
# class_methods becomes the module ClassMethods.
module Mixin
  def class_methods(&block)
    const_set(:ClassMethods, Module.new(&block))
  end

  def included(base)
    base.extend(const_get(:ClassMethods))
  end
end

module Opening
  extend Mixin

  class_methods do
    def open_to(name) = "open to #{name}"
  end

  HOURS = Module.new do
    def hours = 9
  end
end

class Kiosk
  include Opening

  def self.sign = open_to("guests")
end

# A class-level call runs the instance method of that name, as in
# ActionMailer.
class Notice
  # The real one sends the call to `new`; this one keeps the fixture free
  # of a send, which every rename would list.
  def self.method_missing(name, *args)
    super
  end

  def self.respond_to_missing?(name, include_private = false)
    public_method_defined?(name) || super
  end
end

class ReceiptNotice < Notice
  def receipt(name) = "Thanks, #{name}"
end

class Checkout
  def finish = ReceiptNotice.receipt("Ann")
end

class Packet < Parcel
  def flap
    "#{fold} flap"
  end

  private

  def fold
    "tucked"
  end
end

# Stands for a mailer whose class-level calls a library passes to the
# instance method.
class Poster
  def headline = "sale"
end
