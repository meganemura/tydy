# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Data accepts the same members by position or name. The two signatures
  # alone do not prove that a custom constructor treats them alike, so also
  # require a plain Data.define and compare the order in all three places.
  class DataKeywords
    # @rbs @source: Source
    # @rbs @calls: Calls
    # @rbs @path: String
    # @rbs @line: Integer

    attr_reader :edits #: Array[Rename::Edit]
    attr_reader :blockers #: Array[Rename::Blocker]

    # @rbs calls: Calls
    # @rbs source: Source
    # @rbs at: String
    def initialize(calls, source, at:) #: void
      match = at.match(/\A(.+):(\d+)\z/) or raise ArgumentError, "the place is FILE:LINE"
      @path = match[1].to_s
      @line = match[2].to_i
      @source = source
      @calls = calls
      @edits = []
      @blockers = []
      plan
    end

    def ok? #: bool
      blockers.empty?
    end

    def write #: Hash[String, String]
      text = @source.text(@path)
      out = text.dup
      edits.reverse_each { |e| out.insert(e.from, e.text) }
      File.binwrite(File.join(@source.root, @path), out)
      { @path => text }
    end

    # Only columns move. Even calls inside the arguments must retain
    # their targets, multiplicities and types.
    # @rbs after: Calls
    def differences(after) #: Array[[String, Integer, Integer]]
      a = keys(@calls)
      b = keys(after)
      (a.keys | b.keys).filter_map { |k| [k, a[k].to_i, b[k].to_i] unless a[k] == b[k] }
    end

    private

    # @rbs checked: Calls
    def keys(checked) #: Hash[String, Integer]
      list = checked.each_call.map { |c| [c.path, c.line, c.kind, c.name, c.receiver_type, c.data["return_type"], c.decls.sort].to_s }
      list += checked.diagnostics.map { |path, d| [path, d.dig("start", "line"), d["code"], d["message"]].to_s }
      list += checked.untyped_paths
      list.map { _1.gsub(/\b([A-Z][A-Za-z_]*)\(\d+\)/, '\1(_)') }.tally
    end

    # @rbs reason: String
    # @rbs fix: String
    def refuse(reason, fix) #: nil
      @blockers << Rename::Blocker.new(path: @path, line: @line, reason: reason, fix: fix)
      nil
    end

    def plan #: void
      hits = [] #: Array[Prism::CallNode]
      if @calls.ruby_paths.include?(@path) && @source.ruby_paths.include?(@path)
        @source.each_visit(@path) do |visit|
          node = visit.node
          next unless node.is_a?(Prism::CallNode) && node.name == :new && node.location.start_line == @line
          hits << node if node.receiver.is_a?(Prism::ConstantReadNode) || node.receiver.is_a?(Prism::ConstantPathNode)
        end
      end
      node = hits.first
      unless hits.size == 1 && node && node.opening_loc && node.closing_loc && !node.block && !node.safe_navigation?
        return refuse("expected one constructor on a constant", "put a single Size.new(w, h) on this line without a block")
      end
      args = Array(node.arguments&.arguments)
      if args.empty? || args.any? { _1.is_a?(Prism::SplatNode) || _1.is_a?(Prism::KeywordHashNode) || _1.is_a?(Prism::ForwardingArgumentsNode) }
        return refuse("the arguments are not all positional", "pass the values explicitly and put braces around a positional hash")
      end
      call = @calls.named("new").find { _1.path == @path && _1.line == @line && @source.offset(@path, @line, _1.column) == node.location.start_offset }
      owner = call&.data&.fetch("return_type", nil).to_s
      unless call && call.kind == "typed" && call.decls == ["#{owner}.new"] && call.receiver_type == "singleton(#{owner})" && owner.match?(/\A(?:::[A-Z]\w*)+\z/)
        return refuse("the checker did not resolve one constructor", "declare both forms of .new on the Data class")
      end
      names = members(owner)
      unless names && names.size == args.size && names.uniq == names && names.all? { _1.match?(/\A[a-z_]\w*\z/) }
        return refuse("#{owner} has no unique plain Data.define matching this call", "choose a Data class without a block, custom constructors or reopenings")
      end
      unless signatures?(owner, names)
        return refuse("the RBS of #{owner} does not match its members", "declare self.members and self.new as (T name, ...) -> instance and (name: T, ...) -> instance in member order")
      end
      args.each_with_index do |arg, i|
        at = arg.location.start_offset
        edits << Rename::Edit.new(path: @path, from: at, to: at, text: "#{names.fetch(i)}: ", why: "keyword")
      end
    end

    # @rbs owner: String
    def members(owner) #: Array[String]?
      name = owner.split("::").last.to_s
      found = nil #: Array[String]?
      @source.ruby_paths.each do |path|
        @source.each_visit(path) do |visit|
          node = visit.node
          case node
          when Prism::ConstantWriteNode
            next unless node.name.to_s == name
            full = visit.owner == "::Object" ? "::#{name}" : "#{visit.owner}::#{name}"
            next unless full == owner
            value = node.value
            return if found || !value.is_a?(Prism::CallNode) || value.name != :define || value.block
            return unless %w[Data ::Data].include?(value.receiver&.slice.to_s)
            return unless @calls.named("define").any? { _1.path == path && _1.line == value.location.start_line && _1.decls == ["::Data.define"] && @source.offset(path, _1.line, _1.column) == value.location.start_offset }
            found = Array(value.arguments&.arguments).map { |arg| arg.is_a?(Prism::SymbolNode) ? arg.unescaped : "" }
          when Prism::ClassNode, Prism::ModuleNode
            return if node.constant_path.slice.split("::").last == name
          when Prism::SingletonClassNode
            return if node.expression.slice.split("::").last == name
          when Prism::DefNode
            return if node.receiver&.slice.to_s.split("::").last == name
          when Prism::ConstantPathWriteNode
            return if node.target.slice.split("::").last == name
          when Prism::CallNode
            return if node.name == :using && path == @path
            return if %i[prepend include extend class_eval module_eval instance_eval class_exec module_exec define_singleton_method define_method].include?(node.name) && node.receiver&.slice.to_s.split("::").last == name
          end
        end
      end
      found
    end

    # @rbs owner: String
    # @rbs names: Array[String]
    def signatures?(owner, names) #: bool
      env = Hierarchy.load(@calls, @source.root).env
      decls = env.class_decls[RBS::TypeName.parse(owner)]&.each_decl&.to_a
      return false unless decls && decls.size == 1
      decl = decls.first
      return false unless decl.is_a?(RBS::AST::Declarations::Class)
      methods = decl.members.select { _1.is_a?(RBS::AST::Members::MethodDefinition) } #: Array[untyped]
      return false if methods.any? { _1.name == :initialize }
      members = methods.find { _1.kind == :singleton && _1.name == :members }
      return false unless members && members.overloads.size == 1
      tuple = members&.overloads&.first&.method_type&.type&.return_type
      return false unless tuple.is_a?(RBS::Types::Tuple) && tuple.types.map(&:to_s) == names.map { ":#{_1}" }
      constructor = methods.find { _1.kind == :singleton && _1.name == :new }
      return false unless constructor && constructor.overloads.size == 2
      return false if constructor.overloads.any? { _1.method_type.block || !_1.method_type.type_params.empty? }
      forms = constructor.overloads.map { _1.method_type.type } #: Array[untyped]
      return false unless forms.all? { _1.is_a?(RBS::Types::Function) && _1.return_type.is_a?(RBS::Types::Bases::Instance) }
      return false if forms.any? do |f|
        f.rest_positionals || f.rest_keywords || !f.optional_positionals.empty? ||
          !f.optional_keywords.empty? || !f.trailing_positionals.empty?
      end
      pos = forms.find { _1.required_positionals.size == names.size }
      kw = forms.find { _1.required_keywords.keys.map(&:to_s) == names }
      return false unless pos && kw && pos.required_keywords.empty? && kw.required_positionals.empty?
      names.each_with_index.all? do |name, i|
        arg = pos.required_positionals.fetch(i)
        arg.name.to_s == name && arg.type == kw.required_keywords.fetch(name.to_sym).type
      end
    end
  end
end
