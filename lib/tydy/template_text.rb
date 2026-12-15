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
  # treats as Ruby.
  class TemplateText
    # @rbs @path: String
    # @rbs @text: String
    # @rbs @code: Array[[Integer, Integer]]
    # @rbs @unknown: Array[[Integer, Integer]]
    # @rbs @locals: Hash[Integer, Symbol]

    Spelling = Data.define(:from, :to, :line, :kind)

    # @rbs path: String
    # @rbs text: String
    def initialize(path, text) #: void
      @path = path
      @text = text.b
      @code = []
      @unknown = []
      @locals = {}
      case File.extname(path).delete_prefix(".")
      when "erb" then read_erb
      when "jbuilder", "builder" then read_ruby
      when "slim" then read_indented(:slim)
      when "haml" then read_indented(:haml)
      else @unknown << [0, @text.bytesize]
      end
    end

    # Each spelling of the name, with its line and its kind: :text,
    # :local, :code, or :unknown.
    # @rbs bare: String
    def spellings(bare) #: Array[Spelling]
      word = /(?<![A-Za-z0-9_@$:])#{Regexp.escape(bare)}(?![A-Za-z0-9_])/n
      found = [] #: Array[Spelling]
      @text.scan(word) do
        md = Regexp.last_match or next
        from = md.begin(0).to_i
        found << Spelling.new(from: from, to: from + bare.bytesize, line: @text.byteslice(0, from).to_s.count("\n") + 1, kind: kind_at(from, bare))
      end
      found
    end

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
    def kind_at(at, bare) #: Symbol
      return :local if @locals[at] == bare.to_sym
      return :code if @code.any? { |from, to| at >= from && at < to }
      return :unknown if @unknown.any? { |from, to| at >= from && at < to }
      :text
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
          next [[from, to]] if hole_to <= from || hole_from >= to
          pieces = [[from, hole_from], [hole_to, to]] #: Array[[Integer, Integer]]
          pieces.select { |a, b| b > a }
        end
      end
    end

    # A program that does not parse says nothing about its locals, so
    # every spelling in it stays code.
    # @rbs program: String
    def find_locals(program) #: void
      result = Prism.parse(program.dup.force_encoding(Encoding::UTF_8))
      return unless result.errors.empty?
      TemplateText.locals(result.value).each { |loc, name| @locals[loc.start_offset] = name }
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
