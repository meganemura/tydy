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
