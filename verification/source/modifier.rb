# frozen_string_literal: true

# Observe both the number and order of predicate and receiver calls.
require_relative "../support/direct_shop"

module Modifier
  module_function

  SIG = <<~RBS
    class Ticket
      @events: Array[Symbol]
      @remaining: Integer
      @fail: bool
      def initialize: (Array[Symbol], Integer, bool) -> void
      def run: () -> String?
      def allowed: () -> bool
      def probe: () -> String?
    end
  RBS

  def source(body)
    <<~CODE
      class Ticket
        def run
          #{body}
        end
        def initialize(events, remaining, fail)
          @events = events
          @remaining = remaining
          @fail = fail
        end
        def allowed
          @events << :test
          @remaining -= 1
          @remaining >= 0
        end
        def probe
          @events << :probe
          raise ArgumentError if @fail
          "tea"
        end
      end
    CODE
  end

  def observe(code, n, fail)
    shop = Module.new
    shop.module_eval(code)
    events = []
    value = begin
      shop::Ticket.new(events, n, fail).run
    rescue ArgumentError
      :raised
    end
    [events, value]
  end

  def edit(code, line, name, refuse: false)
    at = "lib/ticket.rb:#{line}"
    args = ["extract-local", at, name, "chosen"]
    after, sig = DirectShop.ticket_edit(code, SIG, args, refuse ? "skip or repeat" : nil)
    return if refuse
    restored, restored_sig = DirectShop.ticket_edit(after, sig, ["inline-local", at], nil)
    abort "round trip changed files" unless code == restored && sig == SIG && restored_sig == SIG
    after
  end

  def check(guard, looped)
    call = "probe&.upcase"
    direct = source("#{call} #{guard}")
    edit(direct, 3, "probe", refuse: true)
    moved = source("chosen = probe\n    chosen&.upcase #{guard}")
    block = source("#{guard}\n      #{call}\n    end")
    inside = edit(block, 4, "probe")
    predicate = edit(direct, 3, "allowed", refuse: looped)
    [0, 1, 3].product([false, true]).each do |n, fail|
      original = observe(direct, n, fail)
      abort "changed block behavior" unless [block, inside].all? { observe(_1, n, fail) == original }
      abort "changed branch predicate" if predicate && observe(predicate, n, fail) != original
      escaped = observe(moved, n, fail)
      abort "missing order change" unless original.first.first == :test && escaped.first.first == :probe
      if n.zero? && fail
        abort "missing skipped raise" unless original.last.nil? && escaped.last == :raised
      end
      next if fail
      expected = looped ? n : [1, n].min
      abort "wrong call counts" unless original.first.count(:probe) == expected && escaped.first.count(:probe) == 1
    end
  end
end

Modifier.check("if allowed", false)
Modifier.check("unless !allowed", false)
Modifier.check("while allowed", true)
Modifier.check("until !allowed", true)
puts "Refused four escaped bodies and two repeated predicates. Preserved six round trips. Compared 24 modifier scenarios."
