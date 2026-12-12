# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # An expression on one line given a name: `name = expression` goes before
  # the statement that holds it, and the expression becomes the name. The
  # expression then runs before the rest of the statement, so tydy writes
  # it only when that cannot be told apart. A computation must run
  # first and once. A plain symbol can also be prepared before a
  # safe-navigation call that may skip reading it.
  class ExtractLocal < InlineLocal
    # @rbs @text: String
    # @rbs @new: String

    # @rbs source: Source
    # @rbs path: String
    # @rbs line: Integer
    # @rbs text: String
    # @rbs name: String
    def initialize(source, path, line, text:, name:) #: void
      @text = text
      @new = name
      super(source, path, line)
    end

    private

    def plan #: void
      @name = @new
      return refuse("#{@new} is not a local variable name") unless @new.match?(/\A[a-z_][A-Za-z0-9_]*\z/) && !Move::KEYWORDS.include?(@new)
      found = expression or return
      node, statement, scope = found
      if uses(scope, @new.to_sym).any?(&:any?) || calls_named?(scope)
        return refuse("#{@new} is already a local or a call in this scope", "choose another name")
      end
      return refuse("the expression holds a heredoc, whose body cannot move with it") if heredoc?(node)
      return refuse("the expression is the whole statement") if node.equal?(statement)
      if !node.is_a?(Prism::LocalVariableReadNode) && @source.syntax_observed?(@path, node)
        return refuse("defined? observes the expression and may skip its evaluation", "leave the operand in place or extract the whole defined? expression")
      end
      if skipped_by_nil?(statement, node, node)
        return refuse("&. may skip the expression when the receiver is nil", "leave the expression inside the call")
      end
      early_symbol = safe_symbol_argument?(statement, node)
      unless early_symbol || first_to_run?(statement, node, scope)
        return refuse("other code runs before the expression in its statement, or may skip or repeat it", "extract the code that runs first, or extract by hand")
      end
      text = @source.text(@path)
      start = statement.location.start_offset
      line_start = (text.byteslice(0, start).to_s.rindex("\n") || -1) + 1
      indent = text.byteslice(line_start, start - line_start).to_s
      return refuse("the statement shares its line with other code", "put it on a line of its own") unless indent.strip.empty?
      if (hazard = line_observation(statement.location.start_offset))
        return refuse(hazard, "keep the source line positions unchanged")
      end
      annotation = type_argument_to_move(node, statement, scope)
      return unless ok?
      annotation ||= type_assertion_to_move(node, statement, scope)
      return unless ok?
      finish = node.location.end_offset
      suffix = ""
      if annotation
        finish = annotation.start_offset + annotation.slice.chomp.bytesize
        suffix = text.byteslice(node.location.end_offset...finish).to_s
      end
      newline = text.index("\n", start)
      ending = newline && newline.positive? && text.getbyte(newline - 1) == 13 ? "\r\n" : "\n"
      assignment = "#{indent}#{@new} = #{node.slice}#{suffix}#{ending}"
      if early_symbol || scope.is_a?(Prism::BlockNode) || scope.is_a?(Prism::LambdaNode)
        proposed = text.dup
        proposed[node.location.start_offset...node.location.end_offset] = @new.b
        proposed[line_start, 0] = assignment.b
        unless local_binding?(proposed, start, node.location.start_offset + assignment.bytesize)
          return refuse("#{@new} may capture a local from an enclosing scope", "choose a fresh name unused outside the block or lambda")
        end
      end
      edit(line_start, line_start, assignment, "assignment")
      edit(node.location.start_offset, finish, @new, "read")
    end

    # Steep attaches a type argument to the selector's line. A direct
    # argument in an ordinary method body can take its trailing comment
    # with it when it is the only selector on that line.
    # @rbs node: Prism::Node
    # @rbs statement: Prism::Node
    # @rbs scope: Prism::Node
    def type_argument_to_move(node, statement, scope) #: Prism::Location?
      loc = node.location
      comments = @source.tree(@path).comments.filter_map do |comment|
        at = comment.location
        at if (loc.start_line..loc.end_line).cover?(at.start_line) && TypeArguments.payload(at.slice)
      end
      return if comments.empty?

      if loc.start_line == loc.end_line
        selectors = TypeArguments.selectors(@source, @path)[loc.start_line] || []
        return unless selectors.any? { loc.start_offset <= _1 && _1 < loc.end_offset }
        if node.is_a?(Prism::CallNode) && !node.block && (selector = node.message_loc) &&
            selectors == [selector.start_offset] && (comment = comments.first)
          if direct_method_argument?(node, statement, scope) && comment.start_offset >= loc.end_offset &&
              @source.text(@path).byteslice(loc.end_offset...comment.start_offset).to_s.strip.empty?
            return comment
          end
        end
      end
      refuse("cannot preserve the explicit type arguments during extraction", "keep the call and its type annotation together")
      nil
    end

    # An assertion on its own argument line supplies a type hint to the
    # expression itself. Keep that hint on the right side of the new
    # assignment. An assertion elsewhere can belong to an enclosing node.
    # @rbs node: Prism::Node
    # @rbs statement: Prism::Node
    # @rbs scope: Prism::Node
    def type_assertion_to_move(node, statement, scope) #: Prism::Location?
      loc = node.location
      comment = @source.tree(@path).comments.grep(Prism::InlineComment).find do |entry|
        (loc.start_line..loc.end_line).cover?(entry.location.start_line) && type_assertion?(entry.location.slice)
      end
      return unless comment

      at = comment.location
      text = @source.text(@path)
      first_crlf = text.index("\r\n")
      if loc.start_line == loc.end_line && loc.end_offset <= at.start_offset &&
          (!first_crlf || first_crlf >= at.start_offset) &&
          loc.start_line_slice.byteslice(0, loc.start_column).to_s.strip.empty? &&
          text.byteslice(loc.end_offset...at.start_offset).to_s.strip.empty? &&
          direct_method_argument?(node, statement, scope) &&
          (node.is_a?(Prism::ArrayNode) || (node.is_a?(Prism::CallNode) && !node.block))
        return at
      end

      refuse("cannot preserve the type assertion during extraction", "keep the expression and its type assertion together")
    end

    # @rbs comment: String
    def type_assertion?(comment) #: bool
      match = comment.match(/\A#[ \t]*:[ \t]*(.+)\z/)
      !!(match && RBS::Parser.parse_type(match[1].to_s.strip, require_eof: true))
    rescue RBS::ParsingError
      false
    end

    # @rbs node: Prism::Node
    # @rbs statement: Prism::Node
    # @rbs scope: Prism::Node
    def direct_method_argument?(node, statement, scope) #: bool
      body = scope.body if scope.is_a?(Prism::DefNode)
      return false unless body.is_a?(Prism::StatementsNode) && body.body.include?(statement)
      outer = statement.is_a?(Prism::LocalVariableWriteNode) ? statement.value : statement
      return false unless outer.is_a?(Prism::CallNode) && !outer.receiver && !outer.block
      !!outer.arguments&.arguments&.any? { _1.equal?(node) }
    end

    # An ordinary symbol has no computation to skip. Keep the receiver
    # and every other argument in place. Only follow direct argument
    # and keyword-value paths, never a branch or an enclosing block.
    # @rbs statement: Prism::Node
    # @rbs target: Prism::Node
    def safe_symbol_argument?(statement, target) #: bool
      return false unless target.is_a?(Prism::SymbolNode) && target.slice.match?(/\A:[A-Za-z_]\w*\z/)
      node = statement
      while (child = child_toward(node.compact_child_nodes, target))
        case node
        when Prism::CallNode
          return false if node.block || node.attribute_write?
          args = node.arguments
          return false unless args && child.equal?(args)
          return args.arguments.one? && args.arguments.first.equal?(target) if node.safe_navigation?
        when Prism::AssocNode
          return false unless node.key.is_a?(Prism::SymbolNode) && child.equal?(node.value)
        when Prism::ArgumentsNode, Prism::KeywordHashNode, Prism::LocalVariableWriteNode
          # Continue toward the guarded send.
        else
          return false
        end
        node = child
      end
      false
    end

    # A previously unused name in a block can still write a local in
    # an outer scope. Parse both edits together so Ruby's declaration
    # order and block shadowing determine the binding at each token.
    # @rbs text: String
    # @rbs write_at: Integer
    # @rbs read_at: Integer
    def local_binding?(text, write_at, read_at) #: bool
      tree = Prism.parse(text, filepath: @path)
      return false unless tree.success?
      write = tree.value.breadth_first_search do |node|
        node.is_a?(Prism::LocalVariableWriteNode) && node.location.start_offset == write_at &&
          node.name.to_s == @new && node.depth.zero?
      end
      read = tree.value.breadth_first_search do |node|
        node.is_a?(Prism::LocalVariableReadNode) && node.location.start_offset == read_at &&
          node.name.to_s == @new && node.depth.zero?
      end
      !write.nil? && !read.nil?
    end

    # The one node on the line whose text is the given text, the statement
    # it is in, and the scope of that statement.
    def expression #: [Prism::Node, Prism::Node, Prism::Node]?
      hits = [] #: Array[[Prism::Node, Prism::Node, Prism::Node]]
      # @type var walk: ^(Prism::Node, Prism::Node?, Prism::Node) -> void
      walk = ->(node, statement, scope) do
        if statement && node.location.start_line == @line && node.slice == @text && !node.is_a?(Prism::StatementsNode) &&
           !node.is_a?(Prism::ArgumentsNode) && hits.none? { _1[0].location.start_offset == node.location.start_offset }
          hits << [node, statement, scope]
        end
        inner = node.is_a?(Prism::DefNode) || node.is_a?(Prism::BlockNode) || node.is_a?(Prism::LambdaNode) ? node : scope
        # In a modifier the body starts before its predicate. Inserting
        # before that line would escape the guard or the loop. Keep the
        # enclosing statement so first_to_run? sees the control flow.
        case node
        when Prism::IfNode, Prism::UnlessNode, Prism::WhileNode, Prism::UntilNode
          guarded = node.statements
          if guarded && guarded.location.start_offset < node.predicate.location.start_offset
            guarded.body.each { walk.call(_1, statement, inner) }
            walk.call(node.predicate, statement, inner)
            next
          end
        end
        body = node.is_a?(Prism::ParenthesesNode) ? node.body : nil
        if body.is_a?(Prism::StatementsNode)
          # Parentheses group an expression; they do not start statements.
          body.body.each { walk.call(_1, statement, inner) }
        elsif node.is_a?(Prism::StatementsNode)
          node.body.each { walk.call(_1, _1, inner) }
        else
          node.compact_child_nodes.each { walk.call(_1, inner.equal?(scope) ? statement : nil, inner) }
        end
      end
      tree = @source.tree(@path).value
      walk.call(tree, nil, tree)
      return refuse("no expression on line #{@line} reads #{@text}", "give the expression's text exactly as written") if hits.empty?
      return refuse("#{@text} occurs #{hits.size} times on line #{@line}", "extract by hand") if hits.size > 1
      hits.fetch(0)
    end

    # A call without a receiver, or a parameter, by the new name.
    # @rbs scope: Prism::Node
    def calls_named?(scope) #: bool
      stack = [scope] #: Array[Prism::Node]
      while (node = stack.pop)
        case node
        when Prism::CallNode
          return true if node.receiver.nil? && node.name.to_s == @new
        when Prism::RequiredParameterNode, Prism::OptionalParameterNode, Prism::RequiredKeywordParameterNode,
             Prism::OptionalKeywordParameterNode, Prism::BlockLocalVariableNode
          return true if node.name.to_s == @new
        when Prism::RestParameterNode, Prism::KeywordRestParameterNode, Prism::BlockParameterNode
          return true if node.name.to_s == @new
        end
        node.compact_child_nodes.each { stack << _1 }
      end
      false
    end
  end
end
