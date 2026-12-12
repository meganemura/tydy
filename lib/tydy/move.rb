# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # A method moved to the class of one of its parameters: the parameter
  # becomes self, every call `r.m(x, a)` becomes `x.m(a)`, and the signature
  # moves with it. A rename plan finds every place the name occurs, so a place
  # that might reach the method and is not a plain call stops the move. The
  # body must not read the self it leaves: no instance variable, no `self`,
  # and no call without a receiver but a Kernel one both classes share.
  class Move
    # @rbs @rename: Rename
    # @rbs @source: Source
    # @rbs @hierarchy: Hierarchy
    # @rbs @param: String
    # @rbs @def: Prism::DefNode?
    # @rbs @def_path: String
    # @rbs @index: Integer
    # @rbs @member: RBS::AST::Members::MethodDefinition?
    # @rbs @checked: Array[String]

    # Candidate arguments and receivers. Reading a variable may still
    # have to precede evaluation of the new receiver.
    PLAIN = Inline::PLAIN

    # An argument that needs no parentheses before `.name`.
    ATOMS = [Prism::LocalVariableReadNode, Prism::InstanceVariableReadNode, Prism::SelfNode,
      Prism::ConstantReadNode, Prism::ConstantPathNode, Prism::ParenthesesNode].freeze #: Array[Class]

    # Names a read of the parameter cannot drop its receiver before.
    KEYWORDS = %w[alias and begin break case class def defined? do else elsif end ensure false for if in module
      next nil not or redo rescue retry return self super then true undef unless until when while yield].freeze #: Array[String]

    attr_reader :target #: Target
    attr_reader :to #: String
    attr_reader :name #: String
    attr_reader :edits #: Array[Rename::Edit]
    attr_reader :blockers #: Array[Rename::Blocker]
    attr_reader :call_count #: Integer

    def assumptions #: Array[Rename::Assumption]
      @rename.assumptions
    end

    # @rbs rename: Rename
    # @rbs calls: Calls
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs param: String
    # @rbs name: String?
    def initialize(rename, calls, source, hierarchy, param:, name: nil) #: void
      @checked = calls.ruby_paths - calls.untyped_paths
      @rename = rename
      @target = rename.target
      @source = source
      @hierarchy = hierarchy
      @param = param
      @name = name || target.name
      @to = ""
      @edits = []
      @blockers = rename.blockers.dup
      @call_count = 0
      @def_path = ""
      @index = 0
      plan
      @blockers = @blockers.uniq
    end

    def movable? #: bool
      blockers.empty?
    end

    # The method after the move, as RBS names it.
    def moved #: String
      "#{to}##{name}"
    end

    # Writes the edits, and gives back each file's text before them.
    def write #: Hash[String, String]
      before = {} #: Hash[String, String]
      edits.group_by(&:path).each do |file, list|
        full = File.join(@source.root, file)
        text = File.binread(full)
        before[file] = text
        out = text.dup
        list.sort_by { -_1.from }.each { |e| out[e.from...e.to] = e.text }
        File.binwrite(full, out)
      end
      before
    end

    private

    def plan #: void
      return refuse("", 0, "move takes an instance method") unless target.kind == :instance
      if @rename.family.size > 1
        return refuse("", 0, "#{@rename.family.join(', ')} are one method: an override would stay behind", "move a method that nothing overrides")
      end
      @rename.edits.reject { %w[def call signature].include?(_1.why) }.each do
        refuse(_1.path, line_of(_1), "the name is also a #{_1.why}, which a move does not carry")
      end
      return unless find_def && find_param && find_destination
      body = check_body or return
      plan_def(body)
      plan_calls
      plan_signatures
    end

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

    # @rbs path: String
    # @rbs from: Integer
    # @rbs to: Integer
    # @rbs text: String
    # @rbs why: String
    def edit(path, from, to, text, why) #: void
      @edits << Rename::Edit.new(path: path, from: from, to: to, text: text, why: why)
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

    def find_param #: bool?
      definition = @def or return
      params = definition.parameters
      line = definition.location.start_line
      names = Array(params&.requireds).map { _1.is_a?(Prism::RequiredParameterNode) ? _1.name.to_s : "" }
      index = names.index(@param)
      return refuse(@def_path, line, "#{@param} is not a required positional parameter of #{target}") unless index
      return refuse(@def_path, line, "the def has no parentheses around its parameters") unless definition.lparen_loc
      @index = index
      true
    end

    # The parameter's class, from the method's one signature.
    def find_destination #: bool?
      members = members_of(target.owner)
      return refuse("", 0, "#{target} has no signature the project declares") if members.empty?
      return refuse("", 0, "#{target} has #{members.size} signatures") if members.size > 1
      member = members.fetch(0)
      @member = member
      types = member.overloads.map { _1.method_type.type }
      classes = types.map do |fn|
        if fn.is_a?(RBS::Types::Function)
          type = fn.required_positionals[@index]&.type
          type.name.to_s if type.is_a?(RBS::Types::ClassInstance)
        end
      end
      unless classes.uniq.size == 1 && classes.first
        return refuse("", 0, "the signature does not give #{@param} one class type", "give #{@param} a class type in the signature")
      end
      @to = classes.first.to_s
      if @hierarchy.own_files_of(@to).empty?
        return refuse("", 0, "#{@to} is not a class the project declares", "move a method to a class of the project")
      end
      if @hierarchy.answers?(@to, :instance, @name)
        return refuse("", 0, "#{@to}##{@name} already exists", "choose another name with --as")
      end
      true
    end

    # The resolved signature members of the method in an owner's own files.
    # @rbs owner: String
    def members_of(owner) #: Array[RBS::AST::Members::MethodDefinition]
      entry = @hierarchy.env.class_decls[RBS::TypeName.parse(owner)] or return []
      found = [] #: Array[RBS::AST::Members::MethodDefinition]
      entry.each_decl do |decl|
        next unless decl.respond_to?(:members)
        decl.members.each do |m|
          found << m if m.is_a?(RBS::AST::Members::MethodDefinition) && m.name.to_s == target.name && m.kind == :instance
        end
      end
      found
    end

    # The edits inside the def's text: each read of the parameter becomes
    # self, or goes away before a plain call. Returns the offsets and texts.
    def check_body #: Array[[Integer, Integer, String]]?
      definition = @def or return
      locals = [] #: Array[String]
      walk_all(definition) do |n, _|
        case n
        when Prism::LocalVariableWriteNode, Prism::LocalVariableTargetNode, Prism::LocalVariableOrWriteNode,
             Prism::LocalVariableAndWriteNode, Prism::LocalVariableOperatorWriteNode, Prism::RequiredParameterNode,
             Prism::OptionalParameterNode, Prism::RequiredKeywordParameterNode, Prism::OptionalKeywordParameterNode,
             Prism::BlockParameterNode, Prism::RestParameterNode
          locals << n.name.to_s
        end
      end
      reads = [] #: Array[[Integer, Integer, String]]
      before = @blockers.size
      walk_all(definition.body, 0) do |n, scopes, parent|
        at = n.location.start_line
        case n
        when Prism::SelfNode, Prism::InstanceVariableReadNode, Prism::InstanceVariableWriteNode,
             Prism::InstanceVariableOrWriteNode, Prism::InstanceVariableAndWriteNode, Prism::InstanceVariableOperatorWriteNode,
             Prism::SuperNode, Prism::ForwardingSuperNode, Prism::YieldNode
          refuse(@def_path, at, "the body reads the #{short(target.owner)} it leaves (#{n.slice.split.first})", "pass what it needs as an argument, or move by hand")
        when Prism::LocalVariableWriteNode, Prism::LocalVariableOperatorWriteNode, Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode
          refuse(@def_path, at, "the body sets #{@param}") if n.name.to_s == @param && n.depth == scopes
        when Prism::LocalVariableReadNode
          if n.name.to_s == @param && n.depth == scopes
            reads << read_edit(n, parent, locals)
          end
        when Prism::CallNode
          if n.receiver.nil? && !kernel?(n.name.to_s)
            refuse(@def_path, at, "the body calls #{n.name} on the #{short(target.owner)} it leaves", "pass what it needs as an argument, or move by hand")
          end
        when Prism::StringNode, Prism::InterpolatedStringNode, Prism::XStringNode, Prism::InterpolatedXStringNode
          if n.location.start_line != n.location.end_line
            refuse(@def_path, at, "a string that spans lines would change with the indent")
          end
        end
      end
      reads if @blockers.size == before
    end

    # @rbs name: String
    def kernel?(name) #: bool
      @hierarchy.kernel_method?(target.owner, name) && @hierarchy.kernel_method?(@to, name)
    end

    # @rbs name: String
    def short(name) #: String
      name.delete_prefix("::")
    end

    # A read of the parameter as the receiver of a plain call loses its
    # receiver (`story.round` reads `round`); any other read reads `self`.
    # @rbs n: Prism::LocalVariableReadNode
    # @rbs parent: Prism::Node?
    # @rbs locals: Array[String]
    def read_edit(n, parent, locals) #: [Integer, Integer, String]
      from = n.location.start_offset
      if parent.is_a?(Prism::CallNode) && parent.receiver.equal?(n) && !parent.safe_navigation? &&
         parent.name.to_s.match?(/\A[a-z_][A-Za-z0-9_]*[?!]?\z/) && !locals.include?(parent.name.to_s) &&
         !KEYWORDS.include?(parent.name.to_s) && (dot = parent.call_operator_loc)
        [from, dot.end_offset, ""]
      else
        [from, n.location.end_offset, "self"]
      end
    end

    # Visits every node under `node` with how many block scopes deep it is
    # and its parent.
    # @rbs node: Prism::Node?
    # @rbs scopes: Integer
    # @rbs &block: (Prism::Node, Integer, Prism::Node?) -> void
    def walk_all(node, scopes = 0, &block) #: void
      return unless node
      stack = [[node, scopes, nil]] #: Array[[Prism::Node, Integer, Prism::Node?]]
      while (item = stack.pop)
        n, depth, parent = item
        block.call(n, depth, parent)
        inner = depth + (n.is_a?(Prism::BlockNode) || n.is_a?(Prism::LambdaNode) ? 1 : 0)
        n.compact_child_nodes.each { stack << [_1, inner, n] }
      end
    end

    # The def leaves its class with the comments above it and enters the
    # destination's class before its first `private` or at its end.
    # @rbs reads: Array[[Integer, Integer, String]]
    def plan_def(reads) #: void
      definition = @def or return
      text = @source.text(@def_path)
      from = line_start(text, definition.location.start_offset)
      to = line_end(text, definition.location.end_offset)
      head = text.byteslice(from, definition.location.start_offset - from).to_s
      unless head.strip.empty? || head.strip == "private"
        return refuse(@def_path, definition.location.start_line, "the def shares its line with other code")
      end
      from = line_start(text, from - 1) while from.positive? && comment_line?(text, line_start(text, from - 1), from)
      comments = text.byteslice(from, line_start(text, definition.location.start_offset) - from).to_s
      typed = comments.lines.map { inline_type(_1) }
      if typed.include?(nil)
        return refuse(@def_path, definition.location.start_line, "an rbs-inline method type above the def does not parse as one line", "move by hand")
      end
      comments = typed.join
      comments = comments.lines.reject { _1.strip.match?(/\A# @rbs #{Regexp.escape(@param)}:/) }.join
      # The def's own text with the body edits, the new name, and the
      # parameter list without the parameter.
      base = definition.location.start_offset
      local = [] #: Array[[Integer, Integer, String]]
      reads.each { |f, t, s| local << [f - base, t - base, s] }
      local << [definition.name_loc.start_offset - base, definition.name_loc.end_offset - base, @name]
      local << param_list_edit(definition, base)
      body = text.byteslice(base, definition.location.end_offset - base).to_s
      local.sort_by { -_1[0] }.each { |f, t, s| body = body.byteslice(0, f).to_s + s + body.byteslice(t, body.bytesize - t).to_s }
      old_indent = head[/\A */].to_s.size
      moved = comments + " " * old_indent + body + "\n"
      place = insertion or return
      path, offset, indent, mode = place
      written = reindent(moved, old_indent, indent) + "\n"
      written = mode == :before ? written + "\n" : (mode == :after ? "\n" + written : written)
      edit(path, offset, offset, written, "def")
      from -= 1 if from >= 2 && text.byteslice(from - 2, 2) == "\n\n"
      edit(@def_path, from, to, head.strip == "private" ? " " * old_indent + "private\n" : "", "def")
    end

    # An rbs-inline method type (`#: (Cart, Integer) -> Integer`) without the
    # parameter; any other comment line as it is; nil when the type does not
    # parse.
    # @rbs line: String
    def inline_type(line) #: String?
      match = line.match(/\A(\s*#:\s*)(.*?)\s*\z/) or return line
      type = RBS::Parser.parse_method_type(match[2].to_s, require_eof: true) or return
      fn = type.type
      return unless fn.is_a?(RBS::Types::Function) && fn.required_positionals.size > @index
      kept = fn.required_positionals.reject.with_index { |_, i| i == @index }
      "#{match[1]}#{type.update(type: fn.update(required_positionals: kept))}\n"
    rescue RBS::ParsingError
      nil
    end

    # @rbs text: String
    # @rbs from: Integer
    # @rbs to: Integer
    def comment_line?(text, from, to) #: bool
      text.byteslice(from, to - from).to_s.strip.start_with?("#")
    end

    # @rbs definition: Prism::DefNode
    # @rbs base: Integer
    def param_list_edit(definition, base) #: [Integer, Integer, String]
      params = definition.parameters
      open = definition.lparen_loc
      close = definition.rparen_loc
      nodes = params ? params.compact_child_nodes.sort_by { _1.location.start_offset } : [] #: Array[Prism::Node]
      kept = nodes.reject { _1.is_a?(Prism::RequiredParameterNode) && _1.name.to_s == @param }
      return [0, 0, ""] unless open && close
      if kept.empty?
        [open.start_offset - base, close.end_offset - base, ""]
      else
        [open.end_offset - base, close.start_offset - base, kept.map(&:slice).join(", ")]
      end
    end

    # @rbs text: String
    # @rbs from: Integer
    # @rbs to: Integer
    def reindent(text, from, to) #: String
      text.lines.map do |l|
        if l.strip.empty?
          l
        else
          lead = l[/\A */].to_s.size
          " " * [lead - from + to, 0].max + l.lstrip
        end
      end.join.chomp
    end

    # Where the def goes: the path, the offset, and the indent, in the
    # destination's class body in a file the type checker read.
    def insertion #: [String, Integer, Integer, Symbol]?
      found = [] #: Array[[String, Prism::ClassNode]]
      @checked.each do |path|
        @source.each_visit(path) do |visit|
          node = visit.node
          next unless node.is_a?(Prism::ClassNode)
          found << [path, node] if qualified(visit.owner, node) == @to
        end
      end
      return refuse("", 0, "#{short(@to)} has no class body in a file the type checker read") if found.empty?
      path, node = found.fetch(0)
      text = @source.text(path)
      statements = node.body.is_a?(Prism::StatementsNode) ? node.body.body : [] #: Array[Prism::Node]
      indent = node.location.start_column + 2
      first_def = statements.find { _1.is_a?(Prism::DefNode) }
      indent = first_def.location.start_column if first_def
      fence = statements.find { _1.is_a?(Prism::CallNode) && _1.receiver.nil? && %i[private protected].include?(_1.name) && _1.arguments.nil? }
      if fence
        [path, line_start(text, fence.location.start_offset), indent, :before]
      else
        [path, line_start(text, node.end_keyword_loc.start_offset), indent, statements.empty? ? :alone : :after]
      end
    end

    # @rbs owner: String
    # @rbs node: Prism::ClassNode
    def qualified(owner, node) #: String
      name = node.constant_path.slice
      return name if name.start_with?("::")
      owner == "::Object" ? "::#{name}" : "#{owner}::#{name}"
    end

    def plan_calls #: void
      @rename.edits.select { _1.why == "call" }.each do |found|
        call = call_at(found) or next refuse(found.path, line_of(found), "the call is not a plain call")
        line = call.location.start_line
        next refuse(found.path, line, "&. skips the call when the receiver is nil") if call.safe_navigation?
        receiver = call.receiver
        if receiver && !Source.simple_node?(receiver, PLAIN)
          next refuse(found.path, line, "removing the receiver may skip code that runs to compute it", "set it to a local variable first")
        end
        args = call.arguments&.arguments || []
        if args.any? { _1.is_a?(Prism::SplatNode) }
          next refuse(found.path, line, "a splat may hold #{@param}")
        end
        arg = args[@index]
        next refuse(found.path, line, "the call passes no argument for #{@param}") unless arg && !arg.is_a?(Prism::KeywordHashNode)
        earlier = args.first(@index)
        loose = earlier.find { |a| !Source.simple_node?(a, PLAIN) }
        next refuse(found.path, line, "an argument before #{@param} would run after it", "set it to a local variable first") if loose
        if !Source.simple_node?(arg, PLAIN) && earlier.any? { |read| !@source.stable_read?(found.path, read, arg) }
          next refuse(found.path, line, "evaluating #{@param} first may change what an earlier argument reads", "set the arguments to fresh locals in their original order")
        end
        rest = args.reject.with_index { |_, i| i == @index }.map(&:slice)
        block = call.block
        rest << block.slice if block.is_a?(Prism::BlockArgumentNode)
        recv = ATOMS.any? { arg.is_a?(_1) } || plain_call?(arg) ? arg.slice : "(#{arg.slice})"
        text = "#{recv}.#{@name}"
        text += "(#{rest.join(', ')})" unless rest.empty?
        text += " #{block.slice}" if block.is_a?(Prism::BlockNode)
        edit(found.path, call.location.start_offset, call.location.end_offset, text, "call")
        @call_count += 1
      end
    end

    # @rbs node: Prism::Node
    def plain_call?(node) #: bool
      node.is_a?(Prism::CallNode) && node.name.to_s.match?(/\A[a-z_]/) && node.block.nil? &&
        (node.arguments.nil? || !node.opening_loc.nil?)
    end

    # The member leaves the owner's signature, and the destination's
    # signature gains it without the parameter, its types resolved so they
    # read the same in another namespace.
    def plan_signatures #: void
      member = @member or return
      signatures = @rename.edits.select { _1.why == "signature" }
      return refuse("", 0, "#{target} has #{signatures.size} signature lines") unless signatures.size == 1
      found = signatures.fetch(0)
      sig = @source.text(found.path) rescue File.binread(File.join(@source.root, found.path))
      start = line_start(sig, found.from)
      stop = line_end(sig, found.from)
      line = sig.byteslice(start, stop - start).to_s
      unless line.strip.match?(/\A(private |public )?def #{Regexp.escape(target.name)}:/) && !line.include?("|")
        return refuse(found.path, line_of(found), "the signature spans lines or shares one")
      end
      types = member.overloads.map do |o|
        fn = o.method_type.type
        if fn.is_a?(RBS::Types::Function)
          kept = fn.required_positionals.reject.with_index { |_, i| i == @index }
          o.method_type.update(type: fn.update(required_positionals: kept)).to_s
        else
          o.method_type.to_s
        end
      end
      # The comments right above the member are its doc, as rbs-inline
      # writes them, and leave with it.
      start = line_start(sig, start - 1) while start.positive? && comment_line?(sig, line_start(sig, start - 1), start)
      start -= 1 if start >= 2 && sig.byteslice(start - 2, 2) == "\n\n"
      edit(found.path, start, stop, "", "signature")
      place = signature_place or return
      path, offset, indent = place
      edit(path, offset, offset, "#{" " * indent}def #{@name}: #{types.join(' | ')}\n", "signature")
    end

    # The end of the destination's declaration in one of its own signature
    # files, and the indent of its members.
    def signature_place #: [String, Integer, Integer]?
      entry = @hierarchy.env.class_decls[RBS::TypeName.parse(@to)] or return
      own = @hierarchy.own_files_of(@to)
      entry.each_decl do |decl|
        loc = decl.location
        next unless loc && decl.respond_to?(:members)
        full = File.expand_path(loc.buffer.name.to_s, @source.root)
        next unless own.include?(full)
        path = full.delete_prefix(File.join(File.expand_path(@source.root), ""))
        text = File.binread(full)
        end_line = line_start(text, loc.end_pos - 3)
        indent = decl.members.first&.location&.start_column || loc.start_column + 2
        return [path, end_line, indent]
      end
      refuse("", 0, "#{short(@to)} has no signature file of the project's own")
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

    # @rbs text: String
    # @rbs offset: Integer
    def line_start(text, offset) #: Integer
      (text.byteslice(0, offset).to_s.rindex("\n") || -1) + 1
    end

    # @rbs text: String
    # @rbs offset: Integer
    def line_end(text, offset) #: Integer
      newline = text.index("\n", offset)
      newline ? newline + 1 : text.bytesize
    end
  end
end
