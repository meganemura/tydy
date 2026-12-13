# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # A local variable set once, with its value put where it is read and the
  # assignment removed. Prism alone decides it: the value runs later after
  # the change, and maybe more than once, so tydy writes it only when that
  # cannot be told apart. An inert value may be read any number of
  # times. Other values must be read once, in the next statement, where
  # nothing else runs before the read. After writing, the checker compares
  # the observed calls and diagnostics.
  class InlineLocal
    # Simple syntax. Strings, locals and constant paths need additional checks before repetition.
    INERT = [Prism::IntegerNode, Prism::FloatNode, Prism::StringNode, Prism::SymbolNode, Prism::NilNode,
      Prism::TrueNode, Prism::FalseNode, Prism::SelfNode, Prism::ConstantReadNode, Prism::ConstantPathNode,
      Prism::LocalVariableReadNode].freeze #: Array[Class]

    # Nodes that may skip, repeat, or delay what is under them.
    FLOW = [Prism::BlockNode, Prism::LambdaNode, Prism::IfNode, Prism::UnlessNode, Prism::WhileNode,
      Prism::UntilNode, Prism::ForNode, Prism::AndNode, Prism::OrNode, Prism::CaseNode, Prism::CaseMatchNode,
      Prism::BeginNode, Prism::RescueModifierNode, Prism::DefNode, Prism::CallOrWriteNode,
      Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode, Prism::InstanceVariableOrWriteNode,
      Prism::InstanceVariableAndWriteNode, Prism::IndexOrWriteNode, Prism::IndexAndWriteNode].freeze #: Array[Class]

    LOCATION_QUERIES = (InlineCall::STACK + %i[source_location const_source_location]).freeze #: Array[Symbol]

    LOCATION_PROTOCOL = %i[method source_location method_missing respond_to_missing?].freeze #: Array[Symbol]
    DYNAMIC_BINDINGS = (InlineCall::LOOKUP + %i[send __send__ public_send delegate delegate_missing_to
      def_delegator def_delegators]).freeze #: Array[Symbol]
    ACCESSORS = %i[attr attr_reader attr_writer attr_accessor].freeze #: Array[Symbol]

    # @rbs @source: Source
    # @rbs @path: String
    # @rbs @line: Integer
    # @rbs @name: String
    # @rbs @location_methods: Hash[Symbol, String]
    # @rbs @constant_queries: Hash[[Array[Symbol], Symbol, bool], String]
    # @rbs @constant_locations: Hash[[Array[Symbol], Symbol, bool], [String, Prism::Location]]

    attr_reader :edits #: Array[Rename::Edit]
    attr_reader :blockers #: Array[Rename::Blocker]

    # @rbs source: Source
    # @rbs path: String
    # @rbs line: Integer
    def initialize(source, path, line) #: void
      @source = source
      @path = path
      @line = line
      @name = ""
      @location_methods = {}
      @constant_queries = {}
      @constant_locations = {}
      @edits = []
      @blockers = []
      plan
    end

    def name #: String
      @name
    end

    def ok? #: bool
      blockers.empty?
    end

    # Writes the edits, and gives back the file's text before them.
    def write #: Hash[String, String]
      full = File.join(@source.root, @path)
      text = File.binread(full)
      raise Error, "#{@path} changed since the local edit was planned" unless text == @source.text(@path)
      File.binwrite(full, edited(text, ordered_edits))
      { @path => text }
    end

    private

    def plan #: void
      found = assignment or return refuse("no statement on this line sets a local variable", "point at a line that is only `name = value`")
      write_node, statements, scope = found
      @name = write_node.name.to_s
      writes, reads = uses(scope, write_node.name)
      return refuse("#{@name} is set #{writes.size} times", "inline only a local set once") unless writes == [write_node]
      return refuse("nothing reads #{@name}") if reads.empty?
      value = write_node.value
      return refuse("the value holds a heredoc, whose body cannot move with it", "inline by hand") if heredoc?(value)
      return refuse("#{@name} is read before it is set") if reads.any? { _1.location.start_offset < write_node.location.end_offset }
      assertions = assertion_comments
      assertion = trailing_type_assertion(value, assertions)
      annotation = trailing_type_argument(value) || assertion
      unless preserves_type_arguments?(value, reads)
        return refuse("inlining could change where explicit type arguments attach", "keep the local assignment or move the type arguments by hand")
      end
      unless preserves_assertions?(write_node, value, reads, assertions)
        return refuse("inlining could change where a type assertion attaches", "keep the local assignment or move the type assertion by hand")
      end
      if !value.is_a?(Prism::LocalVariableReadNode) && reads.any? { @source.syntax_observed?(@path, _1) }
        return refuse("defined? observes #{@name} as a local variable and may skip its value", "keep the local assignment before defined?")
      end
      if reads.any? { skipped_by_nil?(statements, _1, value) }
        return refuse("&. may skip the value of #{@name} when the receiver is nil", "keep the assignment before the call")
      end
      if (hazard = line_observation)
        return refuse(hazard, "keep the source line positions unchanged")
      end
      if inert?(value, scope)
        reads.each { replace(_1, value) }
      else
        index = statements.body.index(write_node).to_i
        following = statements.body[index + 1]
        read = reads.fetch(0)
        unless reads.size == 1 && following && first_to_run?(following, read, scope)
          if value.is_a?(Prism::ConstantPathNode)
            return refuse("inlining #{@name} may repeat or move evaluation of the constant's parent", "keep the local or read it once at the start of the next statement")
          end
          if value.is_a?(Prism::StringNode)
            return refuse("inlining #{@name} may create a different string at each read", "keep the local or read it once at the start of the next statement")
          end
          return refuse("#{@name} is read #{reads.size} times, and its value runs code", "set its value to an inert one first, or read it once") unless reads.size == 1
          return refuse("the value runs code, and other code runs between the assignment and the read", "move the read up, or inline by hand")
        end
        suffix = ""
        if annotation
          if @source.text(@path).include?("\r\n")
            if assertion
              return refuse("cannot verify a moved type assertion in a CRLF source file", "keep the local assignment or convert the source file to LF")
            end
            return refuse("cannot verify a moved type argument in a CRLF source file", "keep the local assignment or convert the source file to LF")
          end
          unless type_argument_destination?(read, following, statements, scope)
            if assertion
              return refuse("cannot preserve the type assertion during inlining", "keep the expression and its type assertion together")
            end
            return refuse("cannot preserve the explicit type arguments during inlining", "keep the call and its type annotation together")
          end
          suffix = @source.text(@path).byteslice(value.location.end_offset...annotation.end_offset).to_s
        end
        replace(read, value, suffix: suffix)
      end
      remove(write_node, through: annotation&.end_offset)
      check_source_lines
    end

    # A direct Method query can use any runtime receiver. Preserve every
    # matching declaration in the edited file when only plain definitions
    # can supply its location.
    def line_observation #: String?
      @source.ruby_paths_with(@path).each do |path|
        text = @source.text(path)
        next unless LOCATION_QUERIES.any? { text.include?(_1.to_s) }
        observer = @source.tree(path).value.breadth_first_search do |node|
          next false unless node.is_a?(Prism::CallNode) && LOCATION_QUERIES.include?(node.name)
          if (name = direct_location_method(node))
            @location_methods[name] ||= path
            false
          elsif (key = ConstantLocation.direct_query(node))
            @constant_queries[key] ||= path
            false
          else
            true
          end
        end
        return "#{observer.name} in #{path} can observe a moved source line" if observer.is_a?(Prism::CallNode)
      end
      if !@location_methods.empty? && !plain_location_methods?
        return "cannot identify the declaration for source_location in #{@location_methods.values.fetch(0)}"
      end
      return if @constant_queries.empty?

      locations = ConstantLocation.new(@source, @path)
      @constant_queries.each do |key, path|
        declaration = locations.declaration(key)
        unless declaration
          if (split = locations.prepend_split(key))
            get_owner, loc_owner = split
            return "cannot identify the declaration for const_source_location in #{path} " \
              "(const_get selects #{get_owner}, const_source_location selects #{loc_owner})"
          end
          if (owner = locations.include_agreement(key))
            return "cannot identify the declaration for const_source_location in #{path} " \
              "(const_get selects #{owner}, const_source_location selects #{owner})"
          end
          return "cannot identify the declaration for const_source_location in #{path}"
        end
        @constant_locations[key] = declaration
      end
      nil
    end

    # @rbs query: Prism::CallNode
    def direct_location_method(query) #: Symbol?
      return unless query.name == :source_location && !query.block && !query.arguments
      reference = query.receiver
      return unless reference.is_a?(Prism::CallNode) && reference.name == :method && !reference.block &&
        (reference.receiver.nil? || reference.receiver.is_a?(Prism::SelfNode))

      args = reference.arguments&.arguments
      return unless args&.one? && (name = args.first).is_a?(Prism::SymbolNode)
      name.unescaped.to_sym
    end

    # An alias, a generated definition or a replaced reflection method
    # can give a Method object a location outside the direct def inventory.
    def plain_location_methods? #: bool
      names = @location_methods.keys
      protected_names = names + LOCATION_PROTOCOL
      defined = Set.new #: Set[Symbol]
      @source.ruby_paths_with(@path).each do |path|
        dynamic = @source.tree(path).value.breadth_first_search do |node|
          case node
          when Prism::DefNode
            defined.add(node.name)
            LOCATION_PROTOCOL.include?(node.name)
          when Prism::AliasMethodNode
            true
          when Prism::CallNode
            DYNAMIC_BINDINGS.include?(node.name) ||
              (ACCESSORS.include?(node.name) && unknown_location_accessor?(node, protected_names))
          else
            false
          end
        end
        return false if dynamic
      end
      names.all? { defined.include?(_1) }
    end

    # @rbs node: Prism::CallNode
    # @rbs names: Array[Symbol]
    def unknown_location_accessor?(node, names) #: bool
      return true if node.block
      args = node.arguments&.arguments
      return true unless args
      args.any? do |arg|
        !arg.is_a?(Prism::SymbolNode) || names.include?(arg.unescaped.to_sym) || names.include?("#{arg.unescaped}=".to_sym)
      end
    end

    def ordered_edits #: Array[Rename::Edit]
      edits.sort_by { [-_1.from, -_1.to] }
    end

    # @rbs text: String
    # @rbs ordered: Array[Rename::Edit]
    def edited(text, ordered) #: String
      out = text.b
      ordered.each { |edit| out[edit.from...edit.to] = edit.text.b }
      out
    end

    # @rbs root: Prism::Node
    def source_lines(root) #: Array[Prism::Location]
      lines = [] #: Array[Prism::Location]
      nodes = [root] #: Array[Prism::Node]
      while (node = nodes.pop)
        lines << node.location if node.is_a?(Prism::SourceLineNode)
        nodes.concat(node.compact_child_nodes)
      end
      lines
    end

    # Apply the edits in write order. An unchanged token in a suffix
    # moves by the replacement's byte difference. A token crossing the
    # edited interval needs a separate argument about what was copied.
    # @rbs loc: Prism::Location
    # @rbs ordered: Array[Rename::Edit]
    def transport_line(loc, ordered) #: Integer?
      offset = loc.start_offset
      ordered.each do |edit|
        if edit.to <= offset
          offset += edit.text.bytesize - (edit.to - edit.from)
        elsif edit.from < offset + loc.length
          return
        end
      end
      offset
    end

    # @rbs root: Prism::Node
    def method_lines(root) #: Hash[Symbol, Array[Prism::Location]]
      lines = {} #: Hash[Symbol, Array[Prism::Location]]
      return lines if @location_methods.empty?

      root.breadth_first_search do |node|
        if node.is_a?(Prism::DefNode) && @location_methods.key?(node.name)
          (lines[node.name] ||= []) << node.def_keyword_loc
        end
        false
      end
      lines
    end

    # @rbs before: Array[Prism::Location]
    # @rbs after: Array[Prism::Location]
    # @rbs ordered: Array[Rename::Edit]
    def preserves_source_lines?(before, after, ordered) #: bool
      return false unless before.size == after.size
      expected = after.to_h { [_1.start_offset, _1.start_line] }
      before.all? { |loc| (offset = transport_line(loc, ordered)) && expected[offset] == loc.start_line }
    end

    def check_source_lines #: void
      return unless ok?
      root = @source.tree(@path).value
      before = source_lines(root)
      methods = method_lines(root)
      return if before.empty? && @location_methods.empty? && @constant_queries.empty?

      ordered = ordered_edits
      candidate = Prism.parse(edited(@source.text(@path), ordered), filepath: @path)
      unless candidate.success?
        edits.clear
        refuse("cannot verify source locations in the edited Ruby", "keep the original expression in place")
        return
      end
      unless preserves_source_lines?(before, source_lines(candidate.value), ordered)
        edits.clear
        refuse("__LINE__ could change when source lines move", "keep the source line positions unchanged")
        return
      end
      after_methods = method_lines(candidate.value)
      moved = @location_methods.keys.find do |name|
        !preserves_source_lines?(methods.fetch(name, []), after_methods.fetch(name, []), ordered)
      end
      if moved
        edits.clear
        refuse("source_location in #{@location_methods.fetch(moved)} can observe a moved source line", "keep the source line positions unchanged")
        return
      end
      check_constant_lines(candidate.value, ordered)
    end

    # @rbs candidate: Prism::ProgramNode
    # @rbs ordered: Array[Rename::Edit]
    def check_constant_lines(candidate, ordered) #: void
      return if @constant_locations.empty?

      after_locations = ConstantLocation.new(@source, @path, candidate: candidate)
      @constant_locations.each do |key, (path, before)|
        after = after_locations.declaration(key)
        # @type var path_edits: Array[Rename::Edit]
        path_edits = path == @path ? ordered : []
        next if after && after.first == path && preserves_source_lines?([before], [after.last], path_edits)

        edits.clear
        refuse("const_source_location in #{@constant_queries.fetch(key)} can observe a moved source line", "keep the source line positions unchanged")
        return
      end
    end

    # The assignment that is the one statement on the line, with its list of
    # statements and the scope (def, block, or file) whose local it sets.
    def assignment #: [Prism::LocalVariableWriteNode, Prism::StatementsNode, Prism::Node]?
      found = nil #: [Prism::LocalVariableWriteNode, Prism::StatementsNode, Prism::Node]?
      # @type var walk: ^(Prism::Node, Prism::Node) -> void
      walk = ->(node, scope) do
        case node
        when Prism::StatementsNode
          node.body.each do |statement|
            if statement.is_a?(Prism::LocalVariableWriteNode) && statement.location.start_line == @line && statement.depth.zero?
              found = [statement, node, scope] unless found
            end
          end
        end
        inner = node.is_a?(Prism::DefNode) || node.is_a?(Prism::BlockNode) || node.is_a?(Prism::LambdaNode) ? node : scope
        node.compact_child_nodes.each { walk.call(_1, inner) }
      end
      tree = @source.tree(@path).value
      walk.call(tree, tree)
      found
    end

    # Every write and read of the scope's local, in nested blocks too.
    # @rbs scope: Prism::Node
    # @rbs name: Symbol
    def uses(scope, name) #: [Array[Prism::Node], Array[Prism::LocalVariableReadNode]]
      writes = [] #: Array[Prism::Node]
      reads = [] #: Array[Prism::LocalVariableReadNode]
      stack = scope.compact_child_nodes.map { [_1, 0] } #: Array[[Prism::Node, Integer]]
      while (item = stack.pop)
        node, depth = item
        case node
        when Prism::LocalVariableReadNode
          reads << node if node.name == name && node.depth == depth
        when Prism::LocalVariableWriteNode, Prism::LocalVariableTargetNode, Prism::LocalVariableOperatorWriteNode,
             Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode
          writes << node if node.name == name && node.depth == depth
        when Prism::CallNode
          if node.receiver.nil? && %i[binding local_variables eval].include?(node.name)
            writes << node
          end
        when Prism::DefNode
          next
        end
        inner = depth + (node.is_a?(Prism::BlockNode) || node.is_a?(Prism::LambdaNode) ? 1 : 0)
        node.compact_child_nodes.each { stack << [_1, inner] }
      end
      [writes.sort_by { _1.location.start_offset }, reads]
    end

    # A path such as provider::Product::NAME runs provider. Its evaluation
    # must neither be repeated nor crossed by another expression.
    # @rbs node: Prism::Node
    def simple_node?(node) #: bool
      Source.simple_node?(node, INERT)
    end

    # A literal, a constant, self, or a local that nothing sets after the
    # scope's parameters, so it reads the same at the read as at the write.
    # @rbs value: Prism::Node
    # @rbs scope: Prism::Node
    def inert?(value, scope) #: bool
      return false unless simple_node?(value)
      # A block can repeat even one syntactic read. Each evaluation of a
      # mutable literal would allocate a new object and lose shared mutations.
      return value.frozen? if value.is_a?(Prism::StringNode)
      return true unless value.is_a?(Prism::LocalVariableReadNode)
      return false unless value.depth.zero?
      writes, = uses(scope, value.name)
      writes.size <= 1 && writes.all? { _1.location.end_offset <= value.location.start_offset }
    end

    # @rbs children: Array[Prism::Node]
    # @rbs target: Prism::Node
    def child_toward(children, target) #: Prism::Node?
      children.find { _1.location.start_offset <= target.location.start_offset && target.location.end_offset <= _1.location.end_offset }
    end

    # Only the receiver is unconditional. An ordinary call or parentheses
    # inside an argument do not cancel the enclosing nil check. Even a
    # simple constant lookup can raise or trigger an autoload.
    # @rbs root: Prism::Node
    # @rbs read: Prism::Node
    # @rbs value: Prism::Node
    def skipped_by_nil?(root, read, value) #: bool
      return false if simple_node?(value) && !value.is_a?(Prism::ConstantReadNode) && !value.is_a?(Prism::ConstantPathNode)
      node = root
      until node.equal?(read)
        child = child_toward(node.compact_child_nodes, read)
        return false unless child
        case node
        when Prism::CallNode, Prism::CallAndWriteNode, Prism::CallOrWriteNode, Prism::CallOperatorWriteNode,
             Prism::IndexAndWriteNode, Prism::IndexOrWriteNode, Prism::IndexOperatorWriteNode, Prism::IndexTargetNode
          return true if node.safe_navigation? && !child.equal?(node.receiver)
        end
        node = child
      end
      false
    end

    # Whether the read is the first thing in the statement that runs code:
    # on the way down to it, everything that runs before it is inert, and
    # nothing on the way may skip or repeat it.
    # @rbs statement: Prism::Node
    # @rbs read: Prism::Node
    # @rbs scope: Prism::Node
    def first_to_run?(statement, read, scope) #: bool
      # In table[key] ||= value the receiver runs once, before the
      # index and the conditional write. Only a plain local assignment
      # may wrap it. Restrict this allowance to a method's own statements,
      # since an assignment in a block could capture an outer local.
      if scope.is_a?(Prism::DefNode) && (body = scope.body).is_a?(Prism::StatementsNode) && body.body.include?(statement)
        index = statement.is_a?(Prism::LocalVariableWriteNode) ? statement.value : statement
        return true if index.is_a?(Prism::IndexOrWriteNode) && index.receiver.equal?(read)
      end

      node = statement
      until node.equal?(read)
        children = node.compact_child_nodes
        child = child_toward(children, read)
        return false unless child
        # The predicate of an if, unless, or case runs first and once; only the
        # branches may be skipped.
        condition = (node.is_a?(Prism::IfNode) || node.is_a?(Prism::UnlessNode) ||
          node.is_a?(Prism::CaseNode)) && child.equal?(node.predicate)
        return false if FLOW.any? { node.is_a?(_1) } && !condition
        before = children.take_while { !_1.equal?(child) }
        return false unless before.all? { inert_tree?(_1) }
        node = child
      end
      true
    end

    # @rbs node: Prism::Node
    def heredoc?(node) #: bool
      stack = [node] #: Array[Prism::Node]
      while (current = stack.pop)
        case current
        when Prism::StringNode, Prism::InterpolatedStringNode, Prism::XStringNode, Prism::InterpolatedXStringNode
          return true if current.opening_loc&.slice&.start_with?("<<")
        end
        current.compact_child_nodes.each { stack << _1 }
      end
      false
    end

    # @rbs node: Prism::Node
    def inert_tree?(node) #: bool
      return true if node.is_a?(Prism::ArgumentsNode) && node.arguments.all? { inert_tree?(_1) }
      simple_node?(node) || node.is_a?(Prism::InstanceVariableReadNode)
    end

    # @rbs read: Prism::LocalVariableReadNode
    # @rbs value: Prism::Node
    # @rbs suffix: String
    def replace(read, value, suffix: "") #: void
      text = value.slice
      text = "(#{text})" unless bare?(value) || (argument_call(read) && !keyword_operator?(value))
      from = @source.substitution_start(@path, read)
      text = " #{text}" if from == read.location.end_offset
      edit(from, read.location.end_offset, text + suffix, "read")
    end

    # A whole argument, or a keyword's value, of a call with parentheses:
    # the commas and the parentheses already end it.
    # @rbs read: Prism::Node
    def argument_call(read) #: Prism::CallNode?
      found = @source.tree(@path).value.breadth_first_search do |node|
        next false unless node.is_a?(Prism::CallNode) && node.closing_loc
        Array(node.arguments&.arguments).any? do |arg|
          same = ->(n) { n.location.start_offset == read.location.start_offset && n.location.end_offset == read.location.end_offset }
          same.(arg) || (arg.is_a?(Prism::KeywordHashNode) && arg.elements.any? { _1.is_a?(Prism::AssocNode) && same.(_1.value) })
        end
      end
      found if found.is_a?(Prism::CallNode)
    end

    # A trailing annotation can become active when the local read becomes a
    # call. A multiline value can move the comment away from an active call.
    # An ordinary outer selector on the same line keeps owning the comment
    # when only its direct argument changes and no other lines are added.
    # @rbs value: Prism::Node
    # @rbs reads: Array[Prism::LocalVariableReadNode]
    def preserves_type_arguments?(value, reads) #: bool
      comments = @source.tree(@path).comments.grep(Prism::InlineComment).filter_map do |comment|
        loc = comment.location
        loc if TypeArguments.payload(loc.slice)
      end
      return true if comments.empty?
      loc = value.location
      return false if comments.any? { loc.start_offset <= _1.start_offset && _1.end_offset <= loc.end_offset }
      lines = comments.map(&:start_line)
      destinations = reads.select { lines.include?(_1.location.start_line) }
      return true if destinations.empty?
      return false unless loc.start_line == loc.end_line
      return true unless value.breadth_first_search { _1.is_a?(Prism::CallNode) }
      destinations.all? do |read|
        parent = argument_call(read)
        parent && !parent.safe_navigation? && (!parent.receiver || parent.call_operator_loc) &&
          parent.message_loc&.start_line == read.location.start_line
      end
    end

    # Read a trailing argument only when the assignment's single selector
    # is the call being moved. A comment after a literal is still refused
    # by the ordinary assignment removal rule.
    # @rbs value: Prism::Node
    def trailing_type_argument(value) #: Prism::Location?
      return unless value.is_a?(Prism::CallNode) && value.block.nil? &&
        (selector = value.message_loc) && value.location.start_line == value.location.end_line
      loc = value.location
      @source.tree(@path).comments.each do |comment|
        at = comment.location
        next unless at.start_line == selector.start_line && at.start_offset >= loc.end_offset
        payload = TypeArguments.payload(at.slice)
        next unless payload && TypeArguments.parse(payload)
        next unless @source.text(@path).byteslice(loc.end_offset...at.start_offset).to_s.strip.empty?
        return at if TypeArguments.selectors(@source, @path)[selector.start_line] == [selector.start_offset]
      end
      nil
    end

    # @rbs comment: String
    def type_assertion?(comment) #: bool
      match = comment.match(/\A#[ \t]*:[ \t]*(.+)\z/)
      !!(match && RBS::Parser.parse_type(match[1].to_s.strip, require_eof: true))
    rescue RBS::ParsingError
      false
    end

    def assertion_comments #: Array[Prism::Location]
      @source.tree(@path).comments.grep(Prism::InlineComment).filter_map do |comment|
        comment.location if type_assertion?(comment.location.slice)
      end
    end

    # The assertion on the assignment's right side supplies the expression
    # with the same type hint when it goes back to its positional argument.
    # @rbs value: Prism::Node
    # @rbs assertions: Array[Prism::Location]
    def trailing_type_assertion(value, assertions) #: Prism::Location?
      return unless value.is_a?(Prism::ArrayNode) || (value.is_a?(Prism::CallNode) && !value.block)
      loc = value.location
      return unless loc.start_line == loc.end_line
      assertions.find do |at|
        at.start_line == loc.end_line && at.start_offset >= loc.end_offset &&
          @source.text(@path).byteslice(loc.end_offset...at.start_offset).to_s.strip.empty?
      end
    end

    # A hint on a local read can widen the replacement expression.
    # An assertion on the unchanged outer call still has the same owner.
    # @rbs write_node: Prism::LocalVariableWriteNode
    # @rbs value: Prism::Node
    # @rbs reads: Array[Prism::LocalVariableReadNode]
    # @rbs assertions: Array[Prism::Location]
    def preserves_assertions?(write_node, value, reads, assertions) #: bool
      return true if assertions.empty?
      loc = value.location
      return false if assertions.any? { loc.start_offset <= _1.start_offset && _1.end_offset <= loc.end_offset }
      text = @source.text(@path)
      finish = text.index("\n", write_node.location.end_offset)
      if finish && text.byteslice(write_node.location.start_offset..finish).to_s.include?("\r\n") &&
          assertions.any? { _1.start_offset > finish }
        return false
      end
      lines = assertions.map(&:start_line)
      reads.all? do |read|
        line = read.location.start_line
        next true unless lines.include?(line)
        parent = argument_call(read)
        parent && !parent.block && loc.start_line == loc.end_line && parent.location.end_line == line
      end
    end

    # The reverse of extracting a direct positional argument on its own
    # line in an ordinary method statement. A continued source line or a
    # special factory call can change the attachment seen by the checker.
    # @rbs read: Prism::LocalVariableReadNode
    # @rbs following: Prism::Node
    # @rbs statements: Prism::StatementsNode
    # @rbs scope: Prism::Node
    def type_argument_destination?(read, following, statements, scope) #: bool
      return false unless scope.is_a?(Prism::DefNode) && scope.body.equal?(statements)
      outer = following.is_a?(Prism::LocalVariableWriteNode) ? following.value : following
      return false unless outer.is_a?(Prism::CallNode) && outer.receiver.nil? && outer.block.nil? &&
        outer.closing_loc && outer.arguments&.arguments&.any? { _1.equal?(read) }
      loc = read.location
      line = loc.start_line_slice
      line.byteslice(0, loc.start_column).to_s.strip.empty? &&
        line.byteslice(loc.end_column..).to_s.strip.empty?
    end

    # `a and b`, `a or b`, and `not a` cannot stand as an argument.
    # @rbs value: Prism::Node
    def keyword_operator?(value) #: bool
      case value
      when Prism::AndNode, Prism::OrNode then value.operator_loc.slice.match?(/\A[a-z]/)
      when Prism::CallNode then value.name == :! && value.message_loc&.slice == "not"
      else false
      end
    end

    # A value that binds tighter than anything it can be put in.
    # @rbs value: Prism::Node
    def bare?(value) #: bool
      case value
      when Prism::CallNode
        value.name.match?(/\A[a-z_]\w*[?!]?\z/i) && (value.arguments.nil? || !value.closing_loc.nil?) && value.block.nil?
      when Prism::ParenthesesNode, Prism::ArrayNode, Prism::HashNode, Prism::InterpolatedStringNode
        true
      else
        INERT.any? { value.is_a?(_1) } || value.is_a?(Prism::InstanceVariableReadNode)
      end
    end

    # The assignment's whole line when it is alone there, so no blank line
    # is left.
    # @rbs node: Prism::Node
    # @rbs through: Integer?
    def remove(node, through: nil) #: void
      text = @source.text(@path)
      from = node.location.start_offset
      to = through || node.location.end_offset
      line_start = (text.byteslice(0, from).to_s.rindex("\n") || -1) + 1
      line_end = text.index("\n", to) || text.bytesize
      if text.byteslice(line_start, from - line_start).to_s.strip.empty? && text.byteslice(to, line_end - to).to_s.strip.empty?
        edit(line_start, [line_end + 1, text.bytesize].min, "", "assignment")
      else
        refuse("the assignment shares its line with other code", "put it on a line of its own")
      end
    end

    # @rbs from: Integer
    # @rbs to: Integer
    # @rbs text: String
    # @rbs why: String
    def edit(from, to, text, why) #: void
      @edits << Rename::Edit.new(path: @path, from: from, to: to, text: text, why: why)
    end

    # @rbs reason: String
    # @rbs fix: String?
    def refuse(reason, fix = nil) #: nil
      @blockers << Rename::Blocker.new(path: @path, line: @line, reason: reason, fix: fix)
      nil
    end
  end
end
