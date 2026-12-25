# frozen_string_literal: true
# rbs_inline: enabled

require "rbconfig"

module Tydy
  # Whether a method's name is the family's alone: then a call of it on a
  # receiver with no type reaches the family or raises NoMethodError, and
  # raises the same after a rename to a name that nothing has (Calder and
  # Grunwald's unique names, 1994, in place of a type). It says why not, or
  # nil, and it asks for each way the project and its libraries could give
  # another object the name: a def, a declaration, a literal that spells it
  # (`OpenStruct.new(ready?: 1)`), code in a string, a column, a name put
  # together from parts (docs/decisions/0007). What it cannot see is data from
  # outside the project, which is why the caller takes the answer as an
  # assumption of each call.
  class SoleName
    # @rbs @target: Target
    # @rbs @owners: Array[String]
    # @rbs @calls: Calls
    # @rbs @hierarchy: Hierarchy
    # @rbs @source: Source
    # @rbs @asked: Hash[String, String?]
    # @rbs @shapes: Hash[Integer, String?]
    # @rbs @arities: Array[[Integer, Integer?, bool]]?

    # A symbol after one of these in the family's own class names the family's method.
    OWN_MACROS = %i[attr_reader attr_accessor private public protected module_function private_class_method public_class_method].freeze #: Array[Symbol]

    # Objects that answer names taken from data, and code of the project that
    # answers any name. An inquirer (`status.inquiry.paid?`) and Rails'
    # options are not here: for a word that nothing spells they say false
    # or nil, before the rename and after it.
    ANSWER_ALL = /\b(?:OpenStruct|Hashie|Nokogiri::Slop|BasicObject)\b|\bobject_class\b|\bmethod_missing\b/ #: Regexp

    # Objects of Rails that do so, by the call that gives them.
    ANSWER_ALL_CALLS = %i[env variant variants x config configuration credentials config_for json xml builder locals options].freeze #: Array[Symbol]

    # @rbs target: Target
    # @rbs owners: Array[String]
    # @rbs calls: Calls
    # @rbs hierarchy: Hierarchy
    # @rbs source: Source
    def initialize(target, owners, calls:, hierarchy:, source:) #: void
      @target = target
      @owners = owners
      @calls = calls
      @hierarchy = hierarchy
      @source = source
      @asked = {}
      @shapes = {}
    end

    # Why an untyped call may do something else than reach the family or
    # raise, or why it would not raise after a rename to new_name.
    # @rbs call: Calls::Call
    # @rbs new_name: String
    def doubt(call, new_name) #: String?
      return "a writer also runs for a key of a hash" if @target.name.end_with?("=")
      asked(@target.name) { taken(@target.name, family: true) } ||
        asked(new_name) { taken(new_name, family: false)&.then { "#{_1}, so choose a name that nothing has" } } ||
        shape(call)
    end

    private

    # @rbs name: String
    # @rbs &block: () -> String?
    def asked(name, &block) #: String?
      return @asked[name] if @asked.key?(name)
      @asked[name] = block.call
    end

    # @rbs name: String
    # @rbs family: bool -- whether the family itself has the name
    def taken(name, family:) #: String?
      declared(name, family) || Libraries.bundle_problem(@source.root) || project.answers_all || project.definers.may_give(name) || project.picked(name) ||
        project.spelled(name, family ? ->(visit, singleton) { own?(visit, singleton) } : nil) || writer(name) || Libraries.spelled(name) || project.composed(name)
    end

    # @rbs name: String
    # @rbs family: bool
    def declared(name, family) #: String?
      kinds = %i[instance singleton] #: Array[:instance | :singleton]
      kinds.each do |kind|
        others = @hierarchy.declaring_owners(name, kind)
        others -= @owners if family && kind == @target.kind
        return "#{others.first}#{kind == :singleton ? "." : "#"}#{name} is declared too" if others.any?
      end
      nil
    end

    # A call of `name=` on a receiver with no type may be on an object that
    # keeps what it is given and answers `name` with it.
    # @rbs name: String
    def writer(name) #: String?
      call = @calls.named("#{name}=").find { _1.kind != "typed" } or return
      "#{call.path}:#{call.line} writes #{name} on a receiver with no type"
    end

    # Whether a def, or the symbol of a macro, is the family's.
    # @rbs visit: Source::Visit
    # @rbs singleton: bool
    def own?(visit, singleton) #: bool
      visit.scopes.empty? && @owners.include?(visit.owner) && singleton == (@target.kind == :singleton)
    end

    # The call itself: with a receiver written out, whose arguments the
    # family's def takes. A name on self in a block, or one given a value
    # that no def of the family takes (`json.total 7`), is for a
    # method_missing.
    # @rbs call: Calls::Call
    def shape(call) #: String?
      return nil unless @source.ruby_paths.include?(call.path)
      offset = @source.offset(call.path, call.line, call.column)
      node = @source.visits_at(call.path, offset).map(&:node).find { _1.is_a?(Prism::CallNode) && _1.name.to_s == @target.name }
      return "the source does not show the call at #{call.path}:#{call.line}" unless node.is_a?(Prism::CallNode)
      receiver = node.receiver or return "the call at #{call.path}:#{call.line} has no receiver"
      return "#{receiver.slice} at #{call.path}:#{call.line} may answer any name" if receiver.is_a?(Prism::CallNode) && ANSWER_ALL_CALLS.include?(receiver.name)
      fits?(node) ? nil : "no def of #{@target.name} takes the arguments at #{call.path}:#{call.line}"
    end

    # @rbs node: Prism::CallNode
    def fits?(node) #: bool
      args = Array(node.arguments&.arguments)
      return false if args.any? { _1.is_a?(Prism::SplatNode) || _1.is_a?(Prism::ForwardingArgumentsNode) }
      keywords = args.last.is_a?(Prism::KeywordHashNode)
      arities.any? do |least, most, takes_keywords|
        count = keywords && takes_keywords ? args.size - 1 : args.size
        count >= least && (most.nil? || count <= most)
      end
    end

    # What each def of the family takes: the fewest and the most positional
    # arguments, and whether it takes keywords. An attribute takes nothing.
    def arities #: Array[[Integer, Integer?, bool]]
      @arities ||= begin
        found = [] #: Array[[Integer, Integer?, bool]]
        @source.ruby_paths.each do |path|
          @source.marks(path).each do |v|
            node = v.node
            next unless node.is_a?(Prism::DefNode) && node.name.to_s == @target.name
            list = node.parameters
            next found << [0, 0, false] unless list
            least = list.requireds.size + list.posts.size
            found << [least, list.rest ? nil : least + list.optionals.size, list.keywords.any? || !list.keyword_rest.nil?]
          end
        end
        found.empty? ? [[0, 0, false]] : found
      end
    end

    def project #: Spellings
      @source.spellings
    end
  end
end
