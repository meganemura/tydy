#!/bin/sh
# Run locals replays through verification/check.sh.
replay locals/defined_operand.rb
replay locals/index_exception.rb
replay locals/safe_skip.rb
replay locals/short_circuit.rb
replay locals/block_repeat.rb
replay locals/next_skip.rb
replay locals/block_local.rb
replay locals/line_sensitive_local.rb
replay locals/local_line_transport.rb
replay locals/method_location_transport.rb
replay locals/constant_location_transport.rb
replay locals/inherited_constant_location.rb
replay locals/nested_constant_location.rb
replay locals/constant_order.rb
replay locals/split_local.rb
replay locals/split_local.rb --guard
replay locals/catalog.rb
replay locals/split_files.rb
replay locals/survey.rb
replay locals/price_tag.rb
replay locals/line_of.rb
replay locals/allocation.rb
