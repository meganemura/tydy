#!/bin/sh
# Run signatures replays through verification/check.sh.
replay signatures/signature_bytes.rb
replay signatures/inline_comment.rb
replay signatures/import_sites.rb
replay signatures/parameter_sites.rb
replay signatures/declaration_owner.rb
replay signatures/alias_capture.rb
replay signatures/type_variable.rb
replay signatures/inline_bound.rb
replay signatures/constructor_bound.rb
replay signatures/inline_imports.rb
replay signatures/inline_parser.rb
replay signatures/annotation_tuple.rb
replay signatures/type_arguments.rb
replay signatures/class_type_arguments.rb
replay signatures/type_argument_context.rb
replay signatures/type_argument_owner_alias.rb
replay signatures/type_argument_heredoc.rb
replay signatures/type_argument_factory.rb
replay signatures/block_type_arguments.rb
replay signatures/extract_type_arguments.rb
replay signatures/extract_type_assertion.rb
replay signatures/inline_type_arguments.rb
replay signatures/local_type_argument_pairs.rb
replay signatures/call_site_inventory.rb
replay signatures/pick_roles.rb
replay signatures/same_name_type_arguments.rb
