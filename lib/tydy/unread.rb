# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # What the syntax alone settles about a name in a file the type checker
  # did not read, such as a test or a script: a call on a constant that
  # names one class of the RBS, a call on self in a class that defines the
  # name itself, and a key of a hash. Every other spelling there is unknown,
  # and the rename refuses.
  class Unread
    # @rbs @source: Source
    # @rbs @hierarchy: Hierarchy
    # @rbs @constants: Hash[String, Array[[String, Source::Visit]]]?
    # @rbs @defs: Hash[String, Hash[String, Array[Source::Visit]]]
    # @rbs @keys: Hash[String, Set[Integer]]

    # Calls that read one entry of a hash.
    READERS = %i[fetch [] []= dig key? delete].freeze #: Array[Symbol]

    # Calls whose keywords become methods of a stand-in object.
    FAKES = (Source::STUB_DISPATCH + %i[double instance_double class_double object_double spy mock stub_everything]).freeze #: Array[Symbol]

    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    def initialize(source, hierarchy) #: void
      @source = source
      @hierarchy = hierarchy
      @defs = {}
      @keys = {}
    end

    # The class of the RBS that a constant names at a place, or nil. The
    # first name of a path is looked up in the bodies around the place, as
    # Ruby does, and `Uses = Shop::Uses` is followed. A constant that Ruby
    # finds in an ancestor comes before one at the top level, and the
    # source does not show every ancestor: so a name that the project gives
    # to two constants is not settled from inside a class.
    # @rbs v: Source::Visit
    # @rbs node: Prism::Node?
    # @rbs depth: Integer
    def constant(v, node, depth = 0) #: String?
      return if depth > 5
      return unless node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)
      name = node.full_name
      first, rest = name.delete_prefix("::").split("::", 2)
      rooted = name.start_with?("::")
      scope = rooted || v.owner == "::Object" ? "" : v.owner
      loop do
        found = settled("#{scope}::#{first}", depth)
        if found
          return if found.empty?
          return if scope.empty? && !rooted && v.owner != "::Object" && constants.keys.any? { _1.end_with?("::#{first}") && _1 != "::#{first}" }
          full = rest ? "#{found}::#{rest}" : found
          return known_class?(full) ? full : nil
        end
        return if scope.empty?
        scope = scope.rpartition("::").first
      end
    rescue Prism::ConstantPathNode::DynamicPartsInConstantPathError, Prism::ConstantPathNode::MissingNodesInConstantPathError
      nil
    end

    # Whether a call on self reaches a def that its own class has in the
    # same file: `:own` in a method, `:block` in a block, which may run on
    # another object, and nil otherwise.
    # @rbs path: String
    # @rbs v: Source::Visit
    # @rbs name: String
    def own(path, v, name) #: (:own | :block)?
      return if v.owner.include?("(object)")
      written = defs(path)[name].to_a.select { _1.owner == v.owner && _1.scopes.empty? }
      return if written.empty? || prepends?(v.owner)
      return :block if v.scopes.any? { !_1.is_a?(Prism::DefNode) }
      singleton = v.singleton || v.scopes.empty?
      :own if written.any? { singleton?(_1) == singleton }
    end

    # Whether the class of a def calls it on self in the same file, as a
    # test calls its helper. A stand-in for an object of the project, which
    # must keep the project's names, is called by others.
    # @rbs path: String
    # @rbs v: Source::Visit
    def helper?(path, v) #: bool
      definition = v.node
      return false unless definition.is_a?(Prism::DefNode)
      last = v.owner.split("::").last
      @source.marks(path).any? do |c|
        call = c.node
        next false unless call.is_a?(Prism::CallNode) && call.name == definition.name
        receiver = call.receiver
        next true if receiver.nil? && c.owner == v.owner
        receiver.is_a?(Prism::SelfNode) && c.owner == v.owner ||
          singleton?(v) && (receiver.is_a?(Prism::ConstantReadNode) || receiver.is_a?(Prism::ConstantPathNode)) && receiver.slice.split("::").last == last
      end
    end

    # Whether a literal is a key of a hash, written in one or read from one.
    # @rbs path: String
    # @rbs literal: Prism::Node
    def key?(path, literal) #: bool
      keys = @keys[path] ||= begin
        found = Set[] #: Set[Integer]
        faked = Set[] #: Set[Integer]
        @source.each_visit(path) do |v|
          case (n = v.node)
          when Prism::AssocNode then found << n.key.location.start_offset
          when Prism::CallNode
            args = Array(n.arguments&.arguments)
            args.each { found << _1.location.start_offset } if READERS.include?(n.name) && n.receiver
            next unless FAKES.include?(n.name) || (n.name == :new && n.receiver&.slice.to_s.end_with?("Struct"))
            args.each do |a|
              next unless a.is_a?(Prism::KeywordHashNode) || a.is_a?(Prism::HashNode)
              a.elements.each { |e| faked << e.key.location.start_offset if e.is_a?(Prism::AssocNode) }
            end
          end
        end
        found - faked
      end
      keys.include?(literal.location.start_offset)
    end

    private

    # What a full name holds: a class of the RBS, what a constant the
    # project writes once stands for, "" where that is not known, or nil
    # where nothing has the name.
    # @rbs full: String
    # @rbs depth: Integer
    def settled(full, depth) #: String?
      written = constants[full]
      if written&.any? { |_, w| w.node.is_a?(Prism::ConstantWriteNode) }
        return "" unless written.one?
        site = written.fetch(0).last
        value = site.node
        return value.is_a?(Prism::ConstantWriteNode) && constant(site, value.value, depth + 1) || ""
      end
      return full if known_class?(full)
      written ? "" : nil
    end

    # @rbs full: String
    def known_class?(full) #: bool
      @hierarchy.env.class_decls.key?(RBS::TypeName.parse(full))
    end

    # Each constant, class, and module that the project's Ruby writes.
    def constants #: Hash[String, Array[[String, Source::Visit]]]
      @constants ||= begin
        found = {} #: Hash[String, Array[[String, Source::Visit]]]
        @source.ruby_paths.each do |path|
          @source.marks(path).each do |v|
            name =
              case (n = v.node)
              when Prism::ClassNode, Prism::ModuleNode then n.constant_path.slice
              when Prism::ConstantWriteNode then n.name.to_s
              else next
              end
            full = name.start_with?("::") || v.owner == "::Object" ? "::#{name.delete_prefix("::")}" : "#{v.owner}::#{name}"
            (found[full] ||= []) << [path, v]
          end
        end
        found
      end
    end

    # @rbs path: String
    def defs(path) #: Hash[String, Array[Source::Visit]]
      @defs[path] ||= @source.marks(path).select { _1.node.is_a?(Prism::DefNode) }.group_by do |v|
        node = v.node
        node.is_a?(Prism::DefNode) ? node.name.to_s : ""
      end
    end

    # @rbs v: Source::Visit
    def singleton?(v) #: bool
      node = v.node
      v.singleton || (node.is_a?(Prism::DefNode) && node.receiver.is_a?(Prism::SelfNode))
    end

    # A prepended module answers before the class's own def.
    # @rbs owner: String
    def prepends?(owner) #: bool
      last = owner.split("::").last.to_s
      @source.ruby_paths.any? do |path|
        next false unless @source.text(path).match?(/\bprepend\b/)
        @source.marks(path).any? do |v|
          n = v.node
          n.is_a?(Prism::CallNode) && n.name == :prepend && (v.owner == owner || n.receiver&.slice.to_s.split("::").last == last)
        end
      end
    end
  end
end
