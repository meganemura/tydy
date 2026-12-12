# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Whether a write that moved code kept the program as the type checker sees
  # it: every call keeps its kind, receiver, result, and declarations, and
  # every diagnostic stays, wherever the line went; the one call added is a
  # call of the new method. Lines are left out, because the code moved.
  class Kept
    # @rbs @added: String

    attr_reader :differences #: Array[[String, Integer, Integer]]

    # @rbs before: Calls
    # @rbs after: Calls
    # @rbs added: String
    # @rbs early: bool
    def initialize(before, after, added, early: false) #: void
      @added = added
      a = keys(before)
      b = keys(after)
      new_calls = b.keys.select { _1.start_with?("call #{added} ") }
      new_calls.each { b[_1] = b.fetch(_1) - 1 }
      # `private def` adds one call of Module#private.
      private_call = b.keys.find { _1.include?("[\"::Module#private\"]") && b.fetch(_1) == a[_1].to_i + 1 }
      b[private_call] = b.fetch(private_call) - 1 if private_call
      # An extract with a return in the middle adds `value.nil?` after the call.
      if early
        nil_check = b.keys.find { _1.include?("\"nil?\", \"typed\"") && b.fetch(_1) == a[_1].to_i + 1 }
        b[nil_check] = b.fetch(nil_check) - 1 if nil_check
      end
      b.delete_if { |_, n| n.zero? }
      @differences = (a.keys | b.keys).filter_map { |k| [k, a[k].to_i, b[k].to_i] unless a[k] == b[k] }
      @differences << ["call #{added}", 0, new_calls.size] unless new_calls.size == 1
    end

    def same? #: bool
      differences.empty?
    end

    private

    # @rbs text: String?
    def fresh(text) #: String?
      text&.gsub(/\b([A-Z][A-Za-z_]*)\(\d+\)/, '\1(_)')
    end

    # @rbs calls: Calls
    def keys(calls) #: Hash[String, Integer]
      list = calls.each_call.map do |c|
        if c.decls == [@added]
          "call #{@added} #{c.path}"
        else
          [c.path, c.name, c.kind, fresh(c.receiver_type), fresh(c.data["return_type"]), c.decls.sort].to_s
        end
      end
      list += calls.diagnostics.map { |path, d| [path, d["code"], fresh(d["message"].to_s)].to_s }
      list.tally
    end
  end
end
