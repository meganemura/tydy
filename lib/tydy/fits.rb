# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Suggest locals for one existing keyword argument. A type cannot choose
  # between two amounts, so even a single fit is only a suggestion.
  class Fits
    # @rbs @path: String
    # @rbs @line: Integer
    # @rbs @column: Integer
    # @rbs @keyword: Symbol
    # @rbs @source: Source
    # @rbs @steep: SteepCalls

    attr_reader :result #: Hash[Symbol, untyped]
    attr_reader :records #: Array[Hash[Symbol, untyped]]

    # @rbs root: String
    # @rbs at: String
    # @rbs keyword: String
    def initialize(root, at, keyword:) #: void
      match = at.match(/\A(.+):([1-9]\d*):([1-9]\d*)\z/) or raise ArgumentError, "select the start of the call with FILE:LINE:COLUMN"
      @path = match[1].to_s
      @line = match[2].to_i
      @column = match[3].to_i - 1
      @keyword = keyword.to_sym
      @records = []
      @result = { at: at, keyword: keyword }
      @steep = SteepCalls.new(root)
      checked = @steep.calls
      @source = Source.new(root, checked.ruby_paths)
      if checked.ruby_paths.include?(@path) && !checked.untyped_paths.include?(@path) && @source.tree(@path).success?
        inspect_call
      else
        refuse("the file has no typing", "choose a Ruby file checked by Steep")
      end
    end

    private

    # @rbs reason: String
    # @rbs fix: String
    def refuse(reason, fix) #: void
      @records << { blocker: { path: @path, line: @line, reason: reason, fix: fix } }
      @result[:verdict] = "refused"
    end

    def inspect_call #: void
      visits = @source.visits_at(@path, @source.offset(@path, @line, @column)).select do |visit|
        node = visit.node
        node.is_a?(Prism::CallNode) && node.location.start_line == @line &&
          node.location.start_character_column == @column && node.arguments && !node.block && !node.safe_navigation?
      end
      visit = visits.first
      unless visits.size == 1 && visit && visit.scopes.size == 1 && visit.scopes.first.is_a?(Prism::DefNode)
        return refuse("expected one call in a method outside blocks", "select the start of a direct call with explicit arguments")
      end
      call = visit.node
      value = argument(call)
      unless value
        return refuse("expected one explicit #{@keyword}: value", "use a local or a simple literal and spell out any splats")
      end
      signature = @steep.keyword_at(@path, call.location, @keyword)
      unless signature
        return refuse("no single typed keyword contract", "check the argument and receiver types and select a method without overloads")
      end
      @result[:method], @result[:expected] = signature
      loc = value.location
      locals = @steep.locals_at(@path, loc.start_line, loc.start_character_column)
      return refuse("the local types are unknown", "select a value in a checked method body") unless locals
      names = bindings(visit.scopes.first, loc.start_offset)
      text = @source.text(@path)
      locals.keys.sort.each do |name|
        next if name.to_s == value.slice
        type = locals[name].to_s
        item = { name: name, type: type, line: names[name] } #: Hash[Symbol, untyped]
        if !names.key?(name)
          item[:reason] = "no unconditional binding before the call"
        elsif type.match?(/\b(untyped|bot|void)\b/) || type.empty?
          item[:reason] = "no concrete type"
        else
          trial = text.dup
          trial[loc.start_offset...loc.end_offset] = name.to_s.b
          unless @steep.same_file_typing?(@path, trial.force_encoding(Encoding::UTF_8))
            item[:reason] = "substitution changes a call or diagnostic"
          end
        end
        @records << (item[:reason] ? { excluded: item } : { candidate: item })
      end
      @result[:candidates] = @records.count { _1.key?(:candidate) }
    end

    # @rbs call: Prism::CallNode
    def argument(call) #: Prism::Node?
      args = call.arguments&.arguments or return
      return if args.any? { _1.is_a?(Prism::SplatNode) }
      keys = args.last
      return unless keys.is_a?(Prism::KeywordHashNode)
      found = [] #: Array[Prism::Node]
      keys.elements.each do |pair|
        return unless pair.is_a?(Prism::AssocNode) && pair.key.is_a?(Prism::SymbolNode)
        found << pair.value if pair.key.unescaped == @keyword.to_s
      end
      return unless found.size == 1
      case value = found.first
      when Prism::LocalVariableReadNode, Prism::IntegerNode, Prism::NilNode, Prism::TrueNode, Prism::FalseNode, Prism::SymbolNode, Prism::StringNode
        value if value.location.start_line == value.location.end_line && !value.slice.start_with?("<<")
      end
    end

    # A local introduced in just one arm may be nil in the other arm.
    # @rbs definition: Prism::DefNode
    # @rbs before: Integer
    def bindings(definition, before) #: Hash[Symbol, Integer]
      names = {} #: Hash[Symbol, Integer]
      definition.parameters&.compact_child_nodes&.each do |arg|
        case arg
        when Prism::RequiredParameterNode, Prism::OptionalParameterNode, Prism::RequiredKeywordParameterNode, Prism::OptionalKeywordParameterNode
          names[arg.name] = arg.location.start_line if arg.location.end_offset < before
        end
      end
      body = definition.body
      # A method-level rescue wraps even the straight-line statements
      # in a BeginNode. An exception can skip any assignment, so never
      # carry these bindings into the rescue or ensure clause.
      if body.is_a?(Prism::BeginNode)
        body = body.statements
        return names unless body && before < body.location.end_offset
      end
      if body.is_a?(Prism::StatementsNode)
        body.body.each do |statement|
          return names if statement.location.end_offset >= before
          names[statement.name] ||= statement.location.start_line if statement.is_a?(Prism::LocalVariableWriteNode)
        end
      end
      names
    end
  end
end
