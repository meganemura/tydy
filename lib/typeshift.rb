# frozen_string_literal: true
# rbs_inline: enabled

# typeshift: refactorings a Ruby project's RBS types prove. The type checker
# says which method each call reaches (Calls); typeshift rewrites the calls
# that reach the method, refuses when any place might, and checks after the
# write that every call still reaches what it reached.
module Typeshift
  class Error < StandardError; end
end

require_relative "typeshift/version"
require_relative "typeshift/target"
require_relative "typeshift/calls"
require_relative "typeshift/steep_calls"
require_relative "typeshift/hierarchy"
require_relative "typeshift/source"
require_relative "typeshift/rename"
require_relative "typeshift/sameness"
require_relative "typeshift/extract"
require_relative "typeshift/kept"
require_relative "typeshift/inline"
require_relative "typeshift/cli"
