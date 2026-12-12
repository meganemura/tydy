# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # A new public method changes respond_to? even when its body makes
  # exactly the old calls. Offer the body and matching sites for review.
  class Delegate
    # @rbs @target: Target
    # @rbs @second: String
    # @rbs @name: String
    # @rbs @steep: SteepCalls
    # @rbs @calls: Calls
    # @rbs @hierarchy: Hierarchy
    # @rbs @source: Source

    attr_reader :result #: Hash[Symbol, untyped]
    attr_reader :records #: Array[Hash[Symbol, untyped]]

    # @rbs root: String
    # @rbs target: Target
    # @rbs second: String
    # @rbs name: String
    def initialize(root, target, second, name) #: void
      unless target.kind == :instance && target.owner.match?(/\A(?:::[A-Z]\w*)+\z/) &&
          [target.name, second, name].all? { _1.match?(/\A[a-z_]\w*[!?]?\z/) }
        raise ArgumentError, "use an instance method and plain method names"
      end
      @target = target
      @second = second
      @name = name
      @records = []
      @result = { method: target.to_s, second: second, as: name }
      @steep = SteepCalls.new(root)
      @calls = @steep.calls
      @hierarchy = Hierarchy.load(@calls, root)
      @source = Source.new(root, @calls.ruby_paths)
      plan
    end

    private

    # @rbs reason: String
    # @rbs fix: String
    def refuse(reason, fix) #: void
      @records << { blocker: { reason: reason, fix: fix } }
      @result[:verdict] = "refused"
    end

    def plan #: void
      owner = @target.owner
      decl = @hierarchy.env.class_decls[RBS::TypeName.parse(owner)]&.primary_decl
      unless decl.is_a?(RBS::AST::Declarations::Class) && decl.type_params.empty? && !@hierarchy.own_files_of(owner).empty?
        return refuse("#{owner} is not a concrete project class", "choose a non-generic class declared in the project")
      end
      if @hierarchy.answers?(owner, :instance, @name)
        return refuse("#{owner} already answers #{@name}", "choose an unused name with --as")
      end
      unless @hierarchy.below(owner).empty?
        return refuse("#{owner} has subclasses that would inherit #{@name}", "choose a class without subclasses")
      end
      if owner.end_with?("Controller") || %w[::ApplicationController ::ActionController::Base ::ActionController::API ::ApplicationRecord ::ActiveRecord::Base].any? { owner == _1 || @hierarchy.under?(owner, _1) }
        return refuse("#{owner} may expose a Rails action or attribute", "keep the chain outside the controller or model")
      end

      body = "def #{@name} = self.#{@target.name}.#{@second}"
      path = definition_path
      return refuse("no typed Ruby body for #{owner}", "choose a class defined in a file checked by Steep") unless path
      trial = @steep.delegate_body(path, "class #{owner}\n  #{body}\nend\n")
      first, last = trial if trial
      unless first && last && first.decls == [@target.to_s] && last.decls.one? &&
          first.name == @target.name && last.name == @second && first.receiver_type == "self" &&
          first.data["return_type"] == last.receiver_type && last.decls.first.to_s.include?("#") &&
          [last.receiver_type, last.data["return_type"]].all? { concrete?(_1.to_s) }
        return refuse("the delegate body has no unique typed chain", "check both signatures and use non-null, concrete types and argument-free calls")
      end
      other = Target.parse(last.decls.fetch(0))
      unless [@target, other].all? { public_method?(_1) }
        return refuse("the chain includes a non-public method or an override", "choose two public methods without overrides")
      end
      return unless available?(other)

      sites(first, last)
      count = records.count { _1.key?(:candidate) }
      return refuse("no matching typed chain", "select an explicit receiver and two ordinary calls without arguments or blocks") if count.zero?
      @result.merge!(candidates: count, declarations: [@target.to_s, other.to_s], ruby: body,
                     rbs: "def #{@name}: () -> #{last.data['return_type']}",
                     impact: "Every #{owner} instance would answer #{@name}. Check respond_to?, framework dispatch and external callers.")
    rescue RBS::BaseError
      refuse("cannot resolve the method signatures", "check the project RBS with Steep")
    end

    # @rbs type: String
    def concrete?(type) #: bool
      return true if type == "bool"
      !type.empty? && !type.match?(/\b(nil|untyped|bot|void|top|self|instance)\b|[?&|]/) &&
        RBS::Parser.parse_type(type).is_a?(RBS::Types::ClassInstance)
    end

    # @rbs target: Target
    def public_method?(target) #: bool
      builder = RBS::DefinitionBuilder.new(env: @hierarchy.env)
      method = builder.build_instance(RBS::TypeName.parse(target.owner)).methods[target.name.to_sym]
      method&.accessibility == :public && @hierarchy.family(target).one?
    end

    # Use the target of the proposed owner, even if a caller is checked
    # against a different set of signatures.
    def definition_path #: String?
      (@calls.ruby_paths - @calls.untyped_paths).each do |path|
        next unless @source.tree(path).success?
        @source.each_visit(path) do |visit|
          node = visit.node
          prefix = visit.owner == "::Object" ? "::" : "#{visit.owner}::"
          case node
          when Prism::ClassNode
            name = node.constant_path.slice
            return path if (name.start_with?("::") ? name : prefix + name) == @target.owner
          when Prism::ConstantWriteNode
            value = node.value
            next unless prefix + node.name.to_s == @target.owner && value.is_a?(Prism::CallNode)
            return path if value.name == :define && !value.block && %w[Data ::Data].include?(value.receiver&.slice)
          end
        end
      end
      nil
    end

    # Ruby visibility and methods created dynamically may not appear in RBS.
    # @rbs other: Target
    def available?(other) #: bool
      @source.ruby_paths.each do |path|
        @source.each_visit(path) do |visit|
          node = visit.node
          if node.is_a?(Prism::CallNode) && %i[using refine].include?(node.name)
            refuse("#{path} uses refinements", "review the chain in its original lexical scope")
            return false
          end
          if node.is_a?(Prism::ClassNode) && node.superclass&.slice&.split("::")&.last == @target.owner.split("::").last
            refuse("#{path} declares a possible subclass", "choose a class without subclasses")
            return false
          end
          next unless [@target.owner, other.owner].include?(visit.owner) && !visit.singleton
          if node.is_a?(Prism::AliasMethodNode) && visit.owner == @target.owner &&
              node.new_name.is_a?(Prism::SymbolNode) && node.new_name.unescaped == @name
            refuse("#{visit.owner} aliases #{@name} in #{path}", "choose an unused name with --as")
            return false
          end
          if node.is_a?(Prism::DefNode) && !node.receiver && visit.owner == @target.owner &&
              [@name, "method_missing", "respond_to_missing?"].include?(node.name.to_s)
            refuse("#{visit.owner} defines #{node.name} in #{path}", "choose an unused name on a class with explicit methods")
            return false
          end
          next unless visit.scopes.empty?
          method = visit.owner == @target.owner ? @target.name : other.name
          if node.is_a?(Prism::StatementsNode) && hidden?(node, method)
            refuse("#{visit.owner}##{method} is not public in #{path}", "choose a public method")
            return false
          end
          if node.is_a?(Prism::CallNode) && dynamic_or_hidden?(node, method)
            refuse("#{visit.owner} uses #{node.name} in #{path}", "verify visibility and dynamic names before adding an API by hand")
            return false
          end
        end
      end
      true
    end

    # Bare visibility directives affect subsequent definitions, not
    # public readers earlier in the same class.
    # @rbs body: Prism::StatementsNode
    # @rbs method: String
    def hidden?(body, method) #: bool
      hidden = false
      body.body.each do |node|
        if node.is_a?(Prism::CallNode) && node.receiver.nil? && !node.arguments && %i[public private protected].include?(node.name)
          hidden = node.name != :public
        elsif hidden && node.is_a?(Prism::DefNode) && !node.receiver && node.name.to_s == method
          return true
        elsif hidden && node.is_a?(Prism::CallNode) && %i[attr attr_reader attr_accessor].include?(node.name)
          return true if Array(node.arguments&.arguments).any? { |arg| arg.slice.delete_prefix(":") == method }
        end
      end
      false
    end

    # @rbs node: Prism::CallNode
    # @rbs method: String
    def dynamic_or_hidden?(node, method) #: bool
      return true if %i[define_method alias_method attribute store_accessor].include?(node.name)
      return false unless %i[private protected attr attr_reader attr_accessor].include?(node.name)
      visibility = %i[private protected].include?(node.name)
      args = node.arguments&.arguments
      return false unless args
      args.any? do |arg|
        key = case arg
              when Prism::DefNode then arg.name.to_s
              when Prism::StringNode, Prism::SymbolNode then arg.unescaped
              end
        !key || key == @name || (visibility && key == method)
      end
    end

    # Match both ends of each range. The two sends start in the same
    # column, and may even have the same name.
    # @rbs path: String
    # @rbs node: Prism::CallNode
    def call_at(path, node) #: Calls::Call?
      loc = node.location
      hits = @calls.named(node.name.to_s).select do |call|
        call.path == path && call.line == loc.start_line && call.column == loc.start_character_column &&
          call.data.dig("end", "line") == loc.end_line && call.data.dig("end", "column") == loc.end_character_column
      end
      hits.first if hits.one?
    end

    # @rbs first: Calls::Call
    # @rbs last: Calls::Call
    def sites(first, last) #: void
      @calls.ruby_paths.each do |path|
        next unless @source.tree(path).success?
        @source.each_visit(path) do |visit|
          outer = visit.node
          next unless outer.is_a?(Prism::CallNode) && outer.name.to_s == @second
          inner = outer.receiver
          next unless inner.is_a?(Prism::CallNode) && inner.name.to_s == @target.name && inner.receiver
          before = call_at(path, inner)
          next if before && before.decls.any? && !before.decls.include?(@target.to_s)
          after = call_at(path, outer)
          loc = outer.location
          place = { path: path, line: loc.start_line, column: loc.start_character_column + 1 } #: Hash[Symbol, untyped]
          if [outer, inner].all? { _1.call_operator == "." && !_1.block && !_1.arguments } &&
              before && after && before.receiver_type == @target.owner && before.decls == first.decls &&
              before.data["return_type"] == first.data["return_type"] && after.decls == last.decls &&
              after.receiver_type == last.receiver_type && after.data["return_type"] == last.data["return_type"]
            @records << { candidate: place.merge(from: outer.slice, to: "#{inner.receiver.slice}.#{@name}") }
          else
            @records << { excluded: place.merge(reason: "not two ordinary argument-free calls with the same declarations and types") }
          end
        end
      end
    end
  end
end
