# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # A straight-line assignment starts a new role for a local. Reads in the
  # right-hand side still see the previous value, including at the next write.
  class SplitLocal < InlineLocal
    # @rbs @steep: SteepCalls
    # @rbs @before: Calls
    # @rbs @new: String
    # @rbs @reads: Array[Prism::LocalVariableReadNode]
    # @rbs @types: Array[String]

    # @rbs source: Source
    # @rbs path: String
    # @rbs line: Integer
    # @rbs steep: SteepCalls
    # @rbs before: Calls
    # @rbs name: String
    def initialize(source, path, line, steep, before, name:) #: void
      @steep = steep
      @before = before
      @new = name
      @reads = []
      @types = []
      super(source, path, line)
    end

    # @rbs after: Calls
    # @rbs steep: SteepCalls
    def differences(after, steep) #: Array[[String, Integer, Integer]]
      changes = @before.differences(after, [])
      if @before.ruby_paths != after.ruby_paths || @before.signature_paths != after.signature_paths
        changes << ["files Steep checked", 1, 0]
      end
      changes << ["types of reads of #{@name} and #{@new}", 1, 0] unless @types == types(steep)
      changes
    end

    private

    def plan #: void
      unless @before.ruby_paths.include?(@path) && @before.untyped_paths.empty? && @source.tree(@path).success?
        return refuse("Steep has not typed every file", "choose a checked Ruby file and fix parse errors first")
      end
      found = assignment or return refuse("no assignment to a local here", "choose a line like parts = text.split")
      node, statements, scope = found
      @name = node.name.to_s
      unless scope.is_a?(Prism::DefNode) && scope.body.equal?(statements) &&
          statements.body.count { _1.location.start_line == @line } == 1
        return refuse("the assignment is not a separate statement directly in a method", "select a method-level assignment outside branches and exception handlers")
      end
      unless @new.match?(/\A[a-z_]\w*\z/) && !Move::KEYWORDS.include?(@new) && !scope.locals.include?(@new.to_sym)
        return refuse("#{@new} is not a free local name", "choose a fresh lowercase name distinct from the method's parameters and locals")
      end
      # A parameter can still be forwarded by an implicit super, even if
      # there is no corresponding local read in the syntax tree.
      if scope.parameters&.slice&.match?(/\b#{Regexp.escape(@name)}\b/)
        return refuse("#{@name} is a method parameter", "choose a local that is not also an argument")
      end
      return unless safe_scope?(scope)
      writes, @reads = uses(scope, node.name)
      unless writes.size > 1 && writes.all? { _1.is_a?(Prism::LocalVariableWriteNode) && statements.body.include?(_1) && !heredoc?(_1) }
        return refuse("the writes to #{@name} are not repeated simple assignments in sequence", "choose a local assigned directly in the method at least twice without conditional writes or heredocs")
      end
      if @reads.any? { !_1.depth.zero? }
        return refuse("a closure captures #{@name} across assignments", "keep one binding or pass each value explicitly")
      end
      return unless annotations_clear?(scope, writes)
      following = writes.find { _1.location.start_offset > node.location.start_offset }
      selected = @reads.select do |read|
        read.location.start_offset >= node.location.end_offset && (!following || read.location.start_offset < following.location.end_offset)
      end
      return refuse("nothing reads this value of #{@name}", "choose an assignment whose value is used") if selected.empty?

      @types = types(@steep)
      if @types.any? { _1.empty? || _1.match?(/\buntyped\b/) }
        return refuse("Steep cannot determine the type of every read of #{@name}", "give the expressions concrete types first")
      end
      edit(node.name_loc.start_offset, node.name_loc.end_offset, @new, "assignment")
      selected.sort_by { _1.location.start_offset }.each { edit(_1.location.start_offset, _1.location.end_offset, @new, "read") }
      preview
    end

    # The lexical intervals above are valid only if execution cannot return
    # to an earlier read, bypass a write or observe the local table itself.
    # @rbs scope: Prism::DefNode
    def safe_scope?(scope) #: bool
      stack = scope.compact_child_nodes
      while (node = stack.pop)
        case node
        when Prism::ForNode, Prism::WhileNode, Prism::UntilNode, Prism::RedoNode, Prism::RetryNode,
             Prism::RescueNode, Prism::EnsureNode, Prism::RescueModifierNode, Prism::DefNode,
             Prism::ClassNode, Prism::ModuleNode, Prism::SingletonClassNode
          refuse("the method has a loop, exception path or nested definition", "isolate the assignments in a straight-line method first")
        when Prism::ImplicitNode
          if node.value.is_a?(Prism::LocalVariableReadNode) && node.value.name.to_s == @name
            refuse("an implicit keyword or hash value reads #{@name}", "write the value explicitly as #{@name}: #{@name}")
          end
        when Prism::CallNode
          if node.receiver.nil? && node.name.to_s == @new
            refuse("a bare call uses #{@new}", "choose another name or qualify that call first")
          elsif %i[binding local_variables eval local_variable_get local_variable_set local_variable_defined?
                   send public_send __send__ method].include?(node.name)
            refuse("the method can inspect local bindings through #{node.name}", "remove the dependency on local names first")
          end
        end
        return false unless ok?
        stack.concat(node.compact_child_nodes)
      end
      true
    end

    # @rbs scope: Prism::DefNode
    # @rbs writes: Array[Prism::Node]
    def annotations_clear?(scope, writes) #: bool
      @source.tree(@path).comments.each do |comment|
        line = comment.location.start_line
        next unless line.between?(scope.location.start_line, scope.location.end_line)
        text = comment.location.slice
        next unless text.match?(/\A#\s*(?:@type|@rbs|:|\[)/)
        if writes.any? { _1.location.end_line == line } || text.match?(/\b(?:#{Regexp.escape(@name)}|#{Regexp.escape(@new)})\b/)
          refuse("a type comment can belong to either binding", "separate the type information from the local first")
          return false
        end
      end
      true
    end

    def preview #: void
      changed = @source.text(@path).dup
      edits.reverse_each { changed[_1.from..._1.to] = _1.text.b }
      parsed = Prism.parse(changed, filepath: @path)
      unless parsed.success? && same_roles?(@source.tree(@path).value, parsed.value)
        edits.clear
        return refuse("the new local changes how Ruby parses a name", "choose a name that captures no existing use")
      end
      trial = SteepCalls.new(@source.root, overrides: { @path => changed.force_encoding(Encoding::UTF_8) })
      unless differences(trial.calls, trial).empty?
        edits.clear
        refuse("the split changes a read type, call or diagnostic", "keep the local or improve its type information first")
      end
    end

    # Reparse to catch the reverse capture too. Removing a local's first
    # assignment can turn a later reference back into a method call.
    # @rbs old: Prism::Node
    # @rbs fresh: Prism::Node
    def same_roles?(old, fresh) #: bool
      return false unless old.type == fresh.type
      case old
      when Prism::LocalVariableReadNode, Prism::LocalVariableWriteNode
        return false unless fresh.is_a?(Prism::LocalVariableReadNode) || fresh.is_a?(Prism::LocalVariableWriteNode)
        expected = edits.any? { _1.from == old.location.start_offset } ? @new : old.name.to_s
        return false unless fresh.depth == old.depth && fresh.name.to_s == expected
      when Prism::CallNode
        return false unless fresh.is_a?(Prism::CallNode) && fresh.name == old.name
      end
      left = old.compact_child_nodes
      right = fresh.compact_child_nodes
      left.size == right.size && left.each_index.all? { same_roles?(left.fetch(_1), right.fetch(_1)) }
    end

    # Compare every read of the original local, including unchanged reads
    # on the right of an assignment. Steep counts characters, Prism edits bytes.
    # @rbs steep: SteepCalls
    def types(steep) #: Array[String]
      @reads.map do |read|
        loc = read.location
        shift = edits.count { _1.from < loc.start_offset } * (@new.size - @name.size)
        length = edits.any? { _1.from == loc.start_offset } ? @new.size : @name.size
        from = loc.start_character_offset + shift
        steep.type_at(@path, from, from + length).to_s
      end
    end
  end
end
