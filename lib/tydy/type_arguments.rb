# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Steep reads each explicit type argument separately and looks for
  # a comma at the end of its RBS location. An outer pair of parentheses
  # can leave the closing parenthesis there and hide the next argument.
  module TypeArguments
    module_function

    # @rbs text: String
    def payload(text) #: String?
      text[/\A#\s*\$\s*(.*)\z/, 1]
    end

    # Steep matches a type application's comment to the line where
    # the call's selector starts. The comment can be outside the call's
    # lexical namespace when a scope closes on the same line.
    # @rbs source: Source
    # @rbs path: String
    def selectors(source, path) #: Hash[Integer, Array[Integer]]
      offsets = {} #: Hash[Integer, Array[Integer]]
      outside = Set.new #: Set[Integer]
      source.each_visit(path) do |visit|
        node = visit.node
        if (node.is_a?(Prism::InterpolatedStringNode) || node.is_a?(Prism::InterpolatedXStringNode)) && node.heredoc?
          exclude_heredoc_selectors(node, node.location.end_line, outside)
        end
        if node.is_a?(Prism::CallNode) && (!node.receiver || node.call_operator_loc) && (selector = node.message_loc)
          (offsets[selector.start_line] ||= []) << selector.start_offset unless outside.include?(selector.start_offset)
        end
      end
      offsets
    end

    # Steep's ancestor expression range ends at the heredoc opener,
    # even when Prism still exposes the interpolation and its calls.
    # @rbs node: Prism::Node
    # @rbs last_line: Integer
    # @rbs outside: Set[Integer]
    def exclude_heredoc_selectors(node, last_line, outside) #: void
      if node.is_a?(Prism::CallNode) && (selector = node.message_loc) && selector.start_line > last_line
        outside.add(selector.start_offset)
      end
      node.compact_child_nodes.each { exclude_heredoc_selectors(_1, last_line, outside) }
    end
    private_class_method :exclude_heredoc_selectors

    # Keep every location relative to the complete payload. Reject an
    # unconsumed suffix even if Steep would accept the shorter list.
    # @rbs code: String
    # @rbs variables: Array[Symbol]
    def parse(code, variables = []) #: Array[RBS::Types::t]?
      args = [] #: Array[RBS::Types::t]
      pos = 0
      while pos < code.size
        type = RBS::Parser.parse_type(code, byte_range: code[0, pos].to_s.bytesize...code.bytesize, variables: variables)
        return unless type && (loc = type.location) && loc.start_pos == pos && loc.end_pos > pos
        args << type
        rest = code[loc.end_pos..].to_s
        return args if rest.strip.empty?
        comma = rest[/\A\s*,\s*/] or return
        pos = loc.end_pos + comma.size
      end
      nil
    rescue RBS::ParsingError
      nil
    end
  end
end
