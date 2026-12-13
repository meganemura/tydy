#!/bin/sh
# Run source replays through verification/check.sh.
replay source/defined_reader.rb
replay source/cli_dispatch.rb
replay source/cli_diff.rb
replay source/selector_roundtrip.rb
replay source/cli_startup.rb
replay source/safe_navigation.rb
replay source/modifier.rb
replay source/index_receiver.rb
replay source/early_symbol.rb
replay source/diagnostic_range.rb
replay source/reader_metadata.rb
replay source/continuation.rb
replay source/crlf_utf8_transport.rb
