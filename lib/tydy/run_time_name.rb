# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Whether a `send`, `public_send`, `__send__`, or `try` whose name is
  # made at run time can reach a method. It says no only from what the
  # project shows: the receiver's type in the calls JSON, a constant that
  # names a class the project never opens, or a name whose every value is
  # spelled in the source. Anything it cannot read keeps the answer yes, so
  # the rename keeps its assumption.
  class RunTimeName
    # @rbs @source: Source
    # @rbs @calls: Calls
    # @rbs @hierarchy: Hierarchy
    # @rbs @opened: Hash[String, bool]
    # @rbs @checked: Array[String]

    # Calls whose block takes each element of the receiver in turn.
    EACH = %i[each map flat_map filter_map each_with_index select reject any? all? find].freeze #: Array[Symbol]

    # @rbs source: Source
    # @rbs calls: Calls
    # @rbs hierarchy: Hierarchy
    def initialize(source, calls, hierarchy) #: void
      @source = source
      @calls = calls
      @hierarchy = hierarchy
      @opened = {}
      @checked = calls.ruby_paths - calls.untyped_paths
    end

    # @rbs path: String
    # @rbs visit: Source::Visit
    # @rbs call: Prism::CallNode
    # @rbs spellings: Array[String] -- the method's names before and after the rename
    # @rbs owners: Array[String]
    # @rbs kind: :instance | :singleton
    # @rbs forwarders: Array[String]
    def may_reach?(path, visit, call, spellings:, owners:, kind:, forwarders:) #: bool
      # A public send can report a private method instead of a missing one.
      return false if (patterns = values(path, visit, Array(call.arguments&.arguments).first)) && spellings.none? { |s| patterns.any? { _1.match?(s) } }
      return false if forwarders.empty? && foreign_constant?(call.receiver)
      found = receivers(path, visit, call) or return true
      return true if found.any? { |name, singleton| receiver_related?(name, singleton, owners, kind) }
      # An instance of a relation can forward to a class method. Check
      # the side of the forwarding declaration, not that of its source.
      forwarders.any? do |decl|
        host = Target.parse(decl)
        found.any? { |name, singleton| receiver_related?(name, singleton, [host.owner], host.kind) }
      end
    end

    # The types the calls JSON gives the receiver, as class names with
    # whether each is a singleton, or nil when one is anything else.
    # @rbs path: String
    # @rbs visit: Source::Visit
    # @rbs call: Prism::CallNode
    def receivers(path, visit, call) #: Array[[String, bool]]?
      return unless @checked.include?(path)
      # Chained sends can share a start. The checkers need not list
      # inner and outer calls in the same order.
      matches = @calls.named(call.name.to_s).select do |c|
        next false unless c.path == path && c.line == call.location.start_line && @source.offset(path, c.line, c.column) == call.location.start_offset
        finish = c.data["end"]
        return unless finish && finish["line"].is_a?(Integer) && finish["column"].is_a?(Integer)
        offset = @source.offset(path, finish["line"], finish["column"])
        next true if finish["line"] == call.location.end_line && offset == call.location.end_offset
        # Scarp ends a block call at the closing parenthesis. Require
        # that exact token on this call, never just a shared start.
        closing = call.closing_loc
        c.data["node"] == "block" && call.block.is_a?(Prism::BlockNode) &&
          closing && finish["line"] == closing.end_line && offset == closing.end_offset
      end
      return unless matches.one?
      found = matches.fetch(0)
      return unless found.kind == "typed" && !found.built?
      text = found.receiver_type.to_s
      return [[visit.owner, visit.singleton]] if text == "self"
      root = RBS::Parser.parse_type(text, require_eof: true) or return
      pending = [root] #: Array[RBS::Types::t]
      parsed = [] #: Array[[String, bool]]
      while (type = pending.pop)
        case type
        when RBS::Types::Union
          pending.concat(type.types.reverse)
        when RBS::Types::ClassInstance, RBS::Types::ClassSingleton
          name = type.name.to_s
          return unless name.start_with?("::") && @hierarchy.known?(name)
          parsed << [name, type.is_a?(RBS::Types::ClassSingleton)]
        else
          return nil
        end
      end
      parsed.empty? ? nil : parsed
    rescue RBS::ParsingError
      nil
    end

    # A module can meet an unrelated type in a subclass. Even when the
    # signatures do not list such a host, Ruby can include or extend it.
    # @rbs name: String
    # @rbs singleton: bool
    # @rbs owners: Array[String]
    # @rbs kind: :instance | :singleton
    def receiver_related?(name, singleton, owners, kind) #: bool
      return true if kind == :instance && !@hierarchy.classes?(owners)
      unless singleton
        return true unless @hierarchy.classes?([name])
        # A class object can be passed as Class, Module or Object.
        return true if kind == :singleton && @hierarchy.under?("::Class", name)
      end
      related?(name, singleton, owners, kind)
    end

    # An object of the receiver's type may be an object that answers the
    # method: the receiver is below an owner, or above one.
    # @rbs name: String
    # @rbs singleton: bool
    # @rbs owners: Array[String]
    # @rbs kind: :instance | :singleton
    def related?(name, singleton, owners, kind) #: bool
      side = singleton ? :singleton : :instance #: :instance | :singleton
      return true if owners.any? { @hierarchy.ancestors(name, side).include?(_1) }
      return false if singleton != (kind == :singleton)
      owners.any? { @hierarchy.ancestors(_1, side).include?(name) }
    end

    # The values a name argument can hold, each as a pattern, or nil when
    # one of them is not known.
    # @rbs path: String
    # @rbs visit: Source::Visit
    # @rbs node: Prism::Node?
    # @rbs exact: bool
    def values(path, visit, node, exact: false) #: Array[Regexp]?
      case node
      when Prism::SymbolNode, Prism::StringNode
        [/\A#{Regexp.escape(node.unescaped)}\z/]
      when Prism::InterpolatedSymbolNode, Prism::InterpolatedStringNode
        parts = node.parts.map do |part|
          case part
          when Prism::StringNode then Regexp.escape(part.unescaped)
          when Prism::EmbeddedStatementsNode
            inner = part.statements&.body
            known = inner&.one? ? local_values(path, visit, inner.first) : nil
            return nil if known.is_a?(Symbol)
            return nil if exact && !known
            known ? "(?:#{known.map { Regexp.escape(_1) }.join("|")})" : ".*"
          else
            return nil if exact
            ".*"
          end
        end
        [/\A#{parts.join}\z/m]
      when Prism::LocalVariableReadNode
        known = local_values(path, visit, node)
        return nil if known.is_a?(Symbol)
        known&.map { /\A#{Regexp.escape(_1)}\z/ }
      end
    end

    # A literal passed through a local can be mutated through an alias.
    # Do not trust its original contents even when the binding is stable.
    # @rbs path: String
    # @rbs visit: Source::Visit
    # @rbs node: Prism::Node
    def mutable_selector?(path, visit, node) #: bool
      !node.breadth_first_search do |read|
        next false unless read.is_a?(Prism::LocalVariableReadNode)
        local_values(path, visit, read) == :mutable ||
          @source.dispatch_values(path, read).any? { _1.is_a?(Prism::StringNode) && !_1.frozen? }
      end.nil?
    end

    private

    # A constant receiver that names no class or module the project opens,
    # extends, or evaluates in: none of the project's methods is on it.
    # @rbs receiver: Prism::Node?
    def foreign_constant?(receiver) #: bool
      return false unless receiver.is_a?(Prism::ConstantReadNode) || receiver.is_a?(Prism::ConstantPathNode)
      name = receiver.slice.delete_prefix("::")
      return false unless name.match?(/\A[A-Z]\w*(::[A-Z]\w*)*\z/)
      @opened[name] = opened?(name) unless @opened.key?(name)
      !@opened[name]
    end

    # @rbs name: String
    def opened?(name) #: bool
      last = name.split("::").last.to_s
      touch = /\b#{Regexp.escape(name)}\.(?:include|extend|prepend|class_eval|class_exec|module_eval|module_exec|instance_eval|instance_exec|define_singleton_method|singleton_class|send|public_send|__send__)\b|class\s*<<\s*#{Regexp.escape(name)}\b|def\s+#{Regexp.escape(name)}\./
      @source.opened.include?(last) || @source.ruby_paths.any? { @source.text(_1).match?(touch) }
    end

    # The literal values a local can hold at a read, or nil.
    # @rbs path: String
    # @rbs visit: Source::Visit
    # @rbs node: Prism::Node?
    def local_values(path, visit, node) #: (Array[String] | :mutable)?
      return unless node.is_a?(Prism::LocalVariableReadNode)
      scope = visit.scopes[-1 - node.depth] or return
      case scope
      when Prism::BlockNode then @source.stable_read?(path, node, scope) ? block_values(path, scope, node.name) : nil
      when Prism::DefNode
        statement_values(path, node) || (@source.stable_read?(path, node, scope) ? parameter_values(path, visit, scope, node.name) : nil)
      end
    end

    # A local assigned before the statement the read is in.
    # @rbs path: String
    # @rbs read: Prism::LocalVariableReadNode
    def statement_values(path, read) #: Array[String]?
      @source.visits_at(path, read.location.start_offset).each do |v|
        next unless v.node.equal?(read)
        statement = @source.visits_at(path, statement_start(v, read)).first or next
        return @source.local_method_names(path, statement, read)
      end
      nil
    end

    # The offset of the top-level statement of the def that holds a read.
    # @rbs visit: Source::Visit
    # @rbs read: Prism::Node
    def statement_start(visit, read) #: Integer
      scope = visit.scopes.last
      body = scope.is_a?(Prism::DefNode) ? scope.body : nil
      return -1 unless body.is_a?(Prism::StatementsNode)
      at = read.location.start_offset
      held = body.body.find { _1.location.start_offset <= at && at < _1.location.end_offset }
      held ? held.location.start_offset : -1
    end

    # A block parameter of a call that walks a literal array, or a literal
    # hash's keys or values.
    # @rbs path: String
    # @rbs block: Prism::BlockNode
    # @rbs name: Symbol
    def block_values(path, block, name) #: (Array[String] | :mutable)?
      params = block.parameters
      list = params.is_a?(Prism::BlockParametersNode) ? params.parameters : nil
      return unless list && list.optionals.empty? && list.rest.nil? && list.posts.empty? && list.keywords.empty?
      at = list.requireds.index { _1.is_a?(Prism::RequiredParameterNode) && _1.name == name } or return
      call = owning_call(path, block) or return
      return unless EACH.include?(call.name)
      receiver = call.receiver
      case receiver
      when Prism::ArrayNode
        return unless at.zero?
        literals(receiver.elements)
      when Prism::HashNode
        pairs = receiver.elements.grep(Prism::AssocNode) #: Array[Prism::AssocNode]
        return unless at <= 1 && list.requireds.size == 2 && pairs.size == receiver.elements.size
        literals(pairs.map { at.zero? ? _1.key : _1.value })
      end
    end

    # @rbs nodes: Array[Prism::Node]
    def literals(nodes) #: (Array[String] | :mutable)?
      return :mutable if nodes.any? { _1.is_a?(Prism::StringNode) && !_1.frozen? }
      values = nodes.map { _1.is_a?(Prism::SymbolNode) || _1.is_a?(Prism::StringNode) ? _1.unescaped : nil }
      values.all? ? values.compact : nil
    end

    # @rbs path: String
    # @rbs block: Prism::BlockNode
    def owning_call(path, block) #: Prism::CallNode?
      found = nil #: Prism::CallNode?
      @source.each_visit(path) do |v|
        node = v.node
        found = node if node.is_a?(Prism::CallNode) && node.block.equal?(block)
      end
      found
    end

    # A required parameter of a method every call in the project passes a
    # literal to. A method that a literal names may be called by name, by
    # the project or by a library, so it is not read.
    # @rbs path: String
    # @rbs visit: Source::Visit
    # @rbs scope: Prism::DefNode
    # @rbs name: Symbol
    def parameter_values(path, visit, scope, name) #: (Array[String] | :mutable)?
      list = scope.parameters or return
      at = list.requireds.index { _1.is_a?(Prism::RequiredParameterNode) && _1.name == name } or return
      return unless list.optionals.empty? && list.rest.nil? && list.posts.empty?
      method = scope.name.to_s
      decl = "#{visit.owner}#{scope.receiver || visit.singleton ? "." : "#"}#{method}"
      return if named_elsewhere?(method)
      values = [] #: Array[String]
      @calls.named(method).each do |c|
        return unless @checked.include?(c.path) && c.kind == "typed"
        next unless c.decls.include?(decl)
        return unless c.decls == [decl]
        finish = c.data["end"]
        return unless !c.built? && finish && finish["line"].is_a?(Integer) && finish["column"].is_a?(Integer)
        ending = @source.offset(c.path, finish["line"], finish["column"])
        candidates = @source.visits_at(c.path, @source.offset(c.path, c.line, c.column)).map(&:node).select do
          _1.is_a?(Prism::CallNode) && _1.name.to_s == method && _1.location.end_offset == ending
        end
        return unless candidates.one?
        caller = candidates.fetch(0)
        return unless caller.is_a?(Prism::CallNode)
        args = Array(caller.arguments&.arguments)
        return if args.any? { _1.is_a?(Prism::SplatNode) || _1.is_a?(Prism::BlockArgumentNode) }
        arg = args[at]
        return unless arg.is_a?(Prism::SymbolNode) || arg.is_a?(Prism::StringNode)
        return :mutable if arg.is_a?(Prism::StringNode) && !arg.frozen?
        values << arg.unescaped
      end
      # A method nothing in the project calls is called from elsewhere.
      values.empty? ? nil : values.uniq
    end

    # A literal, an unchecked file, or a template that spells the method.
    # @rbs method: String
    def named_elsewhere?(method) #: bool
      word = /(?<![A-Za-z0-9_])#{Regexp.escape(method)}(?![A-Za-z0-9_])/
      quoted = /[:"']#{Regexp.escape(method)}(?![A-Za-z0-9_])/
      @source.ruby_paths.any? { (@checked.include?(_1) ? quoted : word).match?(@source.text(_1)) } ||
        @source.template_paths.any? { word.match?(@source.text(_1)) }
    end
  end
end
