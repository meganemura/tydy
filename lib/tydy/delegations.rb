# frozen_string_literal: true
# rbs_inline: enabled

require "prism"
require "rbs"

module Tydy
  # The lines of Active Support's `delegate :title, to: :leaf` whose method
  # runs a method of the family and nothing else, so the two have one name:
  # Ruby calls on the target the very name that the line defines. Such a
  # method joins the family, and the line, its signature, and its calls are
  # renamed with the method behind it.
  #
  # It says which class has the method and which objects the target gives:
  # by the RBS, or, where the target has no type, by the generator of the
  # templates folder (Apart). It never says that those objects answer with
  # the family's method: Rename asks that. A line in any form it does not
  # list stays a literal that names the method, which refuses the rename.
  class Delegations
    # A delegated method. `offset` is where the symbol in the line starts,
    # `classes` the classes of the target's objects, `nullable` whether the
    # target can be nil, and `assumes` what the generator takes for granted.
    Line = Data.define(:owner, :path, :line, :offset, :to, :classes, :nullable, :assumes)

    # The options that leave the name and the call as they are written.
    OPTIONS = %w[to allow_nil private].freeze #: Array[String]

    # @rbs @source: Source
    # @rbs @hierarchy: Hierarchy
    # @rbs @apart: Apart?

    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs apart: Apart?
    def initialize(source, hierarchy, apart) #: void
      @source = source
      @hierarchy = hierarchy
      @apart = apart
    end

    # The lines that delegate an instance method of the name, in the body of
    # a class whose RBS declares it.
    # @rbs name: String
    def of(name) #: Array[Line]
      lines = @source.ruby_paths.flat_map do |path|
        next [] unless @source.text(path).include?("delegate")
        marks = @source.marks(path)
        # Code around the line could read the names that it gives back.
        alone = marks.flat_map do |visit|
          body = visit.node.is_a?(Prism::ClassNode) ? visit.node.body : nil
          body.is_a?(Prism::StatementsNode) ? body.body : []
        end.to_set.compare_by_identity
        marks.filter_map { |visit| line(path, visit, name) if alone.include?(visit.node) }
      end
      lines.empty? || @source.replaced?("delegate") ? [] : lines
    end

    private

    # @rbs path: String
    # @rbs visit: Source::Visit
    # @rbs name: String
    def line(path, visit, name) #: Line?
      call = visit.node
      return unless call.is_a?(Prism::CallNode) && call.name == :delegate && call.receiver.nil? && call.block.nil?
      # A block or a def around the line may run it on another object.
      return unless visit.scopes.empty? && !visit.singleton && visit.owner != "::Object" && @hierarchy.classes?([visit.owner])
      # A library may give a class another macro of that name.
      return unless @hierarchy.reached("singleton(#{visit.owner})", "delegate") == "::Module#delegate"
      *names, options = Array(call.arguments&.arguments)
      symbol = names.filter_map { _1 if _1.is_a?(Prism::SymbolNode) && _1.unescaped == name }
      return unless symbol.one? && options.is_a?(Prism::KeywordHashNode) && (to = target(options))
      # sigfactory declares such a method in an interface of the class.
      declared = @hierarchy.reached(visit.owner, name) or return
      return unless declared == "#{visit.owner}##{name}" || @hierarchy.interface?(declared.delete_suffix("##{name}"))
      place = symbol.fetch(0).location
      if (given = @hierarchy.objects_of(visit.owner, to))
        classes, nullable = given
        assumes = nil #: String?
      else
        row = @apart&.within_symbol(name, path, place.start_line, place.start_character_column)
        return unless row && @hierarchy.classes?(row.classes) && @apart&.unread(@source).nil?
        classes, nullable, assumes = row.classes, true, row.assumes
      end
      Line.new(owner: visit.owner, path:, line: place.start_line, offset: place.start_offset, to:, classes:, nullable:, assumes:)
    end

    # The method that `to:` names, or nil where the line has an option that
    # changes the name, as `prefix:` does, or a target that is no method.
    # @rbs options: Prism::KeywordHashNode
    def target(options) #: String?
      to = nil #: String?
      options.elements.each do |pair|
        return unless pair.is_a?(Prism::AssocNode) && (key = pair.key).is_a?(Prism::SymbolNode) && OPTIONS.include?(key.unescaped)
        next unless key.unescaped == "to"
        value = pair.value
        return unless value.is_a?(Prism::SymbolNode) && value.unescaped.match?(/\A[a-z_]\w*\z/) && !%w[class self].include?(value.unescaped)
        to = value.unescaped
      end
      to
    end
  end
end
