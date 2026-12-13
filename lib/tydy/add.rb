# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # A keyword parameter with a default added to a method, in the def and
  # the signature. Every call stays as it is and gets the default, so it is
  # the first step of a change that passes something new. A keyword, not an
  # optional positional, because a call's positions keep their meaning.
  # A call that passes a hash without braces to a method that took no
  # keywords refuses it: Ruby would read that hash as the keywords.
  class Add < Param
    LITERALS = {
      Prism::IntegerNode => "Integer", Prism::FloatNode => "Float", Prism::StringNode => "String",
      Prism::SymbolNode => "Symbol", Prism::TrueNode => "bool", Prism::FalseNode => "bool", Prism::NilNode => "nil"
    }.freeze #: Hash[Class, String]

    # @rbs @default: String
    # @rbs @type: String?
    # @rbs @added: RBS::Types::t?

    # @rbs rename: Rename
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs name: String
    # @rbs default: String
    # @rbs type: String?
    def initialize(rename, source, hierarchy, name:, default:, type: nil) #: void
      @default = default
      @type = type
      @added = nil
      super(rename, source, hierarchy, from: name, to: name)
    end

    private

    def plan #: void
      return refuse("", 0, "#{@to} is not a local variable name") unless @to.match?(/\A[a-z_][A-Za-z0-9_]*\z/) && !Move::KEYWORDS.include?(@to)
      return unless alone? && plain_places? && find_def
      definition = @def or return
      line = definition.location.start_line
      params = definition.parameters
      return refuse(@def_path, line, "the def says **nil") if params&.keyword_rest.is_a?(Prism::NoKeywordsParameterNode)
      return unless (@added = added_type(line))
      @keyword = true
      return unless free?
      took_keywords = params && (params.keywords.any? || params.keyword_rest)
      calls.each { check_call(_1, !!took_keywords) }
      insert(definition, params)
      before_sig = @edits.size
      return unless change_inline_types { |fn| with_keyword(fn) }
      add_rbs_param_comment(definition) if @edits.size == before_sig
      change_signatures { |fn| with_keyword(fn) }
    end

    # The type the signature gets: the one given, or the class of a literal.
    # @rbs line: Integer
    def added_type(line) #: RBS::Types::t?
      parsed = Prism.parse(@default)
      statements = parsed.value.statements.body
      return refuse(@def_path, line, "#{@default} is not one Ruby expression") unless parsed.errors.empty? && statements.size == 1
      text = @type || LITERALS.find { |klass, _| statements.fetch(0).is_a?(klass) }&.last
      return refuse(@def_path, line, "the default #{@default} is not a literal tydy can type", "pass --type with its RBS type") unless text
      RBS::Parser.parse_type(text) || refuse(@def_path, line, "#{text} is not an RBS type")
    rescue RBS::ParsingError
      refuse(@def_path, line, "#{text} is not an RBS type")
    end

    # Before a double splat or a block parameter, which Ruby wants last.
    # @rbs definition: Prism::DefNode
    # @rbs params: Prism::ParametersNode?
    def insert(definition, params) #: void
      text = "#{@to}: #{@default}"
      if params.nil?
        if (rparen = definition.rparen_loc)
          edit(@def_path, rparen.start_offset, rparen.start_offset, text, "def")
        else
          stop = definition.name_loc.end_offset
          edit(@def_path, stop, stop, "(#{text})", "def")
        end
      elsif (last = params.keyword_rest || params.block)
        start = last.location.start_offset
        edit(@def_path, start, start, "#{text}, ", "def")
      else
        stop = params.location.end_offset
        edit(@def_path, stop, stop, ", #{text}", "def")
      end
    end

    # @rbs found: Rename::Edit
    # @rbs took_keywords: bool
    def check_call(found, took_keywords) #: void
      call = call_at(found) or return refuse(found.path, line_of(found), "the call is not a plain call")
      line = call.location.start_line
      args = call.arguments&.arguments || []
      if args.any? { _1.is_a?(Prism::SplatNode) || _1.is_a?(Prism::ForwardingArgumentsNode) }
        return refuse(found.path, line, "a splat may hold a hash Ruby reads as keywords")
      end
      hash = args.last
      return unless hash.is_a?(Prism::KeywordHashNode)
      return refuse(found.path, line, "a double splat may pass #{@to} already") if hash.elements.any?(Prism::AssocSplatNode)
      return if took_keywords
      refuse(found.path, line, "the call passes a hash without braces, which Ruby would read as keywords", "put braces around the hash")
    end

    # @rbs fn: RBS::Types::Function
    def with_keyword(fn) #: RBS::Types::Function?
      type = @added or return
      return if fn.required_keywords.key?(@to.to_sym) || fn.optional_keywords.key?(@to.to_sym)
      param = RBS::Types::Function::Param.new(type: type, name: nil, location: nil)
      fn.update(optional_keywords: fn.optional_keywords.merge(@to.to_sym => param))
    end

    # When a file uses rbs-inline without a `#:` method-type comment above the
    # def, record `# @rbs name: Type` in Ruby so regenerating RBS keeps the type.
    # @rbs definition: Prism::DefNode
    def add_rbs_param_comment(definition) #: void
      type = @added or return
      text = @source.text(@def_path)
      return unless text.include?("rbs_inline: enabled")

      stop = line_start(text, definition.location.start_offset)
      prefix = text.byteslice(stop, definition.location.start_offset - stop).to_s
      unless prefix.strip.empty?
        refuse(@def_path, definition.location.start_line,
          "cannot add # @rbs #{@to}: #{type} because the def shares its line with other code",
          "put the def on its own line")
        return
      end

      from = stop
      from = line_start(text, from - 1) while from.positive? && comment_line?(text, line_start(text, from - 1), from)
      insert_at = stop
      cursor = from
      while cursor < stop
        ending = line_end(text, cursor)
        line = text.byteslice(cursor, ending - cursor).to_s
        if line.match?(/\A\s*#\s*@rbs\s+#{Regexp.escape(@to)}\s*:/)
          refuse(@def_path, definition.location.start_line,
            "an # @rbs #{@to}: comment already exists above #{target}",
            "remove or update that comment before adding #{@to}")
          return
        end
        insert_at = cursor if insert_at == stop && line.match?(/\A\s*#\s*@rbs\s+return\s*:/)
        cursor = ending
      end
      edit(@def_path, insert_at, insert_at, "#{prefix}# @rbs #{@to}: #{type}\n", "signature")
    end
  end
end
