# frozen_string_literal: true
# rbs_inline: enabled

require "rbs"

module Tydy
  # Statements of a method moved into a new private method of the same class,
  # with a call in their place. Prism says which local variables cross the
  # cut; Steep says their types where the cut starts, which make the new
  # method's signature. It writes only when there is no blocker, and the
  # command then checks that every call of the project keeps its types.
  class Extract
    # @rbs @source: Source
    # @rbs @hierarchy: Hierarchy
    # @rbs @types: SteepCalls
    # @rbs @first: Integer
    # @rbs @last: Integer
    # @rbs @def: Prism::DefNode?
    # @rbs @ancestors: Array[Prism::Node]
    # @rbs @statements: Array[Prism::Node]
    # @rbs @reads: Array[String]
    # @rbs @writes: Array[String]
    # @rbs @order: Array[String]
    # @rbs @value_used: bool
    # @rbs @return_lines: Array[Integer]
    # @rbs @tail_return: bool
    # @rbs @early_return: bool
    # @rbs @returns_in_cut: Array[Prism::ReturnNode]
    # @rbs @flagged: bool
    # @rbs @nested_return: bool


    # Calls that read the method around them, which a new method changes.
    AROUND = %i[binding __method__ local_variables block_given? iterator? eval].freeze #: Array[Symbol]

    attr_reader :path #: String
    attr_reader :name #: String
    attr_reader :owner #: String
    attr_reader :inputs #: Array[[String, String]]
    attr_reader :outputs #: Array[[String, String]]
    attr_reader :returns #: String

    def early_return? #: bool
      @early_return
    end

    # Only the non-nullable form adds a call to nil?.
    def nil_check? #: bool
      early_return? && !@flagged
    end

    attr_reader :edits #: Array[Rename::Edit]
    attr_reader :blockers #: Array[Rename::Blocker]
    attr_reader :assumptions #: Array[Rename::Assumption]

    # @rbs path: String
    # @rbs lines: Range[Integer]
    # @rbs name: String
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs types: SteepCalls
    def initialize(path:, lines:, name:, source:, hierarchy:, types:) #: void
      @path = path
      @name = name
      @source = source
      @hierarchy = hierarchy
      @types = types
      @first = lines.begin
      @last = lines.end
      @owner = "::Object"
      @inputs = []
      @outputs = []
      @returns = "void"
      @edits = []
      @blockers = []
      @assumptions = []
      @ancestors = []
      @statements = []
      @reads = []
      @writes = []
      @order = []
      @value_used = false
      @return_lines = []
      @tail_return = false
      @early_return = false
      @returns_in_cut = []
      @flagged = false
      @nested_return = false
      locate or return
      check_name
      check_nodes
      cross
      type_them
      plan_edits if @blockers.empty?
      @blockers = @blockers.uniq
    end

    def extractable? #: bool
      blockers.empty?
    end

    # The method's signature, as the RBS line spells it.
    def signature #: String
      params = inputs.map { |n, t| "#{t} #{n}" }.join(", ")
      "(#{params}) -> #{returns}"
    end

    def method #: String
      "#{owner}##{name}"
    end

    # Writes the edits, and gives back each file's text before them.
    def write #: Hash[String, String]
      before = {} #: Hash[String, String]
      edits.group_by(&:path).each do |file, list|
        full = File.join(@source.root, file)
        text = File.binread(full)
        before[file] = text
        list.sort_by { -_1.from }.each { text = text.byteslice(0, _1.from).to_s + _1.text + text.byteslice(_1.to, text.bytesize - _1.to).to_s }
        File.binwrite(full, text)
      end
      before
    end

    private

    # @rbs reason: String
    # @rbs fix: String?
    # @rbs line: Integer?
    # @rbs file: String
    def refuse(reason, fix = nil, line = nil, file: path) #: nil
      @blockers << Rename::Blocker.new(path: file, line: line || @first, reason: reason, fix: fix)
      nil
    end

    # The innermost def around the lines, and the statements the lines hold.
    def locate #: bool?
      defs = [] #: Array[Source::Visit]
      @source.each_visit(path) do |visit|
        node = visit.node
        defs << visit if node.is_a?(Prism::DefNode) && node.location.start_line <= @first && node.location.end_line >= @last
      end
      visit = defs.max_by { _1.node.location.start_line } or return refuse("no method holds lines #{@first} to #{@last}")
      node = visit.node #: Prism::DefNode
      return refuse("lines #{@first} to #{@last} are not in the body of #{node.name}") unless node.body
      return refuse("extracting from a singleton method is not supported yet") if visit.singleton
      @def = node
      @owner = visit.owner
      found = statements_in(node, [node]) or return false
      @statements = found
      true
    end

    # @rbs node: Prism::Node
    # @rbs ancestors: Array[Prism::Node]
    def statements_in(node, ancestors) #: Array[Prism::Node]?
      if node.is_a?(Prism::StatementsNode)
        inside = node.body.select { within?(_1) }
        cut = node.body.select { overlaps?(_1) && !within?(_1) }
        if cut.empty? && inside.any?
          @ancestors = ancestors + [node]
          @value_used = inside.last.equal?(node.body.last)
          return inside
        end
        return statements_in(cut.fetch(0), ancestors + [node]) if inside.empty? && cut.size == 1
        return refuse("lines #{@first} to #{@last} cut a statement", "choose lines that hold whole statements")
      end
      node.compact_child_nodes.each do |child|
        next unless overlaps?(child)
        return statements_in(child, ancestors + [node])
      end
      refuse("lines #{@first} to #{@last} hold no statement")
    end

    # @rbs node: Prism::Node
    def within?(node) #: bool
      node.location.start_line >= @first && node.location.end_line <= @last
    end

    # @rbs node: Prism::Node
    def overlaps?(node) #: bool
      node.location.start_line <= @last && node.location.end_line >= @first
    end

    def check_name #: void
      return refuse("#{name} is not a method name a call can spell without a receiver") unless name.match?(/\A[a-z_][A-Za-z0-9_]*[?!]?\z/)
      target = Target.parse(method)
      if @hierarchy.answers?(owner, :instance, name) || @hierarchy.family(target).size > 1
        refuse("#{method} already exists, or a class of its hierarchy declares #{name}", "choose another name")
      end
      if (probe = @source.private_method_probe(name) { @hierarchy.under?(_1, owner) })
        refuse(probe[2], probe[3] || "choose another method name", probe[1], file: probe[0])
      end
      locals = @ancestors.flat_map do |n|
        case n
        when Prism::BlockNode, Prism::LambdaNode, Prism::DefNode then n.locals
        else []
        end
      end #: Array[Symbol]
      locals |= @def&.locals || []
      refuse("#{name} is a local variable of the method, so the call would read it") if locals.include?(name.to_sym)
    end

    def check_nodes #: void
      @statements.each { walk(_1, 0, 0) }
      if @ancestors.any? { _1.is_a?(Prism::DefNode) && !_1.equal?(@def) }
        refuse("the lines are in a method defined inside another")
      end
    end

    # The blockers of the lines, and the local variables of the method they
    # read and write. `scopes` counts the blocks inside the lines around a
    # node, so a variable whose depth reaches past them is the method's.
    # @rbs node: Prism::Node
    # @rbs loops: Integer
    # @rbs scopes: Integer
    def walk(node, loops, scopes) #: void
      line = node.location.start_line
      case node
      when Prism::ReturnNode
        @return_lines << line
        @returns_in_cut << node
        @nested_return = true if scopes.positive?
      when Prism::YieldNode then refuse("yield calls the block of the method around the lines", nil, line)
      when Prism::SuperNode, Prism::ForwardingSuperNode then refuse("super calls the method the method around the lines overrides", nil, line)
      when Prism::BreakNode, Prism::NextNode, Prism::RedoNode
        refuse("#{node.slice.split.first} leaves a loop or block around the lines", nil, line) if loops.zero? && scopes.zero?
      when Prism::RetryNode then refuse("retry goes back to a begin around the lines", nil, line)
      when Prism::DefNode then refuse("a def in the lines", nil, line)
      when Prism::ForwardingArgumentsNode then refuse("... passes on the arguments of the method around the lines", nil, line)
      when Prism::SplatNode then refuse("an anonymous * passes on the method's arguments", nil, line) unless node.expression
      when Prism::AssocSplatNode then refuse("an anonymous ** passes on the method's arguments", nil, line) unless node.value
      when Prism::BlockArgumentNode then refuse("an anonymous & passes on the method's block", nil, line) unless node.expression
      when Prism::ItLocalVariableReadNode then refuse("it is the parameter of the block around the lines", nil, line) if scopes.zero?
      when Prism::CallNode
        refuse("#{node.name} reads the method around the lines", nil, line) if node.receiver.nil? && AROUND.include?(node.name)
      when Prism::StringNode, Prism::InterpolatedStringNode, Prism::XStringNode, Prism::InterpolatedXStringNode,
           Prism::RegularExpressionNode, Prism::InterpolatedRegularExpressionNode
        if node.location.start_line != node.location.end_line || node.slice.start_with?("<<")
          refuse("a string that spans lines would change with the indent", nil, line)
        end
      end
      variable(node, scopes)
      inner_loops = loops + (node.is_a?(Prism::WhileNode) || node.is_a?(Prism::UntilNode) || node.is_a?(Prism::ForNode) ? 1 : 0)
      inner_scopes = scopes + (node.is_a?(Prism::BlockNode) || node.is_a?(Prism::LambdaNode) ? 1 : 0)
      node.compact_child_nodes.each { walk(_1, inner_loops, inner_scopes) } unless node.is_a?(Prism::DefNode)
    end

    # @rbs node: Prism::Node
    # @rbs scopes: Integer
    def variable(node, scopes) #: void
      case node
      when Prism::LocalVariableReadNode then reads, writes = true, false
      when Prism::LocalVariableWriteNode, Prism::LocalVariableTargetNode then reads, writes = false, true
      when Prism::LocalVariableOperatorWriteNode, Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode
        reads, writes = true, true
      else return
      end
      return if node.depth < scopes
      var = node.name.to_s
      if var.match?(/\A_\d\z/)
        refuse("#{var} is the parameter of the block around the lines", nil, node.location.start_line)
        return
      end
      @order << var unless @order.include?(var)
      @reads << var if reads
      @writes << var if writes
    end

    # Which variables cross the cut: in, as parameters, and out, as what the
    # new method returns.
    def cross #: void
      return unless @blockers.empty?
      first = @statements.fetch(0)
      before = locals_at(first.location.start_line, first.location.start_column) or
        return refuse("Steep did not check #{path}", "make the file one of the Steepfile's checked files")
      read_outside = reads_outside
      written = @writes.uniq
      outs = written.select { read_outside.include?(_1) }
      ins = @order.select { before.key?(_1.to_sym) && (@reads.include?(_1) || outs.include?(_1)) }
      fresh = written - before.keys.map(&:to_s)
      if fresh.any? && in_loop?
        unset = fresh.reject { |v| @statements.any? { _1.is_a?(Prism::LocalVariableWriteNode) && _1.name.to_s == v } }
        refuse("#{unset.join(', ')} keeps its value from the last turn of the loop around the lines") if unset.any?
      end
      last = @statements.fetch(-1)
      if @value_used && outs.any? && !(outs.size == 1 && last.is_a?(Prism::LocalVariableWriteNode) && last.name.to_s == outs[0])
        refuse("the lines give the value of the code around them, and set #{outs.join(', ')}, which is read later")
      end
      # A return at the tail of a method returns the same value from a new
      # method whose call is that tail, so it moves; anywhere else it would
      # return from the new method alone.
      if @return_lines.any?
        if tail? && outs.empty?
          @tail_return = true
        elsif outs.empty? && !@value_used
          # The return type decides whether falling through needs a flag.
          @early_return = true
        else
          @return_lines.each { refuse("return leaves the method around the lines", "choose lines that run to the end of the method, or that set nothing read later and return a value", _1) }
        end
      end
      @inputs = ins.map { [_1, ""] }
      @outputs = @order.select { outs.include?(_1) }.map { [_1, ""] }
    end

    # Whether the lines run to the end of the method's own body, so their
    # value is what the method returns. A body with rescue or else is not:
    # its value may come from another clause.
    def tail? #: bool
      definition = @def or return false
      body = definition.body
      @value_used && body.is_a?(Prism::StatementsNode) && @ancestors.last.equal?(body)
    end

    # Every local variable the method reads outside the lines.
    def reads_outside #: Array[String]
      names = [] #: Array[String]
      stack = [@def] #: Array[Prism::Node?]
      while (node = stack.pop)
        next if @statements.any? { _1.equal?(node) }
        if node.is_a?(Prism::LocalVariableReadNode) || node.is_a?(Prism::LocalVariableOperatorWriteNode) ||
           node.is_a?(Prism::LocalVariableOrWriteNode) || node.is_a?(Prism::LocalVariableAndWriteNode)
          names << node.name.to_s
        end
        stack.concat(node.compact_child_nodes)
      end
      names.uniq
    end

    def in_loop? #: bool
      @ancestors.any? { _1.is_a?(Prism::WhileNode) || _1.is_a?(Prism::UntilNode) || _1.is_a?(Prism::ForNode) }
    end

    # @rbs line: Integer
    # @rbs column: Integer
    def locals_at(line, column) #: Hash[Symbol, untyped]?
      text = @source.text(path)
      start = @source.offset(path, line, 0)
      chars = text.byteslice(start, column).to_s.force_encoding(Encoding::UTF_8).length
      @types.locals_at(path, line, chars)
    end

    # Each type comes from Steep at the cut: a parameter's where the lines
    # start, a result's where the code after them starts.
    def type_them #: void
      return unless @blockers.empty?
      first = @statements.fetch(0)
      before = locals_at(first.location.start_line, first.location.start_column) || {}
      @inputs = @inputs.map { |n, _| [n, rbs(before[n.to_sym], n)] }
      if @outputs.any?
        after = after_point
        types = (after && locals_at(after.location.start_line, after.location.start_column)) || {} #: Hash[Symbol, untyped]
        @outputs = @outputs.map { |n, _| [n, rbs(types[n.to_sym], n)] }
        @returns = @outputs.size == 1 ? @outputs.fetch(0)[1] : "[#{@outputs.map { _1[1] }.join(', ')}]"
      elsif @value_used && !@tail_return
        last = @statements.fetch(-1)
        loc = last.location
        type = @types.type_at(path, loc.start_character_offset, loc.end_character_offset)
        @returns = rbs(type, "the value of line #{loc.start_line}")
      end
    end

    # The first statement after the lines, in the innermost body that has one.
    def after_point #: Prism::Node?
      last = @statements.fetch(-1)
      @ancestors.reverse_each do |node|
        next unless node.is_a?(Prism::StatementsNode)
        found = node.body.find { _1.location.start_offset >= last.location.end_offset }
        return found if found
      end
      nil
    end

    # @rbs type: untyped
    # @rbs what: String
    def rbs(type, what) #: String
      if type.nil?
        refuse("Steep has no type for #{what} at the cut")
        return "untyped"
      end
      if type.respond_to?(:free_variables) && type.free_variables.any?
        refuse("the type of #{what}, #{type}, holds a type variable of the method around the lines")
      end
      text = type.to_s
      @assumptions << Rename::Assumption.new(path: path, line: @first, reason: "#{what} is untyped, so the new method does not check it") if text == "untyped"
      text
    end

    def plan_edits #: void
      definition = @def or return
      member = declaration(definition) or return refuse("#{owner}##{definition.name} has no declaration in the project's own signature files",
        "declare it in sig/, so the new method's types sit beside it")
      if @tail_return || @early_return
        overloads = member[3].overloads
        return refuse("#{owner}##{definition.name} has #{overloads.size} overloads, so a return in the lines has no one type") unless overloads.size == 1
        type = overloads.fetch(0).method_type.type.return_type
        @returns = type.to_s
        if @early_return
          if may_be_nil?(type)
            return refuse("a void return has no value type", "declare a nullable return type") if type.is_a?(RBS::Types::Bases::Void)
            return refuse("a return inside a block could leave a different scope", "extract the guard outside the block") if @nested_return
            @flagged = true
            @returns = "[bool, #{type}]"
          else
            return refuse("a bare return can return nil", "declare a nullable return type") if @returns_in_cut.any? { !_1.arguments }
            @returns = type.is_a?(RBS::Types::Union) || type.is_a?(RBS::Types::Intersection) || type.is_a?(RBS::Types::Proc) ? "(#{type})?" : "#{type}?"
          end
        end
      end
      text = @source.text(path)
      first = @statements.fetch(0)
      last = @statements.fetch(-1)
      args = inputs.map(&:first)
      call = args.empty? ? name : "#{name}(#{args.join(', ')})"
      lhs = outputs.map(&:first).join(", ")
      call = "#{lhs} = #{call}" unless lhs.empty?
      if @early_return
        held = early_name(definition) or return
        column = text.byteslice(@source.offset(path, first.location.start_line, 0), first.location.start_column).to_s
        if @flagged
          flag = "#{held}_returned"
          return refuse("#{flag} is already in use", "choose another name for the new method") if definition.slice.match?(/\b#{Regexp.escape(flag)}\b/)
          call = "#{flag}, #{held} = #{call}\n#{column}return #{held} if #{flag}"
        else
          call = "#{held} = #{call}\n#{column}return #{held} unless #{held}.nil?"
        end
      end
      @edits << Rename::Edit.new(path: path, from: first.location.start_offset, to: last.location.end_offset, text: call, why: "call")

      indent = text.byteslice(@source.offset(path, definition.location.start_line, 0), definition.location.start_column).to_s
      indent = indent[/\A[ \t]*/].to_s
      code = text.byteslice(first.location.start_offset, last.location.end_offset - first.location.start_offset).to_s
      # The one value the lines hand back, set by the last of them, is what
      # the new method returns: the name would only be read once, right there.
      if outputs.size == 1 && last.is_a?(Prism::LocalVariableWriteNode) && last.name.to_s == outputs[0][0]
        code = text.byteslice(first.location.start_offset, last.location.start_offset - first.location.start_offset).to_s + last.value.slice
      end
      return if @flagged && !tag_returns(code, first.location.start_offset)
      body = reindent(code, first.location.start_column, indent + "  ") or return
      unless outputs.empty? || (outputs.size == 1 && last.is_a?(Prism::LocalVariableWriteNode) && last.name.to_s == outputs[0][0])
        body += "\n#{indent}  #{outputs.size == 1 ? outputs[0][0] : "[#{outputs.map(&:first).join(', ')}]"}"
      end
      body += "\n#{indent}  #{@flagged ? '[false, nil]' : 'nil'}" if @early_return
      head = args.empty? ? "private def #{name}" : "private def #{name}(#{args.join(', ')})"
      comment = text.include?("rbs_inline: enabled") ? "#{indent}#: #{signature}\n" : ""
      added = "\n\n#{comment}#{indent}#{head}\n#{body}\n#{indent}end"
      @edits << Rename::Edit.new(path: path, from: definition.location.end_offset, to: definition.location.end_offset, text: added, why: "def")
      relative, stop, rbs_indent, = member
      @edits << Rename::Edit.new(path: relative, from: stop, to: stop, text: "\n#{rbs_indent}private def #{name}: #{signature}", why: "signature")
    end

    # A return of nil must leave the caller too. The flag distinguishes
    # that path from falling through, without testing the value itself.
    # @rbs code: String
    # @rbs base: Integer
    def tag_returns(code, base) #: bool?
      stop = base + code.bytesize
      @returns_in_cut.reverse_each do |node|
        args = Array(node.arguments&.arguments)
        if args.size > 1 || args.first.is_a?(Prism::SplatNode) || args.first.is_a?(Prism::KeywordHashNode) || node.location.end_offset > stop
          return refuse("the return has no single independent value", "return one expression on its own")
        end
        value = args.first&.slice || "nil"
        arg = args.first
        value = "(#{value})" if arg.is_a?(Prism::CallNode) && !arg.opening_loc && arg.arguments
        start = node.location.start_offset
        code[start - base...node.location.end_offset - base] = "return [true, #{value}]"
        stop = start
      end
      true
    end

    # @rbs type: RBS::Types::t
    def may_be_nil?(type) #: bool
      case type
      when RBS::Types::Optional, RBS::Types::Bases::Nil, RBS::Types::Bases::Any, RBS::Types::Bases::Top, RBS::Types::Bases::Void
        true
      when RBS::Types::Union
        type.types.any? { may_be_nil?(_1) }
      else
        false
      end
    end

    # The local the call keeps the new method's value in, named after it,
    # which the method around the lines must not use.
    # @rbs definition: Prism::DefNode
    def early_name(definition) #: String?
      held = name.delete_suffix("?").delete_suffix("!")
      held = "#{held}_value" if held == name || definition.slice.match?(/\b#{Regexp.escape(held)}\b/)
      return held unless definition.slice.match?(/\b#{Regexp.escape(held)}\b/)
      refuse("#{held} is a name the method uses already", "choose another name for the new method")
    end

    # @rbs code: String
    # @rbs base: Integer
    # @rbs indent: String
    def reindent(code, base, indent) #: String?
      lines = code.split("\n", -1)
      out = lines.each_with_index.map do |line, i|
        if i.zero?
          indent + line
        elsif line.strip.empty?
          ""
        else
          lead = line[/\A */].to_s.size
          return refuse("line #{@first + i} is indented less than the first line") if lead < base
          indent + line[base..].to_s
        end
      end
      out.join("\n")
    end

    # The declaration of the method around the lines, in the project's own
    # signature file: the new method's RBS goes right after it. It gives the
    # file, the offset after the declaration, its indent, and the member.
    # @rbs definition: Prism::DefNode
    def declaration(definition) #: [String, Integer, String, RBS::AST::Members::MethodDefinition]?
      @hierarchy.own_files_of(owner).each do |full|
        text = File.binread(full).force_encoding(Encoding::UTF_8)
        _, _, decls = RBS::Parser.parse_signature(RBS::Buffer.new(name: Pathname(full), content: text))
        each_member(decls, nil) do |klass, member|
          next unless klass == owner && member.is_a?(RBS::AST::Members::MethodDefinition)
          next unless member.name == definition.name && %i[instance singleton_instance].include?(member.kind)
          loc = member.location or next
          stop = text[0, loc.end_pos].to_s.bytesize
          start = text[0, loc.start_pos].to_s.bytesize
          line_start = (text.byteslice(0, start).to_s.rindex("\n") || -1) + 1
          indent = text.byteslice(line_start, start - line_start).to_s[/\A[ \t]*/].to_s
          relative = Pathname(full).relative_path_from(Pathname(File.expand_path(@source.root))).to_s
          return [relative, stop, indent, member]
        end
      end
      nil
    end

    # @rbs decls: Array[untyped]
    # @rbs outer: String?
    # @rbs &block: (String, untyped) -> void
    def each_member(decls, outer, &block) #: void
      decls.each do |d|
        next unless d.is_a?(RBS::AST::Declarations::Class) || d.is_a?(RBS::AST::Declarations::Module)
        name = d.name.absolute? || outer.nil? ? d.name.to_s : "#{outer}::#{d.name}"
        name = "::#{name}" unless name.start_with?("::")
        d.members.each { block.call(name, _1) }
        each_member(d.members, name, &block)
      end
    end
  end
end
