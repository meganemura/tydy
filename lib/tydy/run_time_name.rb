# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Whether a `send`, `public_send`, `__send__`, or `try` whose name is
  # made at run time can reach a method. It says no only from what the
  # project shows: the receiver's type in the calls JSON or a name whose
  # every value is spelled in the source. Anything it cannot read keeps
  # the assumption in place.
  class RunTimeName
    # @rbs @source: Source
    # @rbs @calls: Calls
    # @rbs @hierarchy: Hierarchy
    # @rbs @indirect_sources: Array[String?]?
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
      found = receivers(path, visit, call) or return true
      return true if found.any? { |name, singleton| receiver_related?(name, singleton, owners, kind) }
      # An instance of a relation can forward to a class method. Check
      # the side of the forwarding declaration, not that of its source.
      forwarders.any? do |decl|
        host = Target.parse(decl)
        found.any? { |name, singleton| receiver_related?(name, singleton, [host.owner], host.kind) }
      end
    end

    # @rbs path: String
    # @rbs call: Prism::CallNode
    def typed_call(path, call) #: Calls::Call?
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
      found
    end

    # The types the calls JSON gives the receiver, as class names with
    # whether each is a singleton, or nil when one is anything else.
    # @rbs path: String
    # @rbs visit: Source::Visit
    # @rbs call: Prism::CallNode
    def receivers(path, visit, call) #: Array[[String, bool]]?
      found = typed_call(path, call) or return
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
            known = inner&.one? ? local_values(path, visit, inner.first, exact: exact) : nil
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
        known = local_values(path, visit, node, exact: exact)
        return nil if known.is_a?(Symbol)
        known&.map { /\A#{Regexp.escape(_1)}\z/ }
      end
    end

    # A caller can change a string through another reference or pass a
    # different selector through a second name for the same method.
    # @rbs path: String
    # @rbs visit: Source::Visit
    # @rbs node: Prism::Node
    def indirect_selector?(path, visit, node) #: bool
      !node.breadth_first_search do |read|
        next false unless read.is_a?(Prism::LocalVariableReadNode)
        local_values(path, visit, read).is_a?(Symbol) ||
          @source.dispatch_values(path, read).any? { _1.is_a?(Prism::StringNode) && !_1.frozen? }
      end.nil?
    end

    private

    # The literal values a local can hold at a read, or nil.
    # @rbs path: String
    # @rbs visit: Source::Visit
    # @rbs node: Prism::Node?
    # @rbs exact: bool
    def local_values(path, visit, node, exact: false) #: (Array[String] | :mutable | :aliased)?
      return unless node.is_a?(Prism::LocalVariableReadNode)
      scope = visit.scopes[-1 - node.depth] or return
      case scope
      when Prism::BlockNode then @source.stable_read?(path, node, scope) ? block_values(path, scope, node.name) : nil
      when Prism::DefNode
        statement_values(path, node) || (@source.stable_read?(path, node, scope) ? parameter_values(path, visit, scope, node.name, exact: exact) : nil)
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
    # @rbs exact: bool
    def parameter_values(path, visit, scope, name, exact:) #: (Array[String] | :mutable | :aliased)?
      list = scope.parameters or return
      values = direct_values(visit, scope, name)
      return values if values.is_a?(Symbol)
      spelled = named_elsewhere?(scope.name.to_s)
      return values unless values.is_a?(Array) || spelled
      # A required keyword consumes at least one additional argument
      # (the keyword hash), even for a single positional parameter.
      keywords = list.keywords.any? { _1.is_a?(Prism::RequiredKeywordParameterNode) }
      case indirect_caller(scope.name.to_s, list.requireds.size + (keywords ? 1 : 0))
      when :linked then return :aliased
      when :unknown
        # Direct literals still prove hits but cannot exclude other names.
        return unless exact
      end
      # A separate spelling prevents a proof of completeness, but
      # cannot erase evidence of a caller that was actually seen.
      return if spelled && !exact && values.is_a?(Array)
      values
    end

    # @rbs visit: Source::Visit
    # @rbs scope: Prism::DefNode
    # @rbs name: Symbol
    def direct_values(visit, scope, name) #: (Array[String] | :mutable | :aliased)?
      list = scope.parameters or return
      at = list.requireds.index { _1.is_a?(Prism::RequiredParameterNode) && _1.name == name } or return
      return unless list.optionals.empty? && list.rest.nil? && list.posts.empty?
      method = scope.name.to_s
      decl = "#{visit.owner}#{scope.receiver || visit.singleton ? "." : "#"}#{method}"
      return :aliased if indirect_sources.include?(method) || indirect_sources.include?(nil)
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
      return if values.empty?
      values.uniq
    end

    # Check a method template for the names supplied by direct callers.
    # Even a clean expansion cannot rule out other callers, so this can
    # only leave an assumption, never prove the selector set complete.
    # @rbs file: String
    # @rbs visit: Source::Visit
    # @rbs code: Prism::Node?
    # @rbs method: String
    def unrelated_definitions?(file, visit, code, method) #: bool
      return false unless code.is_a?(Prism::InterpolatedStringNode)
      scope = visit.scopes.last
      return false unless scope.is_a?(Prism::DefNode)
      return false if named_elsewhere?(scope.name.to_s)
      expanded = +""
      code.parts.each do |part|
        if part.is_a?(Prism::StringNode)
          expanded << part.unescaped
          next
        end
        return false unless part.is_a?(Prism::EmbeddedStatementsNode)
        body = part.statements&.body
        return false unless body && body.one?
        read = body.first
        return false unless read.is_a?(Prism::LocalVariableReadNode) && read.depth.zero? &&
          @source.stable_read?(file, read, scope)
        values = direct_values(visit, scope, read.name)
        return false unless values.is_a?(Array) && values.one?
        identifier = values.fetch(0)
        return false unless /\A[a-z_][a-zA-Z_0-9]*\z/.match?(identifier)
        expanded << identifier
      end
      tree = Prism.parse(expanded)
      return false unless tree.success? && tree.value.statements.body.all? { _1.is_a?(Prism::DefNode) }
      tree.value.breadth_first_search do |node|
        case node
        when Prism::DefNode then node.name.to_s == method
        when Prism::CallNode
          name = node.name.to_s
          name == method || INDIRECT_CALLS.include?(name) || EVALUATORS.include?(name) ||
            %w[alias_method define_method define_singleton_method to_proc].include?(name)
        when Prism::ProgramNode, Prism::StatementsNode, Prism::ParametersNode, Prism::OrNode,
             Prism::RequiredParameterNode, Prism::ArgumentsNode, Prism::SelfNode,
             Prism::LocalVariableReadNode, Prism::IntegerNode then false
        else true
        end
      end.nil?
    end

    CAPTURES = %w[method public_method instance_method public_instance_method].freeze #: Array[String]
    EVALUATORS = %w[eval instance_eval class_eval module_eval].freeze #: Array[String]
    INDIRECT_CALLS = (%w[send public_send __send__ try try!] + CAPTURES).freeze #: Array[String]

    # A reflective caller may hide the selector with escapes, adjacent
    # strings or a variable. The checker records the dispatcher alone.
    # @rbs method: String
    # @rbs required: Integer
    def indirect_caller(method, required) #: (:linked | :unknown)?
      unknown = false
      linked = @source.ruby_paths.any? do |file|
        @source.marks(file).any? do |visit|
          node = visit.node
          next false unless node.is_a?(Prism::CallNode)
          op = node.name.to_s
          # A symbol converted to a proc sends its name to the first
          # argument, forwarding the rest. The proc may escape this call.
          block = node.block
          if block.is_a?(Prism::BlockArgumentNode)
            value = block.expression
            # Anonymous forwarding passes an existing block. A named
            # block parameter does too unless it was reassigned.
            if value.is_a?(Prism::LocalVariableReadNode)
              scope = visit.scopes[-1 - value.depth]
              if scope.is_a?(Prism::DefNode) && scope.parameters&.block&.name == value.name &&
                 @source.stable_read?(file, value, scope)
                value = nil
              end
            end
            next true if value && !value.is_a?(Prism::SymbolNode)
            next true if value.is_a?(Prism::SymbolNode) && (value.unescaped == method || INDIRECT_CALLS.include?(value.unescaped) ||
                         %w[alias_method to_proc].include?(value.unescaped) || EVALUATORS.include?(value.unescaped))
          end
          next true if op == "to_proc"
          if EVALUATORS.include?(op) && node.arguments
            next true unless unrelated_definitions?(file, visit, node.arguments&.arguments&.first, method)
            unknown = true
            next false
          end
          next false unless INDIRECT_CALLS.include?(op)
          args = Array(node.arguments&.arguments)
          at = 0
          loop do
            key = args[at]
            break false unless key
            capture = CAPTURES.include?(op)
            break true if key.is_a?(Prism::SplatNode) || key.is_a?(Prism::ForwardingArgumentsNode)
            unless key.is_a?(Prism::SymbolNode) || key.is_a?(Prism::StringNode)
              # Two arguments suffice to install an alias. A single
              # name can also capture a method for a later call.
              remaining = args.size - at - 1
              break true if capture || remaining >= [required, 2].min || args.any? { _1.is_a?(Prism::SplatNode) }
              arg = args[at + 1]
              break false unless arg
              break false if arg.is_a?(Prism::FloatNode) || arg.is_a?(Prism::IntegerNode)
              unless arg.is_a?(Prism::SymbolNode) || arg.is_a?(Prism::StringNode)
                # Too few arguments for a direct call, but an unknown
                # dispatcher could still capture an unknown method.
                break true unless key.is_a?(Prism::LocalVariableReadNode)
                scope = visit.scopes[-1 - key.depth]
                break true unless scope.is_a?(Prism::DefNode) && @source.stable_read?(file, key, scope)
                # Even when a dispatcher has other possible callers, a
                # directly observed request for a handle is a blocker.
                operations = direct_values(visit, scope, key.name)
                break true unless operations.is_a?(Array)
                break true if operations.any? { |op_name| INDIRECT_CALLS.include?(op_name) ||
                  EVALUATORS.include?(op_name) || %w[alias_method to_proc].include?(op_name) }
                unknown = true
                break false
              end
              break arg.unescaped == method
            end
            op = key.unescaped
            break true if op == method || op == "to_proc" || EVALUATORS.include?(op)
            # A reflective alias can supply new arguments later. A captured
            # alias_method can be called with any original name.
            if op == "alias_method"
              old = args[at + 2]
              break true if capture || args.drop(at + 1).any? { _1.is_a?(Prism::SplatNode) }
              break true unless old.is_a?(Prism::SymbolNode) || old.is_a?(Prism::StringNode)
              break old.unescaped == method
            end
            break false if capture || !INDIRECT_CALLS.include?(op)
            at += 1
          end
        end
      end
      return :linked if linked
      unknown ? :unknown : nil
    end

    # A call to a subclass or alias can pass arguments to the original
    # without appearing among its direct calls. In a method definition
    # block, super uses the installed name instead of the enclosing def.
    def indirect_sources #: Array[String?]
      @indirect_sources ||= begin
        names = [] #: Array[String?]
        @source.ruby_paths.each do |path|
          if @source.text(path).include?("super")
            @source.each_visit(path) do |visit|
              next unless visit.node.is_a?(Prism::SuperNode) || visit.node.is_a?(Prism::ForwardingSuperNode)
              enclosing = visit.scopes.first
              names << enclosing.name.to_s if enclosing.is_a?(Prism::DefNode)
              installed = false
              visit.scopes.each do |scope|
                next unless scope.is_a?(Prism::BlockNode)
                maker = owning_call(path, scope)
                next unless maker && %i[define_method define_singleton_method].include?(maker.name)
                installed = true
                key = maker.arguments&.arguments&.first
                names << (key.is_a?(Prism::SymbolNode) || key.is_a?(Prism::StringNode) ? key.unescaped : nil)
              end
              names << nil unless installed || enclosing.is_a?(Prism::DefNode)
            end
          end
          @source.marks(path).each do |visit|
            node = visit.node
            case node
            when Prism::AliasMethodNode
              old = node.old_name
            when Prism::CallNode
              next unless node.name == :alias_method
              old = node.arguments&.arguments&.[](1)
            else
              next
            end
            names << (old.is_a?(Prism::SymbolNode) || old.is_a?(Prism::StringNode) ? old.unescaped : nil)
          end
        end
        names.uniq
      end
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
