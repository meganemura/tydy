# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Required positional parameters that travel together, turned into one
  # parameter object: `def weigh(amount, unit, note)` becomes
  # `def weigh(weight, note)` beside `Weight = Data.define(:amount, :unit)`,
  # each read of `amount` in the body becomes `weight.amount`, and
  # `weigh(1, "kg", "")` becomes `weigh(Tally::Weight.new(amount: 1, unit: "kg"), "")`.
  # The members are read in the order the arguments were written, so the
  # arguments run in the same order. The class's signature takes the
  # parameters' types from the method's signature.
  class Group < Plan
    # @rbs @names: Array[String]
    # @rbs @klass: String
    # @rbs @local: String
    # @rbs @types: Array[RBS::Types::t]

    # @rbs rename: Rename
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs names: Array[String]
    # @rbs klass: String
    # @rbs local: String?
    def initialize(rename, source, hierarchy, names:, klass:, local: nil) #: void
      super(rename, source, hierarchy)
      @names = names
      @klass = klass
      @local = local || klass.gsub(/([A-Z]+)([A-Z][a-z])/, '\1_\2').gsub(/([a-z\d])([A-Z])/, '\1_\2').downcase
      @types = []
      plan
      @blockers = @blockers.uniq
    end

    # The class as a call site writes it.
    def written #: String
      owner = target.owner.delete_prefix("::")
      owner.empty? ? @klass : "#{owner}::#{@klass}"
    end

    private

    def plan #: void
      return refuse("", 0, "#{@klass} is not a constant name") unless @klass.match?(/\A[A-Z][A-Za-z0-9_]*\z/)
      return refuse("", 0, "#{@local} is not a local variable name") unless @local.match?(/\A[a-z_][a-z0-9_]*\z/)
      return refuse("", 0, "a parameter object takes two parameters or more") unless @names.size >= 2 && @names.uniq == @names
      return unless alone? && plain_places? && free? && find_def
      definition = @def or return
      line = definition.location.start_line
      params = definition.parameters or return refuse(@def_path, line, "#{target} takes no parameters")
      indexes = @names.map { required_index(_1) or return }
      first = indexes.min.to_i
      unless indexes == (first...first + indexes.size).to_a
        return refuse(@def_path, line, "#{@names.join(',')} are not next to each other in this order", "reorder the parameters first")
      end
      return unless body_reads_only?
      nodes = params.requireds[first, @names.size] || []
      edit(@def_path, nodes.fetch(0).location.start_offset, nodes.fetch(-1).location.end_offset, @local, "def")
      body_reads
      calls.each { pack(_1, first) }
      return unless change_inline_types { |fn| grouped(fn, first) }
      param_comments
      return unless change_signatures { |fn| grouped(fn, first) }
      if @types.size != @names.size
        @edits.clear
        return refuse(@def_path, line, "#{target} has no RBS signature for #{@names.join(', ')}",
          "declare #{target} in RBS or with a #: comment before grouping")
      end
      define
    end

    # The class must be new in the owner, and the local new in the method.
    def free? #: bool
      name = RBS::TypeName.parse("#{target.owner.start_with?('::') ? '' : '::'}#{target.owner}::#{@klass}")
      if @hierarchy.env.class_decls.key?(name) || @hierarchy.env.constant_decls.key?(name)
        return !!refuse("", 0, "#{name} is a constant already", "choose another name")
      end
      true
    end

    # The body may only read the parameters: a write would change the
    # object's member, which is frozen. The new local must name nothing the
    # body names, not even a call without a receiver, which it would hide.
    def body_reads_only? #: bool
      definition = @def or return false
      line = definition.location.start_line
      names = Array(definition.parameters&.compact_child_nodes).map { param_name(_1).to_s }
      return !!refuse(@def_path, line, "#{@local} is a parameter of #{target} already") if names.include?(@local)
      stack = [definition.body] #: Array[Prism::Node?]
      while (node = stack.pop)
        case node
        when Prism::LocalVariableWriteNode, Prism::LocalVariableOperatorWriteNode, Prism::LocalVariableOrWriteNode,
             Prism::LocalVariableAndWriteNode, Prism::LocalVariableTargetNode
          return !!refuse(@def_path, node.location.start_line, "the body sets #{node.name}", "set another local") if @names.include?(node.name.to_s)
          return !!refuse(@def_path, node.location.start_line, "#{@local} is a local of #{target} already", "pass another name with --as") if node.name.to_s == @local
        when Prism::LocalVariableReadNode, Prism::RequiredParameterNode, Prism::OptionalParameterNode, Prism::BlockLocalVariableNode
          return !!refuse(@def_path, node.location.start_line, "#{@local} is a local of #{target} already", "pass another name with --as") if node.name.to_s == @local
        when Prism::CallNode
          if node.receiver.nil? && node.name.to_s == @local
            return !!refuse(@def_path, node.location.start_line, "the body calls #{@local}, which the new parameter would hide", "pass another name with --as")
          end
          if node.receiver.nil? && %i[binding local_variables].include?(node.name)
            return !!refuse(@def_path, node.location.start_line, "the body calls #{node.name}, which sees the parameters")
          end
        when Prism::ForwardingSuperNode
          return !!refuse(@def_path, node.location.start_line, "a bare super passes the parameters on as they came")
        end
        node.compact_child_nodes.each { stack << _1 }
      end
      true
    end

    # Each read of a grouped parameter becomes a read of its member.
    def body_reads #: void
      definition = @def or return
      stack = [[definition.body, 0]] #: Array[[Prism::Node?, Integer]]
      while (item = stack.pop)
        node, depth = item
        next unless node
        if node.is_a?(Prism::LocalVariableReadNode) && node.depth == depth && @names.include?(node.name.to_s)
          edit(@def_path, node.location.start_offset, node.location.end_offset, "#{@local}.#{node.name}", "def")
        end
        inner = depth + (node.is_a?(Prism::BlockNode) || node.is_a?(Prism::LambdaNode) ? 1 : 0)
        node.compact_child_nodes.each { stack << [_1, inner] }
      end
    end

    # @rbs found: Rename::Edit
    # @rbs first: Integer
    def pack(found, first) #: void
      call = call_at(found) or return refuse(found.path, line_of(found), "the call is not a plain call")
      line = call.location.start_line
      args = call.arguments&.arguments || []
      return refuse(found.path, line, "a splat may hold the arguments") if args.any? { _1.is_a?(Prism::SplatNode) || _1.is_a?(Prism::ForwardingArgumentsNode) }
      packed = args[first, @names.size] || []
      if packed.size < @names.size || packed.any? { _1.is_a?(Prism::KeywordHashNode) || _1.is_a?(Prism::BlockArgumentNode) }
        return refuse(found.path, line, "the call passes fewer arguments than the method requires")
      end
      text = @source.text(found.path)
      members = @names.each_with_index.map do |name, i|
        loc = packed.fetch(i).location
        slice = text.byteslice(loc.start_offset, loc.length).to_s.dup.force_encoding(Encoding::UTF_8)
        unless slice.valid_encoding?
          return refuse(found.path, line, "the argument is not valid UTF-8", "encode the file in UTF-8 before grouping")
        end
        "#{name}: #{slice}"
      end
      edit(found.path, packed.fetch(0).location.start_offset, packed.fetch(-1).location.end_offset, "#{written}.new(#{members.join(', ')})", "call")
    end

    # The `# @rbs NAME: TYPE` lines above the def: the first grouped one
    # becomes the new parameter's, and the others go, so rbs-inline reads no
    # parameter the def no longer has.
    def param_comments #: void
      definition = @def or return
      text = @source.text(@def_path)
      stop = line_start(text, definition.location.start_offset)
      from = stop
      from = line_start(text, from - 1) while from.positive? && comment_line?(text, line_start(text, from - 1), from)
      first = true
      while from < stop
        to = line_end(text, from)
        line = text.byteslice(from, to - from).to_s
        match = line.match(/\A(\s*#\s*@rbs\s+)(\w+):/)
        if match && @names.include?(match[2].to_s)
          edit(@def_path, from, to, first ? "#{match[1]}#{@local}: #{@klass}\n" : "", "def")
          first = false
        end
        from = to
      end
    end
    
    # @rbs fn: RBS::Types::Function
    # @rbs first: Integer
    def grouped(fn, first) #: RBS::Types::Function?
      return unless fn.required_positionals.size >= first + @names.size
      @types = fn.required_positionals[first, @names.size].to_a.map(&:type) if @types.empty?
      owner = RBS::TypeName.parse("#{target.owner.start_with?('::') ? '' : '::'}#{target.owner}")
      type = RBS::Types::ClassInstance.new(name: RBS::TypeName.new(name: @klass.to_sym, namespace: owner.to_namespace), args: [], location: nil)
      param = RBS::Types::Function::Param.new(type: type, name: @local.to_sym, location: nil)
      list = fn.required_positionals
      fn.update(required_positionals: list.first(first) + [param] + list.drop(first + @names.size))
    end

    # `Weight = Data.define(:amount, :unit)` above the def, with `#:` types
    # in an rbs-inline file, and the class in the RBS above the method.
    def define #: void
      definition = @def or return
      text = @source.text(@def_path)
      span = def_span or return
      from = span.first
      from += 1 if text.byteslice(from, 1) == "\n"
      indent = text.byteslice(line_start(text, definition.location.start_offset), definition.location.start_offset - line_start(text, definition.location.start_offset)).to_s[/\A[ \t]*/].to_s
      symbols = @names.map { ":#{_1}" }
      ruby = if text.include?("rbs_inline: enabled")
        members = symbols.zip(@types).each_with_index.map { |(symbol, type), i| "#{indent}  #{symbol}#{i == symbols.size - 1 ? '' : ','} #: #{type}\n" }
        "#{indent}#{@klass} = Data.define(\n#{members.join}#{indent})\n\n"
      else
        "#{indent}#{@klass} = Data.define(#{symbols.join(', ')})\n\n"
      end
      edit(@def_path, from, from, ruby, "def")
      lines = signature_lines or return
      lines.each do |path, start, _stop, line|
        pad = line[/\A\s*/].to_s
        readers = @names.zip(@types).map { |name, type| "#{pad}  attr_reader #{name}: #{type}\n" }
        positional = @names.zip(@types).map { |name, type| "#{type} #{name}" }.join(", ")
        keywords = @names.zip(@types).map { |name, type| "#{name}: #{type}" }.join(", ")
        member_tuple = "[ #{symbols.join(', ')} ]"
        rbs = "#{pad}class #{@klass} < Data\n#{readers.join}" \
              "#{pad}  def self.new: (#{positional}) -> instance\n" \
              "#{pad}              | (#{keywords}) -> instance\n" \
              "#{pad}  def self.members: () -> #{member_tuple}\n" \
              "#{pad}  def members: () -> #{member_tuple}\n" \
              "#{pad}end\n\n"
        edit(path, start, start, rbs, "signature")
      end
    end
  end
end
