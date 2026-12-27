# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # `&:name` written out as a block: `items.map(&:total)` becomes
  # `items.map { _1.total }`, so the type checker sees the call of `total`
  # and a rename of it no longer stops there. A symbol's proc calls the
  # method on its first argument with the rest as arguments, and a block
  # with `_1` takes the first argument only, so the two are the same only
  # when the method the call reaches yields one value. tydy reads that from
  # the block type of every declaration the call reaches, in the RBS.
  class ExpandBlock
    DOT_NAME = /\A[a-z_][A-Za-z0-9_]*[?!]?\z/ #: Regexp

    # @rbs @source: Source
    # @rbs @calls: Calls
    # @rbs @env: RBS::Environment
    # @rbs @path: String
    # @rbs @line: Integer
    # @rbs @name: String
    # @rbs @builder: RBS::DefinitionBuilder?

    attr_reader :edits #: Array[Rename::Edit]
    attr_reader :blockers #: Array[Rename::Blocker]

    # @rbs calls: Calls
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs path: String
    # @rbs line: Integer
    # @rbs name: String
    def initialize(calls, source, hierarchy, path:, line:, name:) #: void
      @calls = calls
      @source = source
      @env = hierarchy.env
      @path = path
      @line = line
      @name = name.delete_prefix(":").delete_prefix("&:")
      @edits = []
      @blockers = []
      plan
    end

    def ok? #: bool
      blockers.empty?
    end

    # Writes the edits, and gives back the file's text before them.
    def write #: Hash[String, String]
      full = File.join(@source.root, @path)
      text = File.binread(full)
      out = text.dup
      edits.sort_by { [-_1.from, -_1.to] }.each { |e| out[e.from...e.to] = e.text }
      File.binwrite(full, out)
      { @path => text }
    end

    private

    # @rbs reason: String
    # @rbs fix: String?
    def refuse(reason, fix = nil) #: nil
      @blockers << Rename::Blocker.new(path: @path, line: @line, reason: reason, fix: fix)
      nil
    end

    def plan #: void
      return refuse("#{@name} is not a method name a block can call with a dot") unless @name.match?(DOT_NAME)
      return refuse("#{@path} is not a Ruby file tydy reads") unless @source.ruby_paths.include?(@path)
      found = [] #: Array[[Prism::CallNode, Array[Prism::Node]]]
      names = [] #: Array[String]
      @source.each_visit(@path) do |visit|
        node = visit.node
        next unless node.is_a?(Prism::CallNode) && node.location.start_line <= @line && @line <= node.location.end_line
        arg = node.block
        next unless arg.is_a?(Prism::BlockArgumentNode) && arg.location.start_line == @line
        symbol = arg.expression
        next unless symbol.is_a?(Prism::SymbolNode)
        names << symbol.unescaped
        found << [node, visit.scopes] if symbol.unescaped == @name
      end
      if found.empty?
        fix = "check the line and pass the method name after &: without the prefix"
        if names.size == 1 && (name = names.first) && name.match?(DOT_NAME)
          fix = "for &:#{name}, pass #{name} as the method name"
        end
        return refuse("no &:#{@name} on line #{@line}", fix)
      end
      return refuse("&:#{@name} occurs #{found.size} times on line #{@line}", "write the others out by hand first") if found.size > 1
      node, scopes = found.fetch(0)
      if scopes.any? { (_1.is_a?(Prism::BlockNode) || _1.is_a?(Prism::LambdaNode)) && (_1.parameters.is_a?(Prism::NumberedParametersNode) || _1.parameters.is_a?(Prism::ItParametersNode)) }
        return refuse("a block around it uses numbered parameters, so _1 would not parse", "write the block out by hand with a named parameter")
      end
      return unless yields_one?(node)
      if (override = symbol_proc_override)
        path, location = override
        return refuse("Symbol#to_proc may change at #{path}:#{location.start_line}", "keep the symbol proc or check the override before expanding it")
      end
      if (protected = protected_method)
        path, location = protected
        return refuse("#{@name} can be protected at #{path}:#{location.start_line}", "keep the symbol proc or use a public method")
      end
      write_out(node)
    end

    # The symbol conversion can itself run a project-defined method.
    # Recognize ordinary reopenings of the core class and direct evals.
    def symbol_proc_override #: [String, Prism::Location]?
      @source.ruby_paths.each do |path|
        next unless @source.text(path).match?(/\bSymbol\b/)
        @source.each_visit(path) do |visit|
          node = visit.node
          if node.is_a?(Prism::CallNode)
            receiver = node.receiver&.slice
            # Even inside a module, an unqualified constant can resolve
            # to the top-level Symbol or Object.
            if %w[::Symbol ::Object::Symbol Symbol Object::Symbol].include?(receiver)
              block = node.block
              if %i[class_eval module_eval class_exec module_exec].include?(node.name)
                return [path, node.location] if node.arguments || !block.is_a?(Prism::BlockNode)
                return [path, node.location] if block.breadth_first_search { changes_symbol_proc?(_1) }
              elsif changes_symbol_proc?(node, explicit: true)
                return [path, node.location]
              end
            end
          end
          next unless %w[::Symbol ::Object::Symbol].include?(visit.owner) && !visit.singleton
          return [path, node.location] if changes_symbol_proc?(node)
        end
      end
      nil
    end

    # @rbs node: Prism::Node
    # @rbs explicit: bool
    def changes_symbol_proc?(node, explicit: false) #: bool
      case node
      when Prism::DefNode
        !node.receiver && node.name == :to_proc
      when Prism::AliasMethodNode
        target = node.new_name
        target.is_a?(Prism::SymbolNode) && target.unescaped == "to_proc"
      when Prism::UndefNode
        node.names.any? { _1.is_a?(Prism::SymbolNode) && _1.unescaped == "to_proc" }
      when Prism::CallNode
        return false if !explicit && node.receiver && !node.receiver.is_a?(Prism::SelfNode)
        return true if %i[include prepend].include?(node.name)
        return false unless %i[define_method alias_method remove_method undef_method].include?(node.name)
        args = node.arguments&.arguments || []
        names = %i[define_method alias_method].include?(node.name) ? args.take(1) : args
        names.any? do |name|
          if name.is_a?(Prism::SymbolNode) || name.is_a?(Prism::StringNode)
            name.unescaped == "to_proc"
          else
            true
          end
        end
      else
        false
      end
    end

    # An explicit receiver can reach a protected method when self is
    # related to its owner. A symbol proc uses public dispatch in CRuby.
    def protected_method #: [String, Prism::Location]?
      paths = @source.ruby_paths.select { @source.text(_1).match?(/\bprotected\b/) }
      return if paths.empty?
      names = protected_spellings
      paths.each do |path|
        @source.each_visit(path) do |visit|
          node = visit.node
          if node.is_a?(Prism::CallNode) && node.name == :protected && (args = node.arguments)
            return [path, node.location] if args.arguments.any? { protected_name?(_1, names) }
          elsif node.is_a?(Prism::StatementsNode)
            location = protected_definition(node, names)
            return [path, location] if location
          end
        end
      end
      nil
    end

    # Ruby aliases capture their source method's visibility. Follow
    # known spellings even when the alias lives in another source file.
    # Taking the union across owners keeps ambiguous lookups conservative.
    def protected_spellings #: Set[String]
      aliases = {} #: Hash[String, Array[String]]
      @source.ruby_paths.each do |path|
        next unless @source.text(path).match?(/\b(?:alias|alias_method)\b/)
        @source.each_visit(path) do |visit|
          node = visit.node
          names = case node
                  when Prism::AliasMethodNode then [node.new_name, node.old_name]
                  when Prism::CallNode then node.arguments&.arguments if node.name == :alias_method
                  end
          next unless names && names.size == 2
          new_name, origin = names
          next unless (new_name.is_a?(Prism::StringNode) || new_name.is_a?(Prism::SymbolNode)) &&
            (origin.is_a?(Prism::StringNode) || origin.is_a?(Prism::SymbolNode))
          (aliases[new_name.unescaped] ||= []) << origin.unescaped
        end
      end
      pending = [@name]
      known = Set[] #: Set[String]
      while (name = pending.pop)
        pending.concat(aliases[name] || []) if known.add?(name)
      end
      known
    end

    # @rbs statements: Prism::StatementsNode
    # @rbs names: Set[String]
    def protected_definition(statements, names) #: Prism::Location?
      protected = false
      statements.body.each do |statement|
        if statement.is_a?(Prism::CallNode) && !statement.receiver && !statement.arguments &&
            %i[private protected public module_function].include?(statement.name)
          protected = statement.name == :protected
        elsif protected && protected_name?(statement, names, definition: true)
          return statement.location
        end
      end
      nil
    end

    # @rbs node: Prism::Node
    # @rbs names: Set[String]
    # @rbs definition: bool
    def protected_name?(node, names, definition: false) #: bool
      case node
      when Prism::DefNode
        !node.receiver && names.include?(node.name.to_s)
      when Prism::StringNode, Prism::SymbolNode
        !definition && names.include?(node.unescaped)
      when Prism::CallNode
        if %i[attr attr_reader attr_writer attr_accessor].include?(node.name) && (args = node.arguments)
          args.arguments.any? do |arg|
            next false if arg.is_a?(Prism::TrueNode) || arg.is_a?(Prism::FalseNode)
            next true unless arg.is_a?(Prism::SymbolNode) || arg.is_a?(Prism::StringNode)
            reader = node.name != :attr_writer && names.include?(arg.unescaped)
            writer = %i[attr attr_writer attr_accessor].include?(node.name) && names.include?("#{arg.unescaped}=")
            reader || writer
          end
        else
          !definition
        end
      else
        !definition
      end
    end

    # The block type of every declaration the call reaches takes one value.
    # @rbs node: Prism::CallNode
    def yields_one?(node) #: bool
      call = @calls.named(node.name.to_s).find { _1.path == @path && @source.offset(@path, _1.line, _1.column) == node.location.start_offset }
      return !!refuse("the type checker did not record the call of #{node.name}") unless call
      return !!refuse("the type checker reports an error at the call of #{node.name}", "fix the error first") if call.kind == "error"
      return !!refuse("the call of #{node.name} is #{call.kind}, so what it yields is not known", "give the receiver a type") unless call.kind == "typed"
      return !!refuse("the call of #{node.name} reaches no declaration") if call.decls.empty?
      call.decls.each do |decl|
        types = method_types(decl) or return !!refuse("#{decl} is not in the RBS tydy reads")
        blocks = types.filter_map(&:block)
        return !!refuse("#{decl} takes no block in the RBS") if blocks.empty?
        blocks.each do |block|
          fn = block.type
          one = fn.is_a?(RBS::Types::Function) && fn.required_positionals.size == 1 && fn.optional_positionals.empty? &&
            fn.rest_positionals.nil? && fn.trailing_positionals.empty? && fn.required_keywords.empty? && fn.optional_keywords.empty? && fn.rest_keywords.nil?
          return !!refuse("#{decl} yields #{fn.param_to_s}, and &:#{@name} would pass the rest to #{@name}", "write the block out by hand") unless one
        end
      end
      true
    end

    # @rbs decl: String
    def method_types(decl) #: Array[RBS::MethodType]?
      match = decl.match(/\A(.+?)(#|\.)([^#.]+)\z/) or return
      name = RBS::TypeName.parse(match[1].to_s)
      builder = @builder ||= RBS::DefinitionBuilder.new(env: @env)
      definition = match[2] == "#" ? builder.build_instance(name) : builder.build_singleton(name)
      definition.methods[match[3].to_s.to_sym]&.method_types
    rescue RBS::BaseError
      nil
    end

    # `(&:name)` alone goes with its parentheses; after other arguments it
    # goes with its comma. A call without parentheses is refused, because
    # a brace block there would bind to the last argument.
    # @rbs node: Prism::CallNode
    def write_out(node) #: void
      arg = node.block or return
      close = node.closing_loc
      opening = node.opening_loc
      return refuse("the call has no parentheses, so a brace block would go to its last argument", "add parentheses first") unless close && opening
      last = node.arguments&.arguments&.last&.location
      first = last ? last.end_offset : opening.start_offset
      limit = last ? arg.location.end_offset : close.end_offset
      first_line = last ? last.end_line : opening.start_line
      last_line = last ? arg.location.end_line : close.end_line
      comments = @source.tree(@path).comments.map(&:location)
      if comments.any? { arg.location.start_offset <= _1.start_offset && _1.start_offset < arg.location.end_offset }
        return refuse("the symbol argument contains a comment", "put the comment outside the symbol argument")
      end

      selector_line = node.message_loc&.start_line || node.location.start_line
      detached = selector_line != close.end_line && comments.any? do |loc|
        loc.start_line == close.end_line && loc.start_offset >= close.end_offset && TypeArguments.payload(loc.slice)
      end
      if detached
        if TypeArguments.selectors(@source, @path).key?(close.end_line)
          return refuse("an explicit type argument on the closing line may belong to another call", "put that call and its type argument on a separate line")
        end
        # The new selector must not inherit a comment from the closing line.
        indent = close.start_line_slice[/\A[ \t]*/].to_s
        text = @source.text(@path)
        newline = text.index("\n", close.end_offset) || text.rindex("\n", close.start_offset)
        ending = newline && newline.positive? && text.getbyte(newline - 1) == 13 ? "\r\n" : "\n"
        block = " {#{ending}#{indent}  _1.#{@name}#{ending}#{indent}}"
      else
        block = " { _1.#{@name} }"
      end

      # Preserve comments in the removed bytes. Joining the first and last
      # lines of the replacement can also turn a detached trailing # $
      # into a type argument on the selector's line.
      keep_parentheses = detached || comments.any? do |loc|
        (first <= loc.start_offset && loc.start_offset < limit) ||
          (first_line < last_line && loc.start_line == last_line && loc.start_offset >= limit)
      end
      if keep_parentheses
        line_breaks = arg.location.slice.gsub(/[^\r\n]/, "")
        @edits << Rename::Edit.new(path: @path, from: arg.location.start_offset, to: arg.location.end_offset, text: line_breaks, why: "block")
        @edits << Rename::Edit.new(path: @path, from: close.end_offset, to: close.end_offset, text: block, why: "block")
      elsif last
        @edits << Rename::Edit.new(path: @path, from: first, to: limit, text: "", why: "block")
        @edits << Rename::Edit.new(path: @path, from: close.end_offset, to: close.end_offset, text: block, why: "block")
      else
        @edits << Rename::Edit.new(path: @path, from: first, to: limit, text: block, why: "block")
      end
    end
  end
end
