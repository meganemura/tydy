#!/bin/sh
# Run calls replays through verification/check.sh.
replay calls/symbol_proc.rb
replay calls/forward.rb
replay calls/effects.rb
replay calls/argument_order.rb
replay calls/argument_read.rb
replay calls/inline_binding.rb
replay calls/inline_send.rb
replay calls/inline_keyword.rb
replay calls/inline_body.rb
replay calls/ensure_cleanup.rb
replay calls/pull_push_guards.rb
replay calls/rescue_else.rb
replay calls/cop_rewrite.rb
replay calls/extract_use_method.rb
replay calls/method_relocation.rb
replay calls/parameter_edits.rb
