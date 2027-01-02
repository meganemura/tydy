# frozen_string_literal: true
# rbs_inline: enabled

require "prism"

module Tydy
  # Where a template spells a name: in its text (prose, a CSS class or id,
  # a comment), as a local of its Ruby, in its Ruby, or where tydy cannot
  # tell. It knows the syntax of ERB, Slim, Haml, Jbuilder, and Builder
  # only as far as it takes to find the Ruby, and nothing of the type
  # checker: what a call in the Ruby reaches comes from compiled templates
  # (Templates). An unknown handler or line is `unknown`, which a rename
  # treats as Ruby. A spelling inside a string, symbol, or regexp of the
  # Ruby is a `literal`, as it is in a Ruby file: the compiled text holds
  # no call there.
  class TemplateText
    # @rbs @path: String
    # @rbs @text: String
    # @rbs @code: Array[[Integer, Integer]]
    # @rbs @unknown: Array[[Integer, Integer]]
    # @rbs @locals: Hash[Integer, Symbol]
    # @rbs @literals: Array[[Integer, Integer, String]]
    # @rbs @calls: Hash[Integer, Symbol]
    # @rbs @shorthands: Set[Integer]
    # @rbs @parsed: Array[[Integer, Integer]]
    # @rbs @program: String?

    # `literal` is the whole value of the literal a :literal spelling is
    # in, and nil for any other kind. `shorthand` says that the spelling is
    # a key and a call in one word, as in `{ title: }`.
    Spelling = Data.define(:from, :to, :line, :kind, :literal, :shorthand)

    # A name a method can have that is not an identifier, such as `/` or
    # `[]`, also spells an operator or a literal (`a / b`, `[]`).
    IDENTIFIER = /\A[A-Za-z_][A-Za-z0-9_]*[?!=]?\z/

    # What may follow a key that has no value.
    ENDS = %i[COMMA BRACE_RIGHT PARENTHESIS_RIGHT BRACKET_RIGHT NEWLINE SEMICOLON KEYWORD_DO EOF].freeze #: Array[Symbol]

    # @rbs path: String
    # @rbs text: String
    def initialize(path, text) #: void
      @path = path
      @text = text.b
      @code = []
      @unknown = []
      @locals = {}
      @literals = []
      @calls = {}
      @shorthands = Set.new
      @parsed = []
      @program = nil
      case File.extname(path).delete_prefix(".")
      when "erb" then read_erb
      when "jbuilder", "builder" then read_ruby
      when "slim" then read_indented(:slim)
                       read_spans
      when "haml" then read_indented(:haml)
                       read_spans
      else @unknown << [0, @text.bytesize]
      end
    end

    # Each spelling of the name, with its line and its kind: :text,
    # :local, :literal, :code, or :unknown.
    # @rbs bare: String
    def spellings(bare) #: Array[Spelling]
      return operator_spellings(bare) unless bare.match?(IDENTIFIER)
      # `empty?` is another method than `empty`, as Ruby reads a name: a
      # `?` or `!` that no `=` follows ends the name.
      word = /(?<![A-Za-z0-9_@$:])#{Regexp.escape(bare)}(?![A-Za-z0-9_]|[?!](?!=))/n
      found = [] #: Array[Spelling]
      @text.scan(word) do
        md = Regexp.last_match or next
        from = md.begin(0).to_i
        kind, literal = kind_at(from, bare)
        found << Spelling.new(from: from, to: from + bare.bytesize, line: line_at(from), kind: kind, literal: literal, shorthand: @shorthands.include?(from))
      end
      found
    end

    # A name such as `/` or `[]` is no word: `x[1]` calls `[]` and spells
    # no `[]`, and `[]` alone is an empty array. Where the Ruby parses,
    # its spellings are the calls of that name, at their message. Where it
    # does not, every place its first character is in the Ruby may be a
    # call, and stays code, so the line is refused, but in a literal.
    # @rbs bare: String
    def operator_spellings(bare) #: Array[Spelling]
      name = bare.to_sym
      found = @calls.filter_map do |at, called|
        next unless called == name
        Spelling.new(from: at, to: at + bare.bytesize, line: line_at(at), kind: :code, literal: nil, shorthand: false)
      end
      @literals.each do |from, _, value|
        found << Spelling.new(from: from, to: from + bare.bytesize, line: line_at(from), kind: :literal, literal: value, shorthand: false) if value == bare
      end
      probe = bare.byteslice(0, 1).to_s
      pos = 0
      while (at = @text.byteindex(probe, pos))
        pos = at + 1
        next if @parsed.any? { |from, to| at >= from && at < to }
        next if @literals.any? { |from, to, _| at >= from && at < to }
        kind = if @code.any? { |from, to| at >= from && at < to } then :code
               elsif @unknown.any? { |from, to| at >= from && at < to } then :unknown
               end
        found << Spelling.new(from: at, to: at + probe.bytesize, line: line_at(at), kind: kind, literal: nil, shorthand: false) if kind
      end
      found.sort_by(&:from)
    end

    # @rbs at: Integer
    def line_at(at) #: Integer
      @text.byteslice(0, at).to_s.count("\n") + 1
    end

    # The exact Ruby of a single ERB tag or a Jbuilder line and the spelling's byte offset in it.
    # @rbs path: String
    # @rbs text: String
    # @rbs spelling: Spelling
    def self.first_expression(path, text, spelling) #: [String, Integer]?
      return unless spelling.line == 1 && spelling.kind == :code
      line = text.b.lines.first or return
      return [line.chomp, spelling.from] if path.end_with?(".jbuilder")
      return unless path.end_with?(".erb")
      return unless line.scan("<%").one? && line.scan("%>").one?
      tag = /<%=?[ \t]*(.*?)[ \t]*%>/.match(line) or return
      code = tag[1].to_s
      at = spelling.from - tag.begin(1).to_i
      return unless at >= 0 && spelling.to <= tag.end(1).to_i
      [code, at]
    end

    # The tree of an ERB template's tags, for a template that nothing compiled.
    # nil where the tags do not parse together, or where a comment in one may
    # hide the Ruby of a later tag on its line.
    # @rbs path: String
    # @rbs text: String
    def self.tree(path, text) #: Prism::Node?
      return unless path.end_with?(".erb")
      program = new(path, text).program or return
      result = Prism.parse(program.dup.force_encoding(Encoding::UTF_8), partial_script: true)
      result.value if result.errors.empty? && result.comments.empty?
    end

    # The tags of an ERB template joined, where each tag is closed.
    attr_reader :program #: String?

    # Every local and parameter a tree names, at the place of its name.
    # @rbs node: Prism::Node
    # @rbs found: Array[[Prism::Location, Symbol]]
    def self.locals(node, found = []) #: Array[[Prism::Location, Symbol]]
      case node
      when Prism::LocalVariableReadNode, Prism::LocalVariableTargetNode, Prism::RequiredParameterNode, Prism::BlockLocalVariableNode
        found << [node.location, node.name]
      when Prism::LocalVariableWriteNode, Prism::LocalVariableOperatorWriteNode, Prism::LocalVariableAndWriteNode,
           Prism::LocalVariableOrWriteNode, Prism::OptionalParameterNode, Prism::RequiredKeywordParameterNode,
           Prism::OptionalKeywordParameterNode
        found << [node.name_loc, node.name]
      when Prism::RestParameterNode, Prism::KeywordRestParameterNode, Prism::BlockParameterNode
        name = node.name
        loc = node.name_loc
        found << [loc, name] if name && loc
      end
      node.compact_child_nodes.each { locals(_1, found) }
      found
    end

    private

    # @rbs at: Integer
    # @rbs bare: String
    def kind_at(at, bare) #: [Symbol, String?]
      return [:local, nil] if @locals[at] == bare.to_sym
      if @code.any? { |from, to| at >= from && at < to }
        if (literal = @literals.find { |from, to, _| at >= from && at < to })
          return [:literal, literal[2]]
        end
        return [:code, nil]
      end
      return [:unknown, nil] if @unknown.any? { |from, to| at >= from && at < to }
      [:text, nil]
    end

    # ERB's Ruby is the inside of each tag but a comment. The tags joined
    # with `;` and the text blanked keep every offset, so Prism can say
    # which spellings are locals, as a block's parameter.
    def read_erb #: void
      program = @text.gsub(/[^\n]/n, " ")
      pos = 0
      while (open = @text.byteindex("<%", pos))
        if @text.byteslice(open + 2, 1) == "%"
          pos = open + 3
          next
        end
        start = open + 2
        comment = @text.byteslice(start, 1) == "#"
        start += 1 while ["=", "-", "#"].include?(@text.byteslice(start, 1)) && start < open + 4
        close = @text.byteindex("%>", start)
        unless close
          @unknown << [open, @text.bytesize]
          return
        end
        stop = close
        stop -= 1 if stop > start && @text.byteslice(stop - 1, 1) == "-"
        pos = close + 2
        next if comment
        @code << [start, stop]
        program.bytesplice(start, stop - start, @text.byteslice(start, stop - start).to_s)
        program.bytesplice(open, 1, ";")
        program.bytesplice(close, 1, ";")
      end
      @program = program
      find_locals(program)
    end

    def read_ruby #: void
      result = Prism.parse(@text.dup.force_encoding(Encoding::UTF_8))
      comments = result.comments.map { [_1.location.start_offset, _1.location.end_offset] } #: Array[[Integer, Integer]]
      @code = carve([[0, @text.bytesize]], comments)
      find_locals(@text)
    end

    # Spans less the holes in them.
    # @rbs spans: Array[[Integer, Integer]]
    # @rbs holes: Array[[Integer, Integer]]
    def carve(spans, holes) #: Array[[Integer, Integer]]
      holes.sort.reduce(spans) do |list, (hole_from, hole_to)|
        list.flat_map do |from, to|
          whole = [[from, to]] #: Array[[Integer, Integer]]
          next whole if hole_to <= from || hole_from >= to
          pieces = [[from, hole_from], [hole_to, to]] #: Array[[Integer, Integer]]
          pieces.select { |a, b| b > a }
        end
      end
    end

    # A template's Ruby is the body of a method, where `yield` is valid:
    # Prism reads it as a partial script.
    # A program that does not parse says nothing about its locals or its
    # calls, so every spelling in it stays code but those in a literal,
    # which the lexer finds alone.
    # @rbs program: String
    def find_locals(program) #: void
      result = Prism.parse(program.dup.force_encoding(Encoding::UTF_8), partial_script: true)
      uncomment(result.comments, 0)
      return lexed(program, 0) unless result.errors.empty?
      TemplateText.locals(result.value).each { |loc, name| @locals[loc.start_offset] = name }
      parsed(result.value, 0)
      @parsed << [0, program.bytesize]
    end

    # Slim and Haml have no program of their own: each span of Ruby is
    # read alone. A span that opens a block does not parse, and keeps its
    # operators code.
    def read_spans #: void
      @code.dup.each do |from, to|
        span = @text.byteslice(from, to - from).to_s
        result = Prism.parse(span.dup.force_encoding(Encoding::UTF_8), partial_script: true)
        uncomment(result.comments, from)
        next lexed(span, from) unless result.errors.empty?
        parsed(result.value, from)
        @parsed << [from, to]
      end
    end

    # A comment of the Ruby (`<% # drill down %>`) is no code. It ends at
    # the end of its line, and so past the tag in ERB; the compiler of
    # another handler may end it at the tag. So the code is carved only up
    # to the end of the span the comment starts in, and the Ruby of a later
    # tag on the line stays code.
    # @rbs comments: Array[Prism::Comment]
    # @rbs shift: Integer
    def uncomment(comments, shift) #: void
      holes = comments.filter_map do |comment|
        from = comment.location.start_offset + shift
        span = @code.find { |a, b| from >= a && from < b } or next
        [from, [comment.location.end_offset + shift, span[1]].min] #: [Integer, Integer]
      end
      @code = carve(@code, holes)
    end

    # The literals and the calls of a tree, at their places in the text.
    # @rbs node: Prism::Node
    # @rbs shift: Integer
    def parsed(node, shift) #: void
      case node
      when Prism::StringNode, Prism::XStringNode, Prism::RegularExpressionNode
        loc = node.content_loc
        @literals << [loc.start_offset + shift, loc.end_offset + shift, node.unescaped]
      when Prism::SymbolNode
        loc = node.value_loc
        @literals << [loc.start_offset + shift, loc.end_offset + shift, node.unescaped] if loc
      when Prism::CallNode
        loc = node.message_loc
        @calls[loc.start_offset + shift] = node.name if loc
      when Prism::AssocNode
        # The key has no value of its own, so the word is the call.
        if node.value.is_a?(Prism::ImplicitNode)
          @shorthands << node.location.start_offset + shift
          return parsed(node.value, shift)
        end
      end
      node.compact_child_nodes.each { parsed(_1, shift) }
    end

    # The literals the lexer sees in Ruby that does not parse. A label
    # (`index:`) is a symbol.
    # @rbs code: String
    # @rbs shift: Integer
    def lexed(code, shift) #: void
      tokens = Prism.lex(code.dup.force_encoding(Encoding::UTF_8)).value.map(&:first)
      tokens.each_with_index do |token, i|
        next unless %i[STRING_CONTENT LABEL].include?(token.type)
        loc = token.location
        value = token.value.to_s
        if token.type == :LABEL
          value = value.delete_suffix(":")
          # With no value behind it, the word is a call too.
          if ENDS.include?(tokens[i + 1]&.type)
            @shorthands << loc.start_offset + shift
            next
          end
        end
        @literals << [loc.start_offset + shift, loc.end_offset + shift, value]
      end
    end

    # Slim and Haml put Ruby on lines that start with a marker, after a
    # tag's `=`, in attributes, and inside `#{}`. A tag line whose rest
    # holds no `=` and no bracket is text; any other tag line is unknown.
    # @rbs syntax: Symbol
    def read_indented(syntax) #: void
      block = nil #: [Integer, Symbol]?
      continued = false
      offset = 0
      @text.each_line do |raw|
        line_start = offset
        offset += raw.bytesize
        body = raw.chomp
        indent = body[/\A[ \t]*/n].to_s.bytesize
        rest = body.byteslice(indent, body.bytesize - indent).to_s
        at = line_start + indent
        next if rest.empty?
        if continued
          @code << [at, at + rest.bytesize]
          continued = rest.end_with?(",", "\\")
          next
        end
        if block && indent > block[0]
          case block[1]
          when :comment then nil
          else interpolated(at, rest)
          end
          next
        end
        block = nil
        mode = syntax == :slim ? slim_line(at, rest) : haml_line(at, rest)
        if mode == :code_line
          continued = rest.end_with?(",", "\\")
        elsif mode.is_a?(Symbol) && mode != :line
          block = [indent, mode]
        end
      end
    end

    # @rbs at: Integer
    # @rbs rest: String
    def slim_line(at, rest) #: Symbol
      case rest
      when /\A[|']/n then interpolated(at, rest)
                          return :text
      when %r{\A/}n then return :comment
      when /\A(-|==?)/n
        marker = Regexp.last_match(0).to_s.bytesize
        @code << [at + marker, at + rest.bytesize]
        return :code_line
      when /\A</n, /\Adoctype\b/n then interpolated(at, rest)
      when /\A:[a-z]/n then return :text
      else tag_line(at, rest, /\A(?:[A-Za-z][\w:-]*)?(?:[.#][\w-]+)*/n)
      end
      :line
    end

    # @rbs at: Integer
    # @rbs rest: String
    def haml_line(at, rest) #: Symbol
      case rest
      when /\A-#/n then return :comment
      when %r{\A/}n, /\A!!!/n, /\A\\/n then interpolated(at, rest)
      when /\A(-|!==?|&=|=|~)/n
        marker = Regexp.last_match(0).to_s.bytesize
        @code << [at + marker, at + rest.bytesize]
        return :code_line
      when /\A:[a-z]/n then return :text
      when /\A(%[\w:-]+|[.#][\w-])/n then tag_line(at, rest, /\A(?:%[\w:-]+)?(?:[.#][\w-]+)*/n)
      else interpolated(at, rest)
      end
      :line
    end

    # @rbs at: Integer
    # @rbs rest: String
    # @rbs head: Regexp
    def tag_line(at, rest, head) #: void
      size = rest[head].to_s.bytesize
      if size.zero?
        @unknown << [at, at + rest.bytesize]
        return
      end
      tail = rest.byteslice(size, rest.bytesize - size).to_s
      lead = tail[/\A[<>]*/n].to_s.bytesize
      after = tail.byteslice(lead, tail.bytesize - lead).to_s
      from = at + size + lead
      if after.empty? || after.start_with?("/")
        nil
      elsif (marker = after[/\A ?(?:==?|!==?|&=|~)/n])
        @code << [from + marker.bytesize, from + after.bytesize]
      elsif after.start_with?(" ") && !after.gsub(/#\{[^}]*\}/n, "").match?(/[=(\[{]/n)
        interpolated(from, after)
      else
        @unknown << [from, from + after.bytesize]
      end
    end

    # Text, with Ruby inside each `#{}`.
    # @rbs at: Integer
    # @rbs text: String
    def interpolated(at, text) #: void
      text.scan(/#\{([^}]*)\}/n) do
        md = Regexp.last_match or next
        @code << [at + md.begin(1).to_i, at + md.end(1).to_i]
      end
    end
  end
end
