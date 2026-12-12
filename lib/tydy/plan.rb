# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # What every change of one method shares, on top of a rename plan that
  # found every place the name occurs: the edits, the blockers that refuse
  # it, the def, the calls, the signature lines, and the write. A
  # subclass decides what each place becomes.
  class Plan
    # @rbs @rename: Rename
    # @rbs @source: Source
    # @rbs @def: Prism::DefNode?
    # @rbs @def_path: String
    # @rbs @hierarchy: Hierarchy

    # An argument or receiver that reads the same value whenever it runs,
    # and does nothing else.
    PLAIN = [Prism::LocalVariableReadNode, Prism::InstanceVariableReadNode, Prism::SelfNode, Prism::NilNode,
      Prism::TrueNode, Prism::FalseNode, Prism::IntegerNode, Prism::FloatNode, Prism::SymbolNode, Prism::StringNode,
      Prism::ConstantReadNode, Prism::ConstantPathNode].freeze #: Array[Class]

    attr_reader :target #: Target
    attr_reader :edits #: Array[Rename::Edit]
    attr_reader :blockers #: Array[Rename::Blocker]

    # @rbs rename: Rename
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    def initialize(rename, source, hierarchy) #: void
      @rename = rename
      @hierarchy = hierarchy
      @target = rename.target
      @source = source
      @edits = []
      @blockers = rename.blockers.dup
      @def_path = ""
    end

    def assumptions #: Array[Rename::Assumption]
      @rename.assumptions
    end

    # The lines a change removes, by file: the diagnostics in them go with
    # them, so the check after the write does not look for them.
    def removed #: Hash[String, Range[Integer]]
      {}
    end

    def ok? #: bool
      blockers.empty?
    end

    # Writes the edits, and gives back each file's text before them.
    def write #: Hash[String, String]
      before = {} #: Hash[String, String]
      edits.group_by(&:path).each do |file, list|
        full = File.join(@source.root, file)
        text = File.binread(full)
        before[file] = text
        out = text.dup
        list.sort_by { [-_1.from, -_1.to] }.each { |e| out[e.from...e.to] = e.text }
        File.binwrite(full, out)
      end
      before
    end

    private

    # @rbs path: String
    # @rbs line: Integer
    # @rbs reason: String
    # @rbs fix: String?
    def refuse(path, line, reason, fix = nil) #: nil
      @blockers << Rename::Blocker.new(path: path, line: line, reason: reason, fix: fix)
      nil
    end

    # @rbs path: String
    # @rbs from: Integer
    # @rbs to: Integer
    # @rbs text: String
    # @rbs why: String
    def edit(path, from, to, text, why) #: void
      @edits << Rename::Edit.new(path: path, from: from, to: to, text: text, why: why)
    end

    # @rbs found: Rename::Edit
    def line_of(found) #: Integer
      @source.text(found.path).byteslice(0, found.from).to_s.count("\n") + 1
    end

    # A method that another declares too would keep the old behavior there.
    def alone? #: bool?
      return true if @rename.family.size == 1
      refuse("", 0, "#{@rename.family.join(', ')} are one method, and an override would not change with it", "change a method that nothing overrides")
    end

    # The places other than defs, calls, and signatures, which a change of
    # the method's shape cannot carry.
    def plain_places? #: bool
      odd = @rename.edits.reject { %w[def call signature].include?(_1.why) }
      odd.each { refuse(_1.path, line_of(_1), "the name is also a #{_1.why}, which this change does not carry") }
      odd.empty?
    end

    def calls #: Array[Rename::Edit]
      @rename.edits.select { _1.why == "call" }
    end

    def find_def #: bool?
      defs = @rename.edits.select { _1.why == "def" }
      return refuse("", 0, "#{target} has no def in the project") if defs.empty?
      return refuse("", 0, "#{target} has #{defs.size} defs") if defs.size > 1
      found = defs.fetch(0)
      @def_path = found.path
      @source.each_visit(found.path) do |visit|
        node = visit.node
        @def = node if node.is_a?(Prism::DefNode) && node.name_loc.start_offset == found.from
      end
      return refuse(found.path, line_of(found), "the def is not a plain def") unless @def
      true
    end

    # @rbs found: Rename::Edit
    def call_at(found) #: Prism::CallNode?
      hit = nil #: Prism::CallNode?
      @source.each_visit(found.path) do |visit|
        node = visit.node
        hit = node if node.is_a?(Prism::CallNode) && node.message_loc&.start_offset == found.from
      end
      hit
    end

    # Moving a value between the caller and the method can change when
    # it is evaluated and how often. Accept only immutable literal values.
    # @rbs node: Prism::Node
    def literal(node) #: String?
      case node
      when Prism::SymbolNode
        node.slice if node.slice.match?(/\A:[a-zA-Z_]\w*[!?=]?\z/)
      when Prism::IntegerNode
        node.slice if node.value.abs < 2**30
      when Prism::NilNode, Prism::TrueNode, Prism::FalseNode
        node.slice
      end
    end

    def parameter_change? #: bool?
      assumptions.each { refuse(_1.path, _1.line, _1.reason, "make every reference explicit before changing the parameters") }
      return unless ok? && alone? && plain_places? && find_def
      definition = @def or return
      line = definition.location.start_line
      return refuse(@def_path, line, "no call reaches #{target}", "add a typed call first") if calls.empty?
      unless @rename.edits.count { _1.why == "signature" } == 1
        return refuse(@def_path, line, "expected one signature for #{target}", "declare the method once in RBS")
      end
      # A lookup such as method(__method__) can inspect the parameter
      # list without spelling the method name anywhere in the project.
      @source.ruby_paths.each do |path|
        @source.each_visit(path) do |visit|
          lookup = visit.node
          next unless lookup.is_a?(Prism::CallNode) && %i[method public_method instance_method public_instance_method].include?(lookup.name)
          key = lookup.arguments&.arguments&.first
          next unless key
          next if key.is_a?(Prism::SymbolNode) || key.is_a?(Prism::StringNode)
          return refuse(path, lookup.location.start_line, "a dynamic method lookup can observe the parameters", "use a literal method name or call the method directly")
        end
      end
      @source.each_visit(@def_path) do |visit|
        next unless visit.scopes.include?(definition)
        node = visit.node
        if node.is_a?(Prism::SuperNode) || node.is_a?(Prism::ForwardingSuperNode) || node.is_a?(Prism::ForwardingParameterNode) ||
           (node.is_a?(Prism::CallNode) && %i[binding local_variables eval].include?(node.name))
          return refuse(@def_path, node.location.start_line, "the method forwards or inspects its arguments", "keep the parameter list intact")
        end
      end
      true
    end

    # Map the original line through inserted assignments and deleted
    # annotations. Only columns can change within a surviving statement.
    # @rbs after: Calls
    def compare_calls(after) #: Array[[String, Integer, Integer]]
      shifts = edits.filter_map do |e|
        diff = e.text.count("\n") - @source.text(e.path).byteslice(e.from, e.to - e.from).to_s.count("\n")
        [e.path, line_of(e), diff] unless diff.zero?
      end #: Array[[String, Integer, Integer]]
      @rename.calls.differences(after, shifts)
    end

    # Each signature line of the method, as [path, start, stop, text], or
    # nil after refusing one that spans lines or shares one.
    def signature_lines #: Array[[String, Integer, Integer, String]]?
      lines = [] #: Array[[String, Integer, Integer, String]]
      @rename.edits.select { _1.why == "signature" }.each do |found|
        sig = signature_text(found.path)
        start = line_start(sig, found.from)
        stop = line_end(sig, found.from)
        line = sig.byteslice(start, stop - start).to_s
        unless line.strip.match?(/\A(private |public )?def (self\??\.)?#{Regexp.escape(target.name)}:/) && !line.include?("|")
          return refuse(found.path, line_of(found), "the signature spans lines or shares one", "write it on one line")
        end
        lines << [found.path, start, stop, line]
      end
      lines
    end

    # Rewrites each signature line with a new function type, from the
    # resolved declaration so the names read the same wherever they sit.
    # Refuses a method with more than one overload or none.
    # @rbs &block: (RBS::Types::Function) -> RBS::Types::Function?
    def change_signatures(&block) #: bool?
      lines = signature_lines or return
      lines.each do |path, start, stop, line|
        member = member_at(path, start) or return refuse(path, line_number(path, start), "the signature line is not one the project's RBS holds")
        return refuse(path, line_number(path, start), "#{target} has #{member.overloads.size} overloads", "change a method with one overload") unless member.overloads.size == 1
        type = member.overloads.fetch(0).method_type
        fn = type.type
        return refuse(path, line_number(path, start), "the signature is not a plain function type") unless fn.is_a?(RBS::Types::Function)
        changed = block.call(fn) or return refuse(path, line_number(path, start), "the signature does not fit the change")
        prefix = line[/\A\s*(private |public )?def (self\??\.)?/].to_s
        edit(path, start, stop, "#{prefix}#{target.name}: #{type.update(type: changed)}\n", "signature")
      end
      true
    end

    # The resolved member written at a line of a signature file.
    # @rbs path: String
    # @rbs offset: Integer
    def member_at(path, offset) #: RBS::AST::Members::MethodDefinition?
      full = File.expand_path(path, @source.root)
      line = line_number(path, offset)
      found = nil #: RBS::AST::Members::MethodDefinition?
      @hierarchy.env.class_decls.each_value do |entry|
        entry.each_decl do |decl|
          next unless decl.respond_to?(:members)
          decl.members.each do |m|
            loc = m.location
            next unless m.is_a?(RBS::AST::Members::MethodDefinition) && loc
            next unless File.expand_path(loc.buffer.name.to_s, @source.root) == full && loc.start_line == line
            found = m
          end
        end
      end
      found
    end

    # @rbs path: String
    # @rbs offset: Integer
    def line_number(path, offset) #: Integer
      signature_text(path).byteslice(0, offset).to_s.count("\n") + 1
    end

    # An rbs-inline method type comment (`#: (Cart, Integer) -> Integer`)
    # rewritten by the block; any other comment line as it is; nil when the
    # type does not parse or does not fit.
    # @rbs line: String
    # @rbs &block: (RBS::Types::Function) -> RBS::Types::Function?
    def inline_type(line, &block) #: String?
      match = line.match(/\A(\s*#:\s*)(.*?)\s*\z/) or return line
      type = RBS::Parser.parse_method_type(match[2].to_s, require_eof: true) or return
      fn = type.type
      return unless fn.is_a?(RBS::Types::Function)
      changed = block.call(fn) or return
      "#{match[1]}#{type.update(type: changed)}\n"
    rescue RBS::ParsingError
      nil
    end

    # Rewrites the rbs-inline method type comments right above the def.
    # @rbs &block: (RBS::Types::Function) -> RBS::Types::Function?
    def change_inline_types(&block) #: bool?
      definition = @def or return
      text = @source.text(@def_path)
      stop = line_start(text, definition.location.start_offset)
      from = stop
      from = line_start(text, from - 1) while from.positive? && comment_line?(text, line_start(text, from - 1), from)
      while from < stop
        to = line_end(text, from)
        line = text.byteslice(from, to - from).to_s
        changed = inline_type(line, &block)
        return refuse(@def_path, definition.location.start_line, "the rbs-inline method type above the def does not parse as one line or does not fit") unless changed
        edit(@def_path, from, to, changed, "signature") unless changed == line
        from = to
      end
      true
    end

    # The parameters of the def without one, as the text between its
    # parentheses, and whether the parentheses are left empty.
    # @rbs name: String
    def params_without(name) #: [Integer, Integer, String]?
      definition = @def or return
      open = definition.lparen_loc
      close = definition.rparen_loc
      return refuse(@def_path, definition.location.start_line, "the def has no parentheses around its parameters") unless open && close
      params = definition.parameters
      nodes = params ? params.compact_child_nodes.sort_by { _1.location.start_offset } : [] #: Array[Prism::Node]
      kept = nodes.reject { _1.is_a?(Prism::RequiredParameterNode) && _1.name.to_s == name }
      return [open.start_offset, close.end_offset, ""] if kept.empty?
      [open.end_offset, close.start_offset, kept.map(&:slice).join(", ")]
    end

    # Each kind of parameter by name, so the type checker sees every class.
    # @rbs node: Prism::Node
    # @rbs return: Symbol?
    def param_name(node)
      case node
      when Prism::RequiredParameterNode, Prism::OptionalParameterNode, Prism::RequiredKeywordParameterNode, Prism::OptionalKeywordParameterNode
        node.name
      when Prism::RestParameterNode, Prism::KeywordRestParameterNode, Prism::BlockParameterNode, Prism::BlockLocalVariableNode
        node.name
      end
    end

    # The index of a required positional parameter of the def.
    # @rbs name: String
    def required_index(name) #: Integer?
      definition = @def or return
      names = Array(definition.parameters&.requireds).map { _1.is_a?(Prism::RequiredParameterNode) ? _1.name.to_s : "" }
      names.index(name) || refuse(@def_path, definition.location.start_line, "#{name} is not a required positional parameter of #{target}")
    end

    # Whether the body names a local of the def's own scope, or passes every
    # argument on with a bare super.
    # @rbs name: String
    def reads?(name) #: bool
      definition = @def or return false
      hit = false
      stack = [[definition.body, 0]] #: Array[[Prism::Node?, Integer]]
      while (item = stack.pop)
        node, depth = item
        next unless node
        case node
        when Prism::LocalVariableReadNode, Prism::LocalVariableWriteNode, Prism::LocalVariableOperatorWriteNode,
             Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode, Prism::LocalVariableTargetNode
          hit = true if node.name.to_s == name && node.depth == depth
        when Prism::ForwardingSuperNode
          hit = true
        when Prism::CallNode
          hit = true if node.receiver.nil? && %i[binding local_variables].include?(node.name)
        end
        inner = depth + (node.is_a?(Prism::BlockNode) || node.is_a?(Prism::LambdaNode) ? 1 : 0)
        node.compact_child_nodes.each { stack << [_1, inner] }
      end
      hit
    end

    # @rbs path: String
    def signature_text(path) #: String
      @source.text(path)
    rescue StandardError
      File.binread(File.join(@source.root, path))
    end

    # The def with the comments right above it, and the blank line before
    # them, as [from, to], or nil after refusing a def that shares a line.
    def def_span #: [Integer, Integer]?
      definition = @def or return
      text = @source.text(@def_path)
      from = line_start(text, definition.location.start_offset)
      to = line_end(text, definition.location.end_offset)
      head = text.byteslice(from, definition.location.start_offset - from).to_s
      # `private def x = ...` is one statement, and goes with the def.
      unless head.strip.empty? || %w[private protected public].include?(head.strip)
        return refuse(@def_path, definition.location.start_line, "the def shares its line with other code (#{head.strip})")
      end
      from = line_start(text, from - 1) while from.positive? && comment_line?(text, line_start(text, from - 1), from)
      from -= 1 if from >= 2 && text.byteslice(from - 2, 2) == "\n\n"
      [from, to]
    end

    # @rbs text: String
    # @rbs from: Integer
    # @rbs to: Integer
    def comment_line?(text, from, to) #: bool
      text.byteslice(from, to - from).to_s.strip.start_with?("#")
    end

    # @rbs text: String
    # @rbs offset: Integer
    def line_start(text, offset) #: Integer
      (text.byteslice(0, offset).to_s.rindex("\n") || -1) + 1
    end

    # The offset just past the newline that ends the line.
    # @rbs text: String
    # @rbs offset: Integer
    def line_end(text, offset) #: Integer
      newline = text.index("\n", offset)
      newline ? newline + 1 : text.bytesize
    end
  end
end
