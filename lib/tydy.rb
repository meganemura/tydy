# frozen_string_literal: true
# rbs_inline: enabled

# tydy: refactorings a Ruby project's RBS types prove. The type checker
# says which method each call reaches (Calls); tydy rewrites the calls
# that reach the method, refuses when any place might, and checks after the
# write that every call still reaches what it reached.
module Tydy
  class Error < StandardError; end
end

require_relative "tydy/version"
require_relative "tydy/target"
require_relative "tydy/calls"
require_relative "tydy/steep_calls"
require_relative "tydy/hierarchy"
require_relative "tydy/source"
require_relative "tydy/libraries"
require_relative "tydy/rename"
require_relative "tydy/sameness"
require_relative "tydy/extract"
require_relative "tydy/kept"
require_relative "tydy/inline"
require_relative "tydy/move"
require_relative "tydy/moved"
require_relative "tydy/plan"
require_relative "tydy/use_method"
require_relative "tydy/delete"
require_relative "tydy/privatize"
require_relative "tydy/drop"
require_relative "tydy/inline_param"
require_relative "tydy/require_keyword"
require_relative "tydy/omit_default"
require_relative "tydy/keyword"
require_relative "tydy/param"
require_relative "tydy/reorder"
require_relative "tydy/group"
require_relative "tydy/expand_block"
require_relative "tydy/data_keywords"
require_relative "tydy/add"
require_relative "tydy/constant"
require_relative "tydy/rename_class"
require_relative "tydy/inline_constant"
require_relative "tydy/extract_constant"
require_relative "tydy/inline_local"
require_relative "tydy/extract_local"
require_relative "tydy/pull_up"
require_relative "tydy/push_down"
require_relative "tydy/encapsulate"
require_relative "tydy/rename_ivar"
require_relative "tydy/static"
require_relative "tydy/delete_class"
require_relative "tydy/extract_module"
require_relative "tydy/move_constant"
require_relative "tydy/annotate"
require_relative "tydy/type_alias"
require_relative "tydy/fits"
require_relative "tydy/unify_overloads"
require_relative "tydy/cli"
