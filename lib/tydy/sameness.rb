# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Whether the program after a rename is the program before it, as the type
  # checker sees it: every call keeps its kind, receiver, and result, and
  # reaches the same declarations once the old name reads as the new one;
  # every diagnostic stays. Calls are compared by file and line, because a
  # rename moves columns. It cannot see what an untyped call reaches, which
  # is why a rename with a blocker is refused before it gets here.
  class Sameness
    # @rbs @rename: Rename

    attr_reader :differences #: Array[[String, Integer, Integer]]

    # @rbs before: Calls
    # @rbs after: Calls
    # @rbs rename: Rename
    # @rbs forwards: [Hash[String, Array[String]], Hash[String, Array[String]]] -- the declarations a compiled template's declarations stand for, before and after
    def initialize(before, after, rename, forwards: [{}, {}]) #: void
      @rename = rename
      a = keys(before, true, forwards[0])
      b = keys(after, false, forwards[1])
      @differences = (a.keys | b.keys).filter_map { |k| [k, a[k].to_i, b[k].to_i] unless a[k] == b[k] }
    end

    def same? #: bool
      differences.empty?
    end

    private

    # A checker numbers the type variables it makes (`U(454)`), and a second
    # run in the same process goes on counting, so the numbers do not compare.
    # @rbs text: String?
    def fresh(text) #: String?
      text&.gsub(/\b([A-Z][A-Za-z_]*)\(\d+\)/, '\1(_)')
    end

    # @rbs calls: Calls
    # @rbs renamed: bool
    # @rbs forwards: Hash[String, Array[String]]
    def keys(calls, renamed, forwards) #: Hash[String, Integer]
      list = calls.each_call.map do |c|
        reached = c.decls.flat_map { forwards.fetch(_1, [_1]) }.uniq
        decls = renamed ? reached.map { @rename.renamed(_1) } : reached
        hit = renamed && (reached.any? { @rename.renames?(_1) } || @rename.past_nil_calls[[c.path, c.line, c.name]] == true)
        name = hit ? @rename.new_name : c.name
        name = @rename.new_bare if hit && name == @rename.target.bare
        path = renamed ? @rename.moved(c.path) : c.path
        [path, c.line, name, c.kind, fresh(c.receiver_type), fresh(c.data["return_type"]), decls.sort].to_s
      end
      list += calls.diagnostics.map do |path, d|
        message = d["message"].to_s
        # A call left on a receiver that may be nil keeps its old name, and
        # so does the checker's refusal of it.
        left = @rename.past_nil_calls[[path, d.dig("start", "line"), @rename.target.name]] == false
        message = message.gsub(/(?<=[`#.])#{Regexp.escape(@rename.target.name)}(?=[`(\s]|\z)/, @rename.new_name) if renamed && !left
        [renamed ? @rename.moved(path) : path, d.dig("start", "line"), d["code"], fresh(message)].to_s
      end
      list.tally
    end
  end
end
