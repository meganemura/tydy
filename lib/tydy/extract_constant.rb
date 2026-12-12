# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # A literal on one line given a name in its class: `NAME = literal` goes
  # at the top of the class body, its type goes in the class's RBS, and the
  # literal becomes NAME. A constant is one object, so a string is
  # extracted only from a file that freezes its string literals, where the
  # literal was one object already. The new name must name nothing the
  # project or its libraries declare, so no reference that resolves today
  # resolves to the new constant.
  class ExtractConstant < Constant
    # The literals whose value is the same wherever they are read, with
    # the class RBS names them by.
    TYPES = {
      Prism::IntegerNode => "Integer", Prism::FloatNode => "Float", Prism::SymbolNode => "Symbol", Prism::StringNode => "String"
    }.freeze #: Hash[Class, String]
    # Calls in a method body that name a method or an instance variable by
    # a symbol, which the type checker and rbs-inline read as a literal.
    NAMING = %i[send public_send __send__ respond_to? method public_method instance_method define_method alias_method
      instance_variable_get instance_variable_set instance_variable_defined? remove_method undef_method].freeze #: Array[Symbol]

    # @rbs @path: String
    # @rbs @line: Integer
    # @rbs @text: String
    # @rbs @owner: RBS::TypeName?

    # @rbs calls: Calls
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs path: String
    # @rbs line: Integer
    # @rbs text: String
    # @rbs new: String
    def initialize(calls, source, hierarchy, path:, line:, text:, new:) #: void
      @path = path
      @line = line
      @text = text
      @owner = nil
      super(calls, source, hierarchy, old: new, new: new)
    end

    def target #: String
      @owner ? "#{@owner}::#{@new}" : @new
    end

    private

    def plan #: void
      return refuse(@path, @line, "#{@new} is not a constant name") unless @new.match?(/\A[A-Z][A-Za-z0-9_]*\z/)
      return unless free?
      found = literal or return
      node, klass, owner = found
      @owner = owner
      if @source.syntax_observed?(@path, node)
        return refuse(@path, @line, "defined? observes the literal before it becomes a constant", "leave the literal inside defined?")
      end
      if node.is_a?(Prism::StringNode) && !node.frozen?
        return refuse(@path, 1, "#{@path} does not freeze its string literals, so each read of the literal is another string",
          "add # frozen_string_literal: true to it")
      end
      type = TYPES.fetch(node.class)
      assignment(klass, type) or return
      declaration(owner, type) or return
      @edits << Rename::Edit.new(path: @path, from: node.location.start_offset, to: node.location.end_offset, text: @new, why: "reference")
      unread
    end

    # The one literal on the line whose text is the given text, the class
    # body it is in, and that class as RBS names it.
    def literal #: [Prism::Node, Prism::ClassNode | Prism::ModuleNode, RBS::TypeName]?
      hits = [] #: Array[[Prism::Node, (Prism::ClassNode | Prism::ModuleNode)?, RBS::TypeName?]]
      named = [] #: Array[Prism::Node]
      # @type var find: ^(Prism::Node, RBS::Resolver::context, (Prism::ClassNode | Prism::ModuleNode)?, RBS::TypeName?, bool) -> void
      find = ->(node, context, klass, owner, in_def) do
        case node
        when Prism::ClassNode, Prism::ModuleNode
          inner = defined_name(node.constant_path, context)
          node.body && find.call(node.body, [context, inner || false], node, inner, false)
          next
        when Prism::SingletonClassNode
          node.body && find.call(node.body, context, nil, nil, false)
          next
        end
        if node.location.start_line == @line && node.slice == @text && TYPES.key?(node.class) && opened?(node)
          hits << [node, klass, owner]
        end
        if node.is_a?(Prism::CallNode) && (!in_def || NAMING.include?(node.name) || %w[Data Struct].include?(node.receiver&.slice))
          named.concat(Array(node.arguments&.arguments).grep(Prism::SymbolNode))
        end
        inner_def = in_def || node.is_a?(Prism::DefNode)
        node.compact_child_nodes.each { find.call(_1, context, klass, owner, inner_def) }
      end
      find.call(@source.tree(@path).value, nil, nil, nil, false)
      return refuse(@path, @line, "no literal on line #{@line} reads #{@text}", "give an integer, a float, a symbol, or a string exactly as written") if hits.empty?
      return refuse(@path, @line, "#{@text} occurs #{hits.size} times on line #{@line}", "extract by hand") if hits.size > 1
      node, klass, owner = hits.fetch(0)
      if named.any? { _1.equal?(node) }
        return refuse(@path, @line, "#{@text} names a method or a member there, which tools read by the literal", "leave it as it is")
      end
      return refuse(@path, @line, "the literal is not in the body of a class or a module", "put it in one first") unless klass
      return refuse(@path, @line, "the RBS does not know the class the literal is in", "declare the class") unless owner
      [node, klass, owner]
    end

    # A literal written with its own quotes or colon: the words of `%w[]`
    # and the key of `key:` are not.
    # @rbs node: Prism::Node
    def opened?(node) #: bool
      case node
      when Prism::StringNode, Prism::SymbolNode then !node.opening_loc.nil? && !node.closing_loc.then { _1&.slice == ":" }
      else true
      end
    end

    # `NAME = literal` on the line after the class's header, with a blank
    # line after it, and its `#:` type in an rbs-inline file.
    # @rbs klass: Prism::ClassNode | Prism::ModuleNode
    # @rbs type: String
    def assignment(klass, type) #: bool
      text = @source.text(@path)
      header = klass.is_a?(Prism::ClassNode) && klass.superclass ? klass.superclass : klass.constant_path
      stop = text.index("\n", header.location.end_offset) or return !!refuse(@path, klass.location.start_line, "the class has no body on lines of its own")
      rest = text.byteslice(header.location.end_offset, stop - header.location.end_offset).to_s.strip
      unless rest.empty? || rest.start_with?("#")
        return !!refuse(@path, klass.location.start_line, "the class's header shares its line with other code", "put the body on lines of its own")
      end
      line_start = (text.byteslice(0, klass.location.start_offset).to_s.rindex("\n") || -1) + 1
      indent = text.byteslice(line_start, klass.location.start_offset - line_start).to_s[/\A[ \t]*/].to_s + "  "
      comment = text.include?("rbs_inline: enabled") ? " #: #{type}" : ""
      blank = text.byteslice(stop + 1, 1) == "\n" ? "" : "\n"
      @edits << Rename::Edit.new(path: @path, from: stop + 1, to: stop + 1, text: "#{indent}#{@new} = #{@text}#{comment}\n#{blank}", why: "def")
      true
    end

    # `NAME: Type` on the line after the header of the class's declaration
    # in the project's RBS.
    # @rbs owner: RBS::TypeName
    # @rbs type: String
    def declaration(owner, type) #: bool
      entry = @env.class_decls[owner] or return !!refuse(@path, @line, "the RBS does not know #{owner}")
      own = @own_sig.map { File.expand_path(_1, @source.root) }
      mine = entry.each_decl.select { own.include?(File.expand_path(_1.location&.buffer&.name.to_s, @source.root)) }
      # rbs-inline writes the class of each Ruby file into the signature file of that name.
      decl = mine.find { File.basename(_1.location&.buffer&.name.to_s, ".rbs") == File.basename(@path, ".rb") } || mine.first
      location = decl&.location #: untyped
      return !!refuse(@path, @line, "#{owner} is declared by a library, which tydy does not change") unless location
      path = relative(location.buffer.name.to_s)
      text = File.binread(File.join(@source.root, path))
      name_end = location[:name]&.end_pos or return !!refuse(path, location.start_line, "the declaration of #{owner} has no name in its text")
      stop = text.index("\n", name_end) or return !!refuse(path, location.start_line, "the declaration of #{owner} has no body")
      line_start = (text.byteslice(0, location.start_pos).to_s.rindex("\n") || -1) + 1
      indent = text.byteslice(line_start, location.start_pos - line_start).to_s[/\A[ \t]*/].to_s + "  "
      @edits << Rename::Edit.new(path: path, from: stop + 1, to: stop + 1, text: "#{indent}#{@new}: #{type}\n", why: "signature")
      true
    end
  end
end
