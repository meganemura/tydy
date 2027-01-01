# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Rename storage in every body of one class. Neither calls nor method
  # signatures identify a read, so check the inverse plan on fresh trees.
  class RenameIvar
    # @rbs @calls: Calls
    # @rbs @source: Source
    # @rbs @hierarchy: Hierarchy
    # @rbs @owner: String
    # @rbs @old: String
    # @rbs @new: String
    # @rbs @typed: Array[String]

    attr_reader :edits #: Array[Rename::Edit]
    attr_reader :blockers #: Array[Rename::Blocker]
    attr_reader :type #: RBS::Types::t?

    # @rbs calls: Calls
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs owner: String
    # @rbs old: String
    # @rbs new: String
    def initialize(calls, source, hierarchy, owner:, old:, new:) #: void
      @calls = calls
      @source = source
      @hierarchy = hierarchy
      @owner = "::" + owner.delete_prefix("::")
      @old = old
      @new = new
      @typed = calls.ruby_paths - calls.untyped_paths
      @edits = []
      @blockers = []
      @type = nil
      plan
    end

    def ok? #: bool
      blockers.empty?
    end

    def assumption #: String
      "no outside code reflects on #{@old} or #{@new} or relies on the stored layout of #{@owner}"
    end

    def write #: Hash[String, String]
      before = {} #: Hash[String, String]
      edits.group_by(&:path).each do |path, list|
        text = @source.text(path)
        before[path] = text
        out = text.dup
        list.reverse_each { |edit| out[edit.from...edit.to] = edit.text.b }
        File.binwrite(File.join(@source.root, path), out)
      end
      before
    rescue StandardError
      before&.each { |path, text| File.binwrite(File.join(@source.root, path), text) }
      raise
    end

    # A surviving old name would collide in reverse. Every new occurrence
    # must also have the same role and adjusted byte position as before.
    # @rbs after: Calls
    def differences(after) #: Array[[String, Integer, Integer]]
      changes = @calls.differences(after, [])
      return changes unless changes.empty?
      root = @source.root
      inverse = RenameIvar.new(after, Source.new(root, after.ruby_paths), Hierarchy.load(after, root),
                               owner: @owner, old: @new, new: @old)
      unless inverse.ok? && inverse.type == type && inverse.edits == reversed_edits
        changes << ["reads, writes or declaration of #{@owner} #{@new} differ", 0, 1]
      end
      changes
    end

    private

    def reversed_edits #: Array[Rename::Edit]
      edits.group_by(&:path).flat_map do |path, list|
        list.each_with_index.map do |edit, i|
          at = edit.from + i * (@new.bytesize - @old.bytesize)
          Rename::Edit.new(path: path, from: at, to: at + @new.bytesize, text: @old, why: edit.why)
        end
      end
    end

    # @rbs path: String
    # @rbs line: Integer
    # @rbs reason: String
    # @rbs fix: String
    def refuse(path, line, reason, fix) #: nil
      blockers << Rename::Blocker.new(path: path, line: line, reason: reason, fix: fix)
      nil
    end

    def plan #: void
      unless @owner.match?(/\A(?:::[A-Z]\w*)+\z/) && [@old, @new].all? { _1.match?(/\A@[a-z_]\w*\z/) } && @old != @new
        return refuse("", 0, "expected a class and two distinct instance variables", "use names like Box @title @caption")
      end
      signature
      return unless ok?
      @source.ruby_paths.each { scan(_1) }
      outside = @source.project_files.grep(/\.rbs\z/) - @calls.signature_paths
      (@source.template_paths + outside).each do |path|
        next unless File.file?(File.join(@source.root, path)) && mentions?(@source.text(path))
        refuse(path, 0, "a file outside the check mentions #{@old} or #{@new}", "check the signature or remove the dependency on the variable")
      end
      if ok? && edits.size == 1
        refuse("", 0, "#{@owner} never uses #{@old} in its instance methods", "choose a variable with a checked implementation")
      end
      edits.sort_by! { [_1.path, _1.from] }
    end

    # The default ancestors are the only ones whose storage we assume
    # independent. A subclass can write a second slot on the same object.
    def signature #: void
      entry = @hierarchy.env.class_decls[RBS::TypeName.parse(@owner)]
      fix = "choose a class with one handwritten declaration of #{@old}"
      own = @hierarchy.own_files_of(@owner)
      unless entry && !own.empty?
        return refuse("", 0, "#{@owner} is not a project class", fix)
      end
      if (child = @hierarchy.below(@owner).first)
        return refuse("", 0, "#{child} inherits #{@owner} and could share #{@old} or #{@new}", "choose a class without subclasses")
      end
      entry.each_decl do |decl|
        if !own.include?(File.expand_path(decl.location&.buffer&.name.to_s, @source.root))
          return refuse("", 0, "a library also declares #{@owner}", "choose a class defined only in the project")
        end
        unless decl.is_a?(RBS::AST::Declarations::Class) && (!decl.super_class || decl.super_class.name.to_s == "::Object")
          return refuse("", 0, "#{@owner} may share instance variables with an ancestor", "choose a direct subclass of Object")
        end
        decl.members.each do |member|
          case member
          when RBS::AST::Members::Include, RBS::AST::Members::Prepend
            return refuse("", 0, "#{@owner} mixes in #{member.name}", "choose a class without mixins")
          when RBS::AST::Members::AttrReader, RBS::AST::Members::AttrWriter, RBS::AST::Members::AttrAccessor
            next if member.kind == :singleton || member.ivar_name == false
            name = (member.ivar_name || "@#{member.name}").to_s
            if [@old, @new].include?(name)
              return refuse("", 0, "an RBS attribute uses #{name}", "write the accessor and its signature explicitly")
            end
          when RBS::AST::Members::InstanceVariable
            if member.name.to_s == @new
              return refuse("", 0, "#{@owner} already declares #{@new}", "choose an unused variable")
            end
            next unless member.name.to_s == @old
            loc = member.location&.[](:name)
            return refuse("", 0, "no unique declaration of #{@old}", fix) unless loc && !@type
            full = File.expand_path(loc.buffer.name.to_s, @source.root)
            path = full.delete_prefix(File.join(File.expand_path(@source.root), ""))
            unless @calls.signature_paths.include?(path) && !path.split("/").include?("generated") &&
                !@source.text(path).match?(/^#.*(?:generated|do not edit)/i)
              return refuse(path, loc.start_line, "the signature is generated or outside the project", "edit the generator's source or choose a handwritten signature")
            end
            @type = member.type
            edit(path, loc.buffer.content[0, loc.start_pos].to_s.bytesize, "signature")
          end
        end
      end
      refuse("", 0, "#{@owner} does not declare #{@old}", fix) unless @type
    end

    # @rbs text: String
    def mentions?(text) #: bool
      text.match?(/(?:#{Regexp.escape(@old)}|#{Regexp.escape(@new)})\b/)
    end

    NAMED_REFLECTION = %i[instance_variable_get instance_variable_set instance_variable_defined? remove_instance_variable].freeze #: Array[Symbol]
    REFLECTION = (NAMED_REFLECTION + %i[instance_variables instance_eval instance_exec class_eval class_exec module_eval module_exec eval]).freeze #: Array[Symbol]
    ANCESTORS = %w[::Object ::Kernel ::BasicObject].freeze #: Array[String]
    PERSISTENCE = %i[marshal_dump marshal_load _dump _load encode_with init_with to_yaml].freeze #: Array[Symbol]

    # @rbs path: String
    def scan(path) #: void
      tree = @source.tree(path)
      unless tree.success?
        return refuse(path, 0, "Ruby could not be parsed", "fix the syntax and check the file again")
      end
      tree.comments.each do |comment|
        text = comment.location.slice
        if text.match?(/\A#\s*(?:@rbs|@type|:)/) && mentions?(text)
          refuse(path, comment.location.start_line, "a type comment names an instance variable", "move the declaration to a handwritten signature")
        end
      end
      @source.each_visit(path) do |visit|
        node = visit.node
        line = node.location.start_line
        case node
        when Prism::InstanceVariableReadNode, Prism::InstanceVariableWriteNode, Prism::InstanceVariableTargetNode,
             Prism::InstanceVariableOrWriteNode, Prism::InstanceVariableAndWriteNode, Prism::InstanceVariableOperatorWriteNode
          reference(path, visit, node.name.to_s, node.type.to_s.delete_prefix("instance_variable_").delete_suffix("_node"))
        when Prism::SymbolNode, Prism::StringNode
          if node.unescaped.valid_encoding? && (mentions?(node.unescaped) || REFLECTION.any? { _1.to_s == node.unescaped })
            refuse(path, line, "a literal could refer to an instance variable by name", "replace reflection with an explicit method")
          end
        when Prism::ConstantWriteNode, Prism::ConstantOrWriteNode, Prism::ConstantAndWriteNode, Prism::ConstantOperatorWriteNode
          constant_assignment(path, line, node.name.to_s, node.value)
        when Prism::ConstantPathWriteNode, Prism::ConstantPathOrWriteNode, Prism::ConstantPathAndWriteNode, Prism::ConstantPathOperatorWriteNode
          constant_assignment(path, line, node.target.name.to_s, node.value)
        when Prism::MultiWriteNode
          if node.breadth_first_search { |part| part.is_a?(Prism::ConstantTargetNode) || part.is_a?(Prism::ConstantPathTargetNode) }
            constant_assignment(path, line, "", node.value)
          end
        when Prism::ConstantTargetNode, Prism::ConstantPathTargetNode
          constant_assignment(path, line, node.name.to_s, nil)
        when Prism::SingletonClassNode
          if (!node.expression.is_a?(Prism::SelfNode) || !visit.scopes.empty?) && mentions?(node.slice)
            refuse(path, line, "a singleton class may belong to an instance of #{@owner}", "move the access to the class's own methods")
          end
        when Prism::ClassNode
          class_body(path, visit.owner, node)
        when Prism::CallNode
          call(path, visit, node)
        when Prism::DefNode
          if (!visit.scopes.empty? || (node.receiver && !node.receiver.is_a?(Prism::SelfNode))) && mentions?(node.slice)
            refuse(path, line, "this method may run with a different self", "move the access to the class's own methods")
          elsif visit.owner == @owner && PERSISTENCE.include?(node.name)
            refuse(path, line, "#{node.name} may persist instance state", "preserve the stored layout or migrate it explicitly")
          end
        end
      end
    end

    # @rbs path: String
    # @rbs line: Integer
    # @rbs name: String
    # @rbs value: Prism::Node?
    def constant_assignment(path, line, name, value) #: void
      if name == @owner.split("::").last || (value && mentions_owner?(value))
        refuse(path, line, "a constant assignment may alias #{@owner}", "use a named class with no aliases")
      end
    end

    # Whitespace or comments after :: do not change constant lookup.
    # @rbs node: Prism::Node
    def mentions_owner?(node) #: bool
      return node.name.to_s == @owner.split("::").last if node.is_a?(Prism::ConstantPathNode)
      leaf = @owner.split("::").last
      !!node.breadth_first_search do |part|
        (part.is_a?(Prism::ConstantReadNode) || part.is_a?(Prism::ConstantPathNode)) && part.name.to_s == leaf
      end
    end

    # @rbs path: String
    # @rbs parent: String
    # @rbs node: Prism::ClassNode
    def class_body(path, parent, node) #: void
      name = node.constant_path.slice
      full = name.start_with?("::") ? name : "#{parent == '::Object' ? '' : parent}::#{name}"
      base = node.superclass&.slice
      line = node.location.start_line
      if full == @owner
        unless @typed.include?(path) && (!base || %w[Object ::Object].include?(base))
          refuse(path, line, "a body of #{@owner} is unchecked or inherits state", "check every body and choose a direct subclass of Object")
        end
      elsif mentions_owner?(node.constant_path)
        refuse(path, line, "#{name} may reopen #{@owner} through its enclosing namespace", "use the same class path throughout")
      elsif (superclass = node.superclass) && mentions_owner?(superclass)
        refuse(path, line, "#{full} can inherit #{@owner}", "choose a class without subclasses")
      end
    end

    # @rbs path: String
    # @rbs visit: Source::Visit
    # @rbs node: Prism::CallNode
    def call(path, visit, node) #: void
      line = node.location.start_line
      receiver = node.receiver&.slice.to_s.split("::").last
      if %i[send __send__ public_send].include?(node.name)
        method = node.arguments&.arguments&.first
        if (method.is_a?(Prism::SymbolNode) || method.is_a?(Prism::StringNode)) &&
            method.unescaped.valid_encoding? &&
            method.unescaped.match?(/\A(?:attr(?:_reader|_writer|_accessor)?|include|prepend|extend|define_method)\z/)
          return refuse(path, line, "#{node.name} can generate accessors or mix in instance state", "write the methods explicitly")
        end
      end
      if REFLECTION.include?(node.name) && !named_other_ivar_reflection?(node)
        return refuse(path, line, "#{node.name} may reach the variable dynamically", "replace reflection with an explicit method")
      end
      if (%w[Marshal YAML Psych].include?(receiver.to_s) && !safe_yaml_load?(node)) || node.name == :to_yaml
        return refuse(path, line, "#{node.name} may persist instance state", "verify and migrate stored objects explicitly")
      end
      if node.name == :new && receiver == "Class" && node.arguments&.arguments&.first&.slice.to_s.split("::").last == @owner.split("::").last
        return refuse(path, line, "Class.new can create a subclass of #{@owner}", "choose a class without subclasses")
      end
      return unless affects_owner_mixin?(visit, node, receiver.to_s)
      case node.name
      when :include, :prepend, :extend, :define_method
        refuse(path, line, "#{node.name} may share instance state", "use ordinary instance methods in a class without mixins")
      when :attr, :attr_reader, :attr_writer, :attr_accessor
        Array(node.arguments&.arguments).each do |arg|
          next if (arg.is_a?(Prism::SymbolNode) || arg.is_a?(Prism::StringNode)) && ![@old, @new].include?("@#{arg.unescaped}")
          return refuse(path, line, "#{node.name} may read or write #{@old} or #{@new}", "write the accessor explicitly")
        end
      end
    end

    # @rbs node: Prism::CallNode
    def named_other_ivar_reflection?(node) #: bool
      return false unless NAMED_REFLECTION.include?(node.name)
      arg = node.arguments&.arguments&.first
      return false unless arg.is_a?(Prism::SymbolNode) || arg.is_a?(Prism::StringNode)
      arg.unescaped.valid_encoding? && ![@old, @new].include?(arg.unescaped)
    end

    # YAML.safe_load / Psych.safe_load (and safe_load_file) only instantiate
    # basic YAML types unless permitted_classes: can include the target class.
    # @rbs node: Prism::CallNode
    def safe_yaml_load?(node) #: bool
      return false unless %i[safe_load safe_load_file].include?(node.name)
      args = Array(node.arguments&.arguments)
      return false if args.any? { _1.is_a?(Prism::SplatNode) || _1.is_a?(Prism::ForwardingArgumentsNode) }
      kw = args.last
      return true unless kw.is_a?(Prism::KeywordHashNode)
      kw.elements.each do |el|
        return false unless el.is_a?(Prism::AssocNode) && el.key.is_a?(Prism::SymbolNode)
        next unless el.key.unescaped == "permitted_classes"
        return false unless el.value.is_a?(Prism::ArrayNode)
        return false unless el.value.elements.all? do |elem|
          (elem.is_a?(Prism::ConstantReadNode) || elem.is_a?(Prism::ConstantPathNode)) &&
            !targets_owner_or_ancestor?(elem)
        end
      end
      true
    end

    # @rbs visit: Source::Visit
    # @rbs node: Prism::CallNode
    # @rbs receiver: String
    def affects_owner_mixin?(visit, node, receiver) #: bool
      recv = node.receiver
      if recv.nil? || recv.is_a?(Prism::SelfNode)
        !visit.singleton && (visit.owner == @owner || ANCESTORS.include?(visit.owner))
      elsif recv.is_a?(Prism::ConstantReadNode) || recv.is_a?(Prism::ConstantPathNode)
        targets_owner_or_ancestor?(recv)
      else
        (!visit.singleton && (visit.owner == @owner || ANCESTORS.include?(visit.owner))) || receiver == @owner.split("::").last
      end
    end

    # @rbs node: Prism::ConstantReadNode | Prism::ConstantPathNode
    def targets_owner_or_ancestor?(node) #: bool
      slice = node.slice
      tail = slice.split("::").last.to_s
      return true if tail == @owner.split("::").last
      full = slice.start_with?("::") ? slice : "::#{slice}"
      ANCESTORS.include?(full) || %w[Object Kernel BasicObject].include?(tail)
    end

    # @rbs path: String
    # @rbs visit: Source::Visit
    # @rbs name: String
    # @rbs role: String
    def reference(path, visit, name, role) #: void
      return unless [@old, @new].include?(name)
      line = visit.node.location.start_line
      unless @typed.include?(path)
        return refuse(path, line, "#{name} occurs in an unchecked file", "include the file in the check and resolve typing errors")
      end
      if ANCESTORS.include?(visit.owner) && !visit.singleton && !visit.scopes.empty?
        return refuse(path, line, "#{visit.owner} may access #{name} on an instance of #{@owner}", "choose a variable independent of ancestor methods")
      end
      return unless visit.owner == @owner
      # The class body and its own singleton methods operate on the
      # class object. A block, however, may run with a different self.
      return if visit.singleton || visit.scopes.empty?
      unless visit.scopes.size == 1 && visit.scopes.first.is_a?(Prism::DefNode)
        return refuse(path, line, "a block may rebind self at #{name}", "move the access into a plain instance method")
      end
      return refuse(path, line, "#{@owner} already uses #{@new}", "choose an unused variable") if name == @new
      edit(path, visit.node.location.start_offset, role)
    end

    # @rbs path: String
    # @rbs at: Integer
    # @rbs role: String
    def edit(path, at, role) #: void
      edits << Rename::Edit.new(path: path, from: at, to: at + @old.bytesize, text: @new, why: role)
    end
  end
end
