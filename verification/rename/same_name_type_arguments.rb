# frozen_string_literal: true

require_relative "local_type_argument_pairs"

module SameNameTypeArguments
  module_function

  SITES = %w[inner outer].freeze
  TRANSPORTED_SITES = %w[moved retained].freeze

  TEMPLATE = <<~'RUBY'
    class Tray
      # 🍵
      def initialize
        @events = []
      end
      def events = @events
      def pick(role, value = nil)
        @events << role
        value || role
      end
      def use(value)
        @events << :used
        value
      end
      def value
        BODY
      end
    end
  RUBY

  SOURCE = TEMPLATE.sub("BODY", "pick(:outer, # $ Symbol\n      pick(:inner) # $ String\n    )")
  DUPLICATE = TEMPLATE.sub("BODY", "use(\n      pick(:same) # $ String\n    )\n    pick(:same) # $ Symbol")

  SIGNATURE = <<~RBS
    class Tray
      @events: Array[Symbol]
      def initialize: () -> void
      def events: () -> Array[Symbol]
      def pick: [T] (Symbol, ?Symbol?) -> Symbol
      def use: (Symbol) -> Symbol
      def value: () -> Symbol
    end
  RBS

  def literal_role(node)
    return unless node.name == :pick
    label = node.arguments&.arguments&.first
    raise "call does not have a literal role" unless label.is_a?(Prism::SymbolNode)
    label.unescaped
  end

  def extraction(dir, text, expression)
    line = text.lines.index { _1.include?("#{expression} # $") } + 1
    LocalTypeArgumentPairs.rewrite(dir, "extract-local", "lib/items.rb:#{line}", expression, "saved")
  end

  def pairs
    begin
      LocalTypeArgumentPairs.identities(SOURCE.sub(":outer", ":inner"), SITES, &method(:literal_role))
      raise "accepted a duplicate role"
    rescue RuntimeError => error
      raise unless error.message.start_with?("expected one selector per site:")
    end

    LocalTypeArgumentPairs.project(SIGNATURE) do |dir, path|
      path.write(SOURCE)
      before = LocalTypeArgumentPairs.observations(dir, path, SITES, &method(:literal_role))
      extraction(dir, SOURCE, "pick(:inner)")
      local = path.read
      extracted = LocalTypeArgumentPairs.observations(dir, path, SITES, &method(:literal_role))
      line = local.lines.index { _1.include?("saved = pick(:inner)") } + 1
      LocalTypeArgumentPairs.rewrite(dir, "inline-local", "lib/items.rb:#{line}")
      raise "source bytes did not round trip" unless path.read == SOURCE
      restored = LocalTypeArgumentPairs.observations(dir, path, SITES, &method(:literal_role))

      collapsed_source = SOURCE.sub("pick(:outer, # $ Symbol\n      pick(:inner) # $ String\n    )", "pick(:outer, pick(:inner)) # $ String")
      swapped_source = SOURCE.sub("# $ Symbol", "# $ Temporary").sub("# $ String", "# $ Symbol").sub("# $ Temporary", "# $ String")
      expected = [:inner, [:inner, :outer]]
      sources = [SOURCE, local, collapsed_source, swapped_source]
      raise "changed CRuby results or effects" unless sources.all? { LocalTypeArgumentPairs.runtime(_1) == expected }
      path.write(collapsed_source)
      collapsed = LocalTypeArgumentPairs.observations(dir, path, SITES, &method(:literal_role))
      path.write(swapped_source)
      swapped = LocalTypeArgumentPairs.observations(dir, path, SITES, &method(:literal_role))

      raise "unexpected type arguments" unless before == [["outer", ["::Symbol"]], ["inner", ["::String"]]] &&
        extracted == before.reverse && restored == before
      raise "collapsed control lost its distinction" unless collapsed == [["outer", ["::String"]], ["inner", nil]]
      raise "swapped control lost its distinction" unless swapped == [["outer", ["::String"]], ["inner", ["::Symbol"]]]
      { extract: extracted, inline: restored, collapse: collapsed, swap: swapped }.map do |label, after|
        { id: "same-name-#{label}", sites: SITES, before:, after: }
      end
    end
  end

  def replacement(text, start, stop, content)
    { kept_before: text.byteslice(0...start), removed: text.byteslice(start...stop),
      inserted: content, suffix: text.byteslice(stop..) }
  end

  def written(step)
    step.values_at(:kept_before, :inserted, :suffix).join
  end

  def recognize(text, moved)
    retained = []
    LocalTypeArgumentPairs.each_node(Prism.parse(text).value) do |node|
      next unless literal_role_of_pick?(node)
      retained << node.message_loc if node.message_loc.start_offset != moved.start_offset
    end
    raise "expected one retained selector" unless retained.one?
    { moved: [moved.start_offset, moved.length], retained: [retained.first.start_offset, retained.first.length] }
  end

  def literal_role_of_pick?(node)
    node.is_a?(Prism::CallNode) && literal_role(node) == "same"
  end

  def observed_transport(dir, path, sites)
    LocalTypeArgumentPairs.observations(dir, path, TRANSPORTED_SITES) do |node|
      next unless literal_role_of_pick?(node)
      sites.find { |_, (offset, count)| node.message_loc.start_offset == offset && node.message_loc.length == count }&.first&.to_s
    end
  end

  def transport
    LocalTypeArgumentPairs.project(SIGNATURE) do |dir, path|
      source = DUPLICATE
      path.write(source)
      use = Prism.parse(source).value.breadth_first_search { _1.is_a?(Prism::CallNode) && _1.name == :use }
      target = use.arguments.arguments.fetch(0)
      raise "expected a positional call" unless literal_role_of_pick?(target)
      old_sites = recognize(source, target.message_loc)
      before = observed_transport(dir, path, old_sites)
      extraction(dir, source, "pick(:same)")
      actual = path.read
      assignment = Prism.parse(actual).value.breadth_first_search do |node|
        node.is_a?(Prism::LocalVariableWriteNode) && node.name == :saved
      end
      raise "expected a copy of the call" unless literal_role_of_pick?(assignment.value) && assignment.value.slice == target.slice
      new_sites = recognize(actual, assignment.value.message_loc)
      after = observed_transport(dir, path, new_sites)
      raise "wrong site or argument" unless before == [["moved", ["::String"]], ["retained", ["::Symbol"]]] && after == before
      expected = [:same, [:same, :used, :same]]
      raise "changed CRuby results or effects" unless [source, actual].all? { LocalTypeArgumentPairs.runtime(_1) == expected }

      start = target.location.start_offset
      stop = source.b.index("\n", start)
      first = replacement(source, start, stop, "saved")
      intermediate = written(first)
      insertion = intermediate.b.index("    use(\n")
      second = replacement(intermediate, insertion, insertion, "    saved = #{first.fetch(:removed)}\n")
      raise "named byte replacements differ from actual edit" unless written(second) == actual
      { steps: [first, second], old_sites:, new_sites:, before:, after: }
    end
  end

  def replacement_term(step)
    fields = step.values_at(:kept_before, :removed, :inserted, :suffix).map { "bytes #{_1.to_json}" }
    "⟨#{fields.join(', ')}⟩"
  end

  def argument_rows(rows)
    "[" + rows.filter_map { |site, arguments| "(#{site.to_json}, #{arguments.to_json})" if arguments }.join(", ") + "]"
  end

  def lean(record)
    first, second = record.fetch(:steps)
    old_sites = record.fetch(:old_sites)
    new_sites = record.fetch(:new_sites)
    moved, moved_length = old_sites.fetch(:moved)
    retained, length = old_sites.fetch(:retained)
    after_retained, after_length = new_sites.fetch(:retained)
    raise "changed retained selector length" unless length == after_length
    after_moved, = new_sites.fetch(:moved)
    middle = after_retained - second.fetch(:inserted).bytesize + second.fetch(:removed).bytesize
    <<~LEAN
      import Rbs.EditTransport
      import Rbs.TypeArgumentPairs

      open Rbs.EditTransport
      set_option maxRecDepth 8000

      def bytes (s : String) : List UInt8 := s.toUTF8.data.toList
      def replaceArgument : Replacement := #{replacement_term(first)}
      def insertLocal : Replacement := #{replacement_term(second)}
      def beforeArguments : Rbs.TypeArgumentPairs.Entries := #{argument_rows(record.fetch(:before))}
      def afterArguments : Rbs.TypeArgumentPairs.Entries := #{argument_rows(record.fetch(:after))}

      example : after replaceArgument = before insertLocal := by decide
      example : transport replaceArgument #{moved} #{moved_length} = none := by decide
      example : transport replaceArgument #{retained} #{length} = some #{middle} := by decide
      example : transport insertLocal #{middle} #{length} = some #{after_retained} := by decide
      example : transport insertLocal #{middle} #{length} ≠ some #{after_moved} := by decide
      example : Rbs.TypeArgumentPairs.compare beforeArguments afterArguments = .preserved := by decide

      theorem sameSelector :
          slice (before replaceArgument) #{retained} #{length} =
          slice (after insertLocal) #{after_retained} #{length} := by
        have first := transport_preserves_bytes replaceArgument #{retained} #{length} #{middle} (by decide)
        have second := transport_preserves_bytes insertLocal #{middle} #{length} #{after_retained} (by decide)
        rw [first]
        exact second
    LEAN
  end
end

case ARGV
when []
  SameNameTypeArguments.pairs
  SameNameTypeArguments.transport
  puts "Paired same-named calls by distinct roles and checked byte ranges for indistinguishable call spellings."
when ["--json"]
  SameNameTypeArguments.pairs.each { puts JSON.generate(_1) }
when ["--transport-json"]
  puts JSON.generate(SameNameTypeArguments.transport)
when ["--emit-lean"]
  puts SameNameTypeArguments.lean(SameNameTypeArguments.transport)
else
  abort "usage: same_name_type_arguments.rb [--json | --transport-json | --emit-lean]"
end
