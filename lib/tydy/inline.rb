# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # A method replaced by its body at every call, then removed with its
  # signature. A rename plan finds every place the name occurs, so the same
  # rules that refuse a rename refuse an inline: a place that might reach the
  # method and is not a plain call stops it. The body must be one expression
  # of its parameters that reads nothing the call site sees differently.
  class Inline
    # @rbs @rename: Rename
    # @rbs @source: Source
    # @rbs @def: Prism::DefNode?
    # @rbs @def_path: String
    # @rbs @params: Array[String]
    # @rbs @body: Prism::Node?
    # @rbs @self_free: bool
    # @rbs @constants: bool
    # @rbs @owner_of_def: String
    # @rbs @tokens: Hash[Rename::Edit, Hash[Integer, Prism::Node]]

    # Candidate expressions for inline substitution. A constant path also
    # needs its root checked by Source.simple_node?.
    PLAIN = [Prism::LocalVariableReadNode, Prism::InstanceVariableReadNode, Prism::SelfNode, Prism::NilNode,
      Prism::TrueNode, Prism::FalseNode, Prism::IntegerNode, Prism::FloatNode, Prism::SymbolNode, Prism::StringNode,
      Prism::ConstantReadNode, Prism::ConstantPathNode].freeze #: Array[Class]

    # A body that needs no parentheses where a call stood.
    ATOMS = [Prism::LocalVariableReadNode, Prism::InstanceVariableReadNode, Prism::SelfNode, Prism::NilNode,
      Prism::TrueNode, Prism::FalseNode, Prism::IntegerNode, Prism::FloatNode, Prism::SymbolNode, Prism::StringNode,
      Prism::InterpolatedStringNode, Prism::ConstantReadNode, Prism::ConstantPathNode, Prism::ArrayNode,
      Prism::HashNode, Prism::ParenthesesNode].freeze #: Array[Class]

    attr_reader :target #: Target
    attr_reader :edits #: Array[Rename::Edit]
    attr_reader :blockers #: Array[Rename::Blocker]
    attr_reader :calls #: Integer

    # The literals a rename takes as data, an inline takes the same way: a
    # name read at run time would find no method after it.
    def assumptions #: Array[Rename::Assumption]
      @rename.assumptions
    end

    # @rbs rename: Rename
    # @rbs source: Source
    def initialize(rename, source) #: void
      @rename = rename
      @target = rename.target
      @source = source
      @edits = []
      @tokens = {}
      @blockers = rename.blockers.dup
      @calls = 0
      @params = []
      @def_path = ""
      @self_free = true
      @constants = false
      @owner_of_def = target.owner
      if rename.family.size > 1
        refuse("", 0, "#{rename.family.join(', ')} are one method: an override would lose its caller", "inline a method that nothing overrides")
      end
      odd = rename.edits.reject { %w[def call signature].include?(_1.why) }
      odd.each { refuse(_1.path, line_of(_1), "the name is also a #{_1.why}, which a body cannot replace") }
      find_def or return
      check_body
      plan_calls if @blockers.empty?
      plan_removal if @blockers.empty?
      if @blockers.empty? && !@tokens.empty?
        check_replacements
        unless @blockers.empty?
          @edits.clear
          @calls = 0
        end
      end
      @blockers = @blockers.uniq
    end

    def inlinable? #: bool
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
        list.sort_by { -_1.from }.each { |e| out[e.from...e.to] = e.text.b }
        File.binwrite(full, out)
      end
      before
    end

    # Both forms of inline need one expression, with no rescue or ensure.
    # @rbs definition: Prism::DefNode
    def self.expression(definition) #: Prism::Node?
      body = definition.body
      body.body.first if body.is_a?(Prism::StatementsNode) && body.body.size == 1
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

    # @rbs edit: Rename::Edit
    def line_of(edit) #: Integer
      @source.text(edit.path).byteslice(0, edit.from).to_s.count("\n") + 1
    end

    def find_def #: bool?
      defs = @rename.edits.select { _1.why == "def" }
      return refuse("", 0, "#{target} has no def in the project") if defs.empty?
      return refuse("", 0, "#{target} has #{defs.size} defs") if defs.size > 1
      edit = defs.fetch(0)
      @def_path = edit.path
      @source.each_visit(edit.path) do |visit|
        node = visit.node
        next unless node.is_a?(Prism::DefNode) && node.name_loc.start_offset == edit.from
        @def = node
        @owner_of_def = visit.owner
      end
      return refuse(edit.path, line_of(edit), "the def is not a plain def") unless @def
      true
    end

    def check_body #: void
      definition = @def or return
      line = definition.location.start_line
      params = definition.parameters
      if params
        extra = params.optionals.any? || params.rest || params.posts.any? || params.keywords.any? || params.keyword_rest || params.block
        return refuse(@def_path, line, "inline takes a method whose parameters are all required and positional") if extra
        @params = params.requireds.map { _1.is_a?(Prism::RequiredParameterNode) ? _1.name.to_s : "" }
        return refuse(@def_path, line, "a parameter destructures its argument") if @params.include?("")
      end
      expression = Inline.expression(definition)
      return refuse(@def_path, line, "the body is not one expression", "extract the rest first, or inline by hand") unless expression
      @body = expression
      walk(expression, 0)
    end

    # @rbs node: Prism::Node
    # @rbs scopes: Integer
    def walk(node, scopes) #: void
      at = node.location.start_line
      case node
      when Prism::ReturnNode, Prism::YieldNode, Prism::SuperNode, Prism::ForwardingSuperNode, Prism::DefNode,
           Prism::BreakNode, Prism::NextNode, Prism::RetryNode, Prism::RedoNode
        refuse(@def_path, at, "#{node.slice.split.first} means another thing outside the method")
      when Prism::LocalVariableWriteNode, Prism::LocalVariableOperatorWriteNode, Prism::LocalVariableOrWriteNode,
           Prism::LocalVariableAndWriteNode, Prism::LocalVariableTargetNode
        if node.depth.zero? || node.depth == scopes
          refuse(@def_path, at, "the body sets a local variable, which could be the caller's", "keep the method or remove the assignment")
        end
      when Prism::InstanceVariableReadNode, Prism::InstanceVariableWriteNode, Prism::SelfNode,
           Prism::InstanceVariableOperatorWriteNode, Prism::InstanceVariableOrWriteNode, Prism::InstanceVariableAndWriteNode
        @self_free = false
      when Prism::ConstantReadNode, Prism::ConstantPathNode
        @constants = true
      when Prism::CallNode
        @self_free = false if node.receiver.nil? && !node.variable_call? || node.receiver.nil? && node.variable_call?
        refuse(@def_path, at, "#{node.name} reads the method around it") if node.receiver.nil? && Extract::AROUND.include?(node.name)
      when Prism::StringNode, Prism::InterpolatedStringNode, Prism::XStringNode, Prism::InterpolatedXStringNode
        if node.heredoc?
          return refuse(@def_path, at, "a heredoc extends beyond the expression", "keep the method or use a quoted string")
        end
        refuse(@def_path, at, "a string that spans lines would change with the indent") if node.location.start_line != node.location.end_line
      end
      inner = scopes + (node.is_a?(Prism::BlockNode) || node.is_a?(Prism::LambdaNode) ? 1 : 0)
      node.compact_child_nodes.each { walk(_1, inner) }
    end

    def plan_calls #: void
      body = @body or return
      @rename.edits.select { _1.why == "call" }.each do |edit|
        call = call_at(edit) or next refuse(edit.path, line_of(edit), "the call is not a plain call")
        line = call.location.start_line
        receiver = call.receiver
        next refuse(edit.path, line, "the call has a block") if call.block
        next refuse(edit.path, line, "&. skips the call when the receiver is nil") if call.safe_navigation?
        args = call.arguments&.arguments || []
        next refuse(edit.path, line, "the call passes #{args.size} arguments to #{@params.size} parameters") if args.size != @params.size
        if args.any? { _1.is_a?(Prism::StringNode) && _1.heredoc? }
          next refuse(edit.path, line, "a heredoc extends beyond the call", "assign the heredoc to a fresh local before the call")
        end
        loose = args.find { |a| !Source.simple_node?(a, PLAIN) }
        next refuse(edit.path, line, "argument #{args.index(loose).to_i + 1} is not a variable or a literal", "set it to a local variable first") if loose
        if receiver && !receiver.is_a?(Prism::SelfNode)
          next refuse(edit.path, line, "the body reads self, and the call has another receiver") unless @self_free
          next refuse(edit.path, line, "removing the receiver may skip code that runs to compute it", "set it to a local variable first") unless Source.simple_node?(receiver, PLAIN)
        end
        if @constants && owner_at(edit.path, call) != @owner_of_def
          next refuse(edit.path, line, "the body names a constant, which the call's class may resolve to another")
        end
        tokens = {} #: Hash[Integer, Prism::Node]
        text = substitute(body, args, edit.path, line, tokens) or next
        replacement = Rename::Edit.new(path: edit.path, from: call.location.start_offset, to: call.location.end_offset, text: text, why: "call")
        @tokens[replacement] = tokens unless tokens.empty?
        @edits << replacement
        @calls += 1
      end
    end

    # @rbs node: Prism::Node
    def plain_call?(node) #: bool
      node.is_a?(Prism::CallNode) && node.name.to_s.match?(/\A[a-z_]/) && (node.arguments.nil? || !node.opening_loc.nil?)
    end

    # A block can shadow a caller's local even when the two methods use
    # different parameter names. Numbered parameters bind implicitly.
    # @rbs node: Prism::LocalVariableReadNode
    # @rbs name: Symbol
    def captured?(node, name) #: bool
      return false if node.depth.zero?
      return true if /\A_[1-9]\z/.match?(name.to_s)
      site = @source.visits_at(@def_path, node.location.start_offset).find { _1.node.equal?(node) } or return true
      site.scopes.any? do |scope|
        (scope.is_a?(Prism::BlockNode) || scope.is_a?(Prism::LambdaNode)) && scope.locals.include?(name)
      end
    end

    # The body's text with each parameter read as the argument's text.
    # @rbs body: Prism::Node
    # @rbs args: Array[Prism::Node]
    # @rbs path: String
    # @rbs line: Integer
    # @rbs tokens: Hash[Integer, Prism::Node]
    def substitute(body, args, path, line, tokens) #: String?
      parts = [] #: Array[[Integer, Integer, Prism::Node]]
      # A leading receiver is still evaluated before any method body effect.
      first = body
      while first.is_a?(Prism::CallNode) && (receiver = first.receiver)
        first = receiver
      end
      seen = {} #: Hash[Integer, bool]
      stack = [[body, 0, false]] #: Array[[Prism::Node, Integer, bool]]
      while (entry = stack.pop)
        node, scopes, repeated = entry
        if node.is_a?(Prism::LocalVariableReadNode) && node.depth == scopes && (i = @params.index(node.name.to_s))
          arg = args.fetch(i)
          if !arg.is_a?(Prism::LocalVariableReadNode) && @source.syntax_observed?(@def_path, node)
            return refuse(path, line, "defined? observes the parameter #{node.name} as a local variable", "pass a fresh local or keep the method")
          end
          if arg.is_a?(Prism::LocalVariableReadNode) && captured?(node, arg.name)
            return refuse(path, line, "a block in the method could capture #{arg.name}", "pass a fresh local that the block does not bind")
          end
          if !node.equal?(first) && !@source.stable_read?(path, arg, body, deferred: scopes > 0)
            return refuse(path, line, "inlining may delay the read of #{arg.slice} until its value changes", "save the value in a fresh local before the call")
          end
          # Ruby allocates the argument once. Expanding it at two reads,
          # or at one read inside a loop, can create distinct objects.
          if arg.is_a?(Prism::StringNode) && !arg.frozen?
            if repeated || seen[i]
              return refuse(path, line, "inlining argument #{i + 1} may create a different string at each read", "assign the string to a fresh local before the call")
            end
            seen[i] = true
          end
          parts << [@source.substitution_start(@def_path, node), node.location.end_offset, arg]
        elsif node.is_a?(Prism::StringNode) || (node.is_a?(Prism::CallNode) && Source.bare_send?(node))
          parts << [node.location.start_offset, node.location.end_offset, node]
        end
        closure = node.is_a?(Prism::BlockNode) || node.is_a?(Prism::LambdaNode)
        inner = scopes + (closure ? 1 : 0)
        many = repeated || closure || node.is_a?(Prism::ForNode) || node.is_a?(Prism::WhileNode) || node.is_a?(Prism::UntilNode)
        node.compact_child_nodes.each { stack << [_1, inner, many] }
      end
      # Build from left to right to record each token's final byte offset.
      wrap = !ATOMS.any? { body.is_a?(_1) } && !plain_call?(body)
      text = @source.text(@def_path)
      cursor = body.location.start_offset
      out = wrap ? "(".b : "".b
      parts.sort_by(&:first).each do |from, to, part|
        out << text.byteslice(cursor, from - cursor).to_s
        out << " " if from == to # Expand a shorthand after its colon.
        tokens[out.bytesize] = part if part.is_a?(Prism::StringNode) || part.is_a?(Prism::CallNode)
        out << part.slice.b
        cursor = to
      end
      out << text.byteslice(cursor, body.location.end_offset - cursor).to_s
      out << ")" if wrap
      # The CLI prints the replacement as JSON. Keep file writes binary.
      out.force_encoding(Encoding::UTF_8)
      return refuse(path, line, "the inlined expression is not valid UTF-8", "convert the source files to UTF-8") unless out.valid_encoding?
      out
    end

    # Removing the definition and earlier calls also shifts later copied tokens.
    def check_replacements #: void
      @edits.group_by(&:path).each do |path, list|
        next unless list.any? { @tokens.key?(_1) }
        text = @source.text(path).dup
        offsets = {} #: Hash[Integer, Prism::Node]
        sites = {} #: Hash[Integer, Rename::Edit]
        shift = 0
        previous = 0
        list.sort_by(&:from).each do |edit|
          if edit.from < previous
            return refuse(path, line_of(edit), "the inline edits overlap", "keep the method or separate its calls")
          end
          previous = edit.to
          start = edit.from + shift
          text[start, edit.to - edit.from] = edit.text.b
          @tokens[edit]&.each do |at, node|
            offsets[start + at] = node
            sites[start + at] = edit
          end
          shift += edit.text.bytesize - (edit.to - edit.from)
        end
        missing = Source.missing_copy(path, text, offsets) or next
        at, node = missing
        if node.is_a?(Prism::CallNode)
          explicit = node.slice.end_with?(":") ? "#{node.name}: #{node.name}()" : "#{node.name}()"
          refuse(path, line_of(sites.fetch(at)), "the bare call to #{node.name} may become a local variable read", "write #{explicit} explicitly in the method before inlining")
        else
          refuse(path, 1, "inlining in #{path} would not preserve a string literal", "keep the method or match the string freezing and encoding of its source file")
        end
      end
    end

    # @rbs edit: Rename::Edit
    def call_at(edit) #: Prism::CallNode?
      @source.call_at(edit.path, edit.from)
    end

    # @rbs path: String
    # @rbs call: Prism::CallNode
    def owner_at(path, call) #: String
      owner = "" #: String
      @source.each_visit(path) { owner = _1.owner if _1.node.equal?(call) }
      owner
    end

    # The def leaves with its lines, and the comments right above it, which
    # are its rbs-inline type and its doc; each signature member leaves with
    # its line.
    def plan_removal #: void
      definition = @def or return
      text = @source.text(@def_path)
      from = line_start(text, definition.location.start_offset)
      to = line_end(text, definition.location.end_offset)
      head = text.byteslice(from, definition.location.start_offset - from).to_s
      # Leading directives apply to the whole file, including other methods.
      first = @source.tree(@def_path).value.statements.body.first
      while from.positive?
        above = line_start(text, from - 1)
        break if first && above < first.location.start_offset
        break unless text.byteslice(above, from - above).to_s.strip.start_with?("#")
        from = above
      end
      unless head.strip.empty? || head.strip == "private"
        return refuse(@def_path, definition.location.start_line, "the def shares its line with other code")
      end
      from -= 1 if from >= 2 && text.byteslice(from - 2, 2) == "\n\n"
      @edits << Rename::Edit.new(path: @def_path, from: from, to: to, text: "", why: "def")
      @rename.edits.select { _1.why == "signature" }.each do |edit|
        sig = @source.text(edit.path) rescue File.binread(File.join(@source.root, edit.path))
        start = line_start(sig, edit.from)
        stop = line_end(sig, edit.from)
        line = sig.byteslice(start, stop - start).to_s
        next refuse(edit.path, line_of(edit), "the signature spans lines or shares one") unless line.strip.match?(/\A(private |public )?def (self\??\.)?#{Regexp.escape(target.name)}:/) && !line.include?("|")
        @edits << Rename::Edit.new(path: edit.path, from: start, to: stop, text: "", why: "signature")
      end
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
