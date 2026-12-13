#!/bin/sh
# Run constants replays through verification/check.sh.
replay constants/defined_constant.rb
replay constants/constant_metadata.rb
replay constants/delete_class.rb
replay constants/constant_header.rb
replay constants/constant_parent.rb
replay constants/literal_sharing.rb
replay constants/constant_move.rb
replay constants/constant_observer.rb
replay constants/sibling_line.rb
