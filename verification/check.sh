#!/bin/sh
# Regenerate the example certificates in memory with actual refactorings.
set -eu
cd "$(dirname "$0")/.."
(
  cd verification/rename
  lake build
  lake env lean -DwarningAsError=true Audit.lean
  ruby protocol.rb
  ruby generated.rb
)
for example in shop defined_method defined_operand defined_constant defined_reader reflection reflection_survey cli_dispatch cli_diff selector_roundtrip cli_startup safe_navigation modifier index_receiver block_local early_symbol diagnostic_range signature_bytes inline_comment reader_metadata constant_metadata delete_class constant_header import_sites rename_sites rename_alias_imports parameter_sites declaration_owner alias_capture type_variable inline_bound constructor_bound continuation inline_imports inline_parser annotation_tuple type_arguments class_type_arguments type_argument_context type_argument_owner_alias type_argument_heredoc type_argument_factory block_type_arguments extract_type_arguments extract_type_assertion line_sensitive_local local_line_transport method_location_transport constant_location_transport inline_type_arguments local_type_argument_pairs same_name_type_arguments symbol_proc dispatch local_dispatch hierarchies coverage forward effects argument_order argument_read inline_binding inline_send inline_keyword split_local; do
  echo "Checking $example"
  ruby -S bundle exec ruby "verification/rename/$example.rb"
done
echo "Checking split_local with an early return"
ruby -S bundle exec ruby verification/rename/split_local.rb --guard
echo "Checking ProductCode#describe"
ruby -S bundle exec ruby verification/rename/catalog.rb
echo "Checking supplied source pairs"
ruby -S bundle exec ruby verification/rename/split_files.rb
echo "Surveying local assignments"
ruby -S bundle exec ruby verification/rename/survey.rb
echo "Checking PriceTag#print_label"
ruby -S bundle exec ruby verification/rename/price_tag.rb
echo "Checking Tydy::CLI#line_of"
ruby -S bundle exec ruby verification/rename/line_of.rb
echo "Checking mutable string allocation"
ruby -S bundle exec ruby verification/rename/allocation.rb
echo "Checking method body literals"
ruby -S bundle exec ruby verification/rename/inline_body.rb
echo "Checking constant path evaluation"
ruby -S bundle exec ruby verification/rename/constant_parent.rb
echo "Checking string constants"
ruby -S bundle exec ruby verification/rename/literal_sharing.rb
echo "Checking string moves"
ruby -S bundle exec ruby verification/rename/constant_move.rb
