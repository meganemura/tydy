# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Whether a move kept the program as the type checker sees it: every call
  # reaches the same declarations, with the moved method's calls now reaching
  # it in its new class, and no call lost its type and no diagnostic came.
  # Paths, lines, and receiver types are left out, because the code moved and
  # a read of the parameter became self.
  class Moved
    # @rbs @from: String
    # @rbs @to: String
    # @rbs @same: Hash[String, String]
    # @rbs @added: Hash[String, Integer]

    attr_reader :differences #: Array[[String, Integer, Integer]]

    # @rbs before: Calls
    # @rbs after: Calls
    # @rbs from: String
    # @rbs to: String
    # @rbs same: Hash[String, String]
    # @rbs added: Hash[String, Integer]
    def initialize(before, after, from, to, same: {}, added: {}) #: void
      @from = from
      @to = to
      @same = same
      @added = added
      a = keys(before, true)
      b = keys(after, false)
      @differences = (a.keys | b.keys).filter_map do |k|
        x = a[k].to_i
        y = b[k].to_i
        next if x == y || y - x == added.fetch(k, 0)
        next if y < x && (k.end_with?(" call") || k.start_with?("diagnostic "))
        [k, x, y]
      end
    end

    def same? #: bool
      differences.empty?
    end

    private

    # @rbs calls: Calls
    # @rbs before: bool
    def keys(calls, before) #: Hash[String, Integer]
      list = calls.each_call.map do |c|
        if c.kind == "typed"
          decls = c.decls.map { before && _1 == @from ? @to : @same.fetch(_1, _1) }.uniq.sort
          name = before && c.decls == [@from] ? @to.split(/[#.]/).last.to_s : c.name
          ["call", name, decls].to_s
        else
          "#{c.kind} call"
        end
      end
      list += calls.diagnostics.map { |_, d| "diagnostic #{[d["code"], d["message"].to_s.gsub(/\b([A-Z][A-Za-z_]*)\(\d+\)/, '\1(_)')]}" }
      list.tally
    end
  end
end
