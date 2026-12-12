# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # A constant whose value is a literal, put in place of every reference
  # that resolves to it, with its assignment and its RBS declaration
  # removed. References are found the way a constant's rename finds them.
  # A literal that reads the same object wherever it is written (a number,
  # a symbol, nil, true, false) goes anywhere; a string goes only where
  # every file involved freezes its string literals, because a constant's
  # string is one object and each literal makes another.
  class InlineConstant < Constant
    # @rbs @assignments: Array[[String, Prism::ConstantWriteNode]]
    # @rbs @references: Array[[String, Prism::Node]]

    SAME = [Prism::IntegerNode, Prism::FloatNode, Prism::SymbolNode, Prism::NilNode, Prism::TrueNode,
      Prism::FalseNode].freeze #: Array[Class]

    # @rbs calls: Calls
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs old: String
    def initialize(calls, source, hierarchy, old:) #: void
      @assignments = []
      @references = []
      super(calls, source, hierarchy, old: old, new: "")
    end

    private

    def plan #: void
      if @env.class_decls.key?(@old)
        return refuse("", 0, "#{@old} is a class or a module", "inline a constant that holds a value")
      end
      entry = @env.constant_decls.fetch(@old, nil)
      return refuse("", 0, "#{@old} has no constant declaration in the RBS") unless entry
      location = entry.decl.location or return refuse("", 0, "the declaration of #{@old} has no place in a file")
      sig = relative(location.buffer.name.to_s)
      unless @own_sig.any? { File.expand_path(_1, @source.root) == File.expand_path(sig, @source.root) }
        return refuse(sig, location.start_line, "#{@old} is declared by a library, which tydy does not change")
      end
      @read.each { ruby(_1) }
      @edits.each { refuse(_1.path, line_at(_1.path, _1.from), "#{name} is named by a literal there, which inlining cannot carry") }
      @edits.clear
      unread
      return unless blockers.empty?
      return refuse("", 0, "#{@old} is set #{@assignments.size} times in the project's Ruby") unless @assignments.size == 1
      path, assignment = @assignments.fetch(0)
      value = assignment.value
      return unless literal?(path, value)
      remove_statement(path, assignment)
      @references.each { |file, node| @edits << Rename::Edit.new(path: file, from: node.location.start_offset, to: node.location.end_offset, text: value.slice, why: "reference") }
      if value.is_a?(Prism::StringNode) && !strings_preserved?(value)
        @edits.clear
        return
      end
      remove_signature(sig, entry.decl, location)
    end

    # Each resolved write and read, kept whole: a path such as Rate::FULL
    # becomes the literal, not Rate:: and the literal.
    # @rbs path: String
    # @rbs node: Prism::Node
    # @rbs context: RBS::Resolver::context
    def reference(path, node, context) #: void
      count = @edits.size
      super
      return if @edits.size == count
      @edits.pop
      if @source.syntax_observed?(path, node)
        return refuse(path, node.location.start_line, "defined? observes #{name} before it becomes a literal", "keep the constant and its defined? check")
      end
      case node
      when Prism::ConstantWriteNode
        @assignments << [path, node]
      when Prism::ConstantReadNode, Prism::ConstantPathNode
        @references << [path, node]
      else
        refuse(path, node.location.start_line, "#{node.slice} writes #{name} in a way inlining cannot carry")
      end
    end

    # @rbs path: String
    # @rbs value: Prism::Node
    def literal?(path, value) #: bool
      return true if SAME.any? { value.is_a?(_1) }
      unless value.is_a?(Prism::StringNode) && !value.heredoc?
        return !!refuse(path, value.location.start_line, "#{value.slice} is not a literal that reads the same wherever it is written")
      end
      return true if value.frozen?
      !!refuse(path, 1, "#{path} does not freeze its string literals, so the string would be another object there",
        "add # frozen_string_literal: true to it")
    end

    # Parse once per receiving file. The offsets must account for removing
    # the assignment as well as earlier references in the same file.
    # @rbs value: Prism::StringNode
    def strings_preserved?(value) #: bool
      @edits.group_by(&:path).each do |path, edits|
        next unless edits.any? { _1.why == "reference" }
        text = @source.text(path).dup
        offsets = {} #: Hash[Integer, Prism::StringNode]
        shift = 0
        edits.sort_by(&:from).each do |edit|
          start = edit.from + shift
          text[start, edit.to - edit.from] = edit.text.b
          offsets[start] = value if edit.why == "reference"
          shift += edit.text.bytesize - (edit.to - edit.from)
        end
        next if Source.strings_match?(path, text, offsets)
        return !!refuse(path, 1, "inlining in #{path} would not preserve the frozen string literal",
          "keep the constant or match the string freezing and encoding of its source file")
      end
      true
    end

    # @rbs path: String
    # @rbs node: Prism::ConstantWriteNode
    def remove_statement(path, node) #: void
      text = @source.text(path)
      from = start_of_line(text, node.location.start_offset)
      to = text.index("\n", node.location.end_offset)
      to = to ? to + 1 : text.bytesize
      unless text.byteslice(from, node.location.start_offset - from).to_s.strip.empty? && text.byteslice(node.location.end_offset, to - node.location.end_offset).to_s.strip.then { _1.empty? || _1.start_with?("#") }
        return refuse(path, node.location.start_line, "the assignment shares its line with other code")
      end
      remove_lines(path, from, to, "def")
    end

    # RBS positions count characters. Whole-line removal uses bytes and
    # must leave any adjacent declaration intact, even if no Ruby reads it.
    # @rbs path: String
    # @rbs decl: RBS::AST::Declarations::Constant | RBS::AST::Ruby::Declarations::ConstantDecl
    # @rbs location: RBS::Location
    def remove_signature(path, decl, location) #: String?
      text = @source.text(path)
      at = @source.offset(path, location.start_line, location.start_column)
      from = at
      # Only cut metadata attached to this declaration by the RBS parser.
      # A move needs the original spelling and order, including delimiters.
      annotations = decl.is_a?(RBS::AST::Declarations::Constant) ? decl.annotations : [] #: Array[RBS::AST::Annotation]
      [decl.comment, *annotations].compact.reverse_each do |part|
        loc = part.location
        last = loc && @source.offset(path, loc.end_line, loc.end_column)
        unless loc && last && last <= from && text.byteslice(last, from - last).to_s.strip.empty?
          @edits.clear
          return refuse(path, location.start_line, "the RBS metadata for #{@old} has no separate, contiguous range",
            "place its comment and annotations directly above the declaration")
        end
        from = @source.offset(path, loc.start_line, loc.start_column)
      end
      to = @source.offset(path, location.end_line, location.end_column)
      first = start_of_line(text, from)
      last = text.index("\n", to) || text.bytesize
      tail = text.byteslice(to, last - to).to_s.strip
      unless text.byteslice(first, from - first).to_s.strip.empty? && (tail.empty? || tail.start_with?("#"))
        @edits.clear
        return refuse(path, location.start_line, "the RBS declaration of #{@old} shares its line with other text",
          "put the declaration on a line of its own")
      end
      remove_lines(path, from, to, "signature")
      text.byteslice(from, at - from).to_s.force_encoding(Encoding::UTF_8)
    end

    # Removes the selected lines and a blank line below when one is
    # above too. Only Ruby scans for leading comments. In RBS a line
    # starting with # can be part of the preceding member's literal.
    # @rbs path: String
    # @rbs from: Integer
    # @rbs to: Integer
    # @rbs why: String
    def remove_lines(path, from, to, why) #: void
      text = File.binread(File.join(@source.root, path))
      from = start_of_line(text, from)
      newline = text.index("\n", to - 1)
      to = newline ? newline + 1 : text.bytesize
      # Leading Ruby comments can control the whole file's encoding and
      # literal freezing. A top-level assignment must leave them in place.
      first = why == "def" ? @source.tree(path).value.statements.body.first : nil
      while why == "def" && from.positive?
        above = start_of_line(text, from - 1)
        break if first && above < first.location.start_offset
        break unless text.byteslice(above, from - above).to_s.strip.start_with?("#")
        from = above
      end
      blank_above = from >= 2 && text.byteslice(from - 2, 2) == "\n\n"
      to += 1 if blank_above && text.byteslice(to, 1) == "\n"
      @edits << Rename::Edit.new(path: path, from: from, to: to, text: "", why: why)
    end

    # @rbs text: String
    # @rbs offset: Integer
    def start_of_line(text, offset) #: Integer
      (text.byteslice(0, offset).to_s.rindex("\n") || -1) + 1
    end

    # @rbs path: String
    # @rbs offset: Integer
    def line_at(path, offset) #: Integer
      File.binread(File.join(@source.root, path)).byteslice(0, offset).to_s.count("\n") + 1
    end
  end
end
