# frozen_string_literal: true
# rbs_inline: enabled

require "set"

module Tydy
  # The names Ruby itself may call a method by, for a rule that counts the
  # calls of a method in the texts. It is pure: a name in, whether a call may
  # come from a place that is no call of that name out.
  #
  # Two kinds of place hide one. The syntax runs writers and operators
  # (`kind, x = :a, 1`, `case :a when Kind`, `kind ||= :a`), so a name counts
  # unless it is a plain word. Ruby's C code runs a word by its name, as
  # method_added. Which of them it runs on any object is a question for a
  # reader of C, so every name that the sources of Ruby 3.4, 4.0, and 4.1
  # hold as an ID counts, which costs the renames of a few that it never runs.
  # `load` is left out: its one ID there is the level of an error of Prism
  # (ID2SYM(rb_intern("load")) in prism/extension.c), which calls nothing.
  module RubyCalls
    NAMES = %w[
      _ _1 _2 _3 _4 _5 _6 _7 _8 _9 __activated_refinements__ __autoload__ __box_entry__ __builtin __classpath__ __defined_at__
      __goto__ __id__ __keyword_init__ __label__ __members__ __members_back__ __memory_view__ __ossl_cb_state__
      __recursive_key__ __refined_class__ __refinements__ __send__ __tmp_classpath__ __using_iclasses__ _activated _alloc
      _alone _dump _dump_data _enumerable_ _fork _load _load_data _separator abbr abbreviation aborted abs add_jit_hook
      add_yjit_hook additional_certs address_resolve ajd alias alias_method allocate allowed_digests alpn_protocols
      alpn_select_cb and any? append_features arg args arguments at atime attach_comments auth_tag_len backtrace base basename
      begin beginning_of_line? binmode binread binwrite bio_rbuf bio_wbuf birthtime bitblt block blockdev? blocking
      blocking_operation_wait bol? bool bottom branch_stub_hit branches break bt bt_locations buffer by bytes byteslice
      ca_certs ca_file ca_path call call_yjit_hooks callback_state canonical capacity casecmp category cause ceil cert
      cert_store certificate chain char chardev? chmod chomp chomp! chop chown chr chunk_categorize chunk_enumerable class
      class_options_help client_ca client_cert_cb clock_gettime clone close closed? coerce color command_line compile
      compile_error compile_option= compressed config connect_timeout connection console const_added const_missing const_string
      convert_to_uri create_id critical= crl ctime data decode deconstruct deconstruct_keys deep_const_get default
      default_policy_id define_method delete denominator deprecate_constant deprecated deprecation_warning desc
      destination_encoding destination_encoding_name detailed_message dictionaries dig digest digest_length directory? dirname
      dispatch div divmod double double_heap dst? dup each each_byte each_char each_codepoint each_entry each_line easter_egg
      easter_egg_logo empty empty? encode encoding end end_document end_mapping end_sequence end_stream ensure ensure_shareable
      entries entry_stub_hit eof? eql? errno error error_bytes error_char error_code error_string errors escapeHTML eval
      event_location events exception excl exclude_end exclude_end? executable? executable_real? exist? exited expand_heap
      expand_path experimental extend extend_object extended external_encoding extname extra_chain_cert fast_fallback fdiv
      fiber fiber_interrupt file? fileno filepath filesystem find_timezone finish finite? fixed_anchor flatten! float floor
      flush fnmatch for for_fd force foreach freeze frozen_string_literal ftype full_message gem gen_time
      get_options_from_invocations getbyte getc gets getwd glob group grpowned? gsub gsub! half hash helpcontext helpfile
      hexdigest hostname hour hybrid include include? included incomplete_input indefinite_length indentation infinite? info
      inherited initialize_clone initialize_copy initialize_dup inspect inspect_sockaddr installation_parallelization
      instance_variables_to_inspect int int16_t int32_t int64_t int8_t integer? intern internal_encoding intptr_t io io_close
      io_pread io_pwrite io_read io_select io_wait io_write isdst issuer_certificate it iterations jd json_creatable?
      json_create kernel_sleep key key? key_set keylog_cb keyreq keyrest keyword_init lambda last_error= lchmod lchown length
      level license limit limit_read line line_width lineno lines link load_iseq loc local local_to_utc local_variables locale
      locals long long_long lsb_first lstat lutime main main_script make_shareable make_shareable_copy marshal_dump
      marshal_load match match_platforms? matchee max max_records mday memo memory_view mesg message metadata method
      method_added method_defined? method_missing method_removed method_undefined methods mgf1_hash microsecond millisecond min
      mkdir mon mon_initialize month move mtime name namespace nano_den nano_num nanosecond need_gvl new next nil nil?
      no_warning_require noblock nokey nonblock= noreason normalize normalized? not npn_protocols npn_protocols_encoded
      npn_select_cb nsec numerator numeric object_id of offset oid= ole_types on_ on_BEGIN on_CHAR on_END on___end__ on_alias
      on_alias_error on_aref on_aref_field on_arg_ambiguous on_arg_paren on_args_add on_args_add_block on_args_add_star
      on_args_forward on_args_new on_array on_aryptn on_assign on_assign_error on_assoc_new on_assoc_splat
      on_assoclist_from_args on_backref on_backtick on_bare_assoc_hash on_begin on_binary on_block_var on_blockarg on_bodystmt
      on_brace_block on_break on_call on_case on_class on_class_name_error on_cme_invalidate on_comma on_command
      on_command_call on_comment on_const on_const_path_field on_const_path_ref on_const_ref on_constant_ic_update
      on_constant_state_changed on_cvar on_def on_defined on_defs on_do_block on_dot2 on_dot3 on_dyna_symbol on_else on_elsif
      on_embdoc on_embdoc_beg on_embdoc_end on_embexpr_beg on_embexpr_end on_embvar on_ensure on_excessed_comma on_fcall
      on_field on_float on_fndptn on_for on_gvar on_hash on_heredoc_beg on_heredoc_dedent on_heredoc_end on_hshptn on_ident
      on_if on_if_mod on_ifop on_ignored_nl on_imaginary on_in on_int on_ivar on_kw on_kwrest_param on_label on_label_end
      on_lambda on_lbrace on_lbracket on_lparen on_magic_comment on_massign on_method_add_arg on_method_add_block
      on_mixed_keys_hash on_mlhs_add on_mlhs_add_post on_mlhs_add_star on_mlhs_new on_mlhs_paren on_module on_mrhs_add
      on_mrhs_add_star on_mrhs_new on_mrhs_new_from_args on_next on_nl on_nokw_param on_op on_opassign on_operator_ambiguous
      on_param_error on_params on_paren on_parse_error on_period on_program on_qsymbols_add on_qsymbols_beg on_qsymbols_new
      on_qwords_add on_qwords_beg on_qwords_new on_rational on_rbrace on_rbracket on_redo on_regexp_add on_regexp_beg
      on_regexp_end on_regexp_literal on_regexp_new on_rescue on_rescue_mod on_rest_param on_retry on_return on_return0
      on_rparen on_sclass on_semicolon on_sp on_stmts_add on_stmts_new on_string_add on_string_concat on_string_content
      on_string_dvar on_string_embexpr on_string_literal on_super on_symbeg on_symbol on_symbol_literal on_symbols_add
      on_symbols_beg on_symbols_new on_tlambda on_tlambeg on_top_const_field on_top_const_ref on_tracing_invalidate_all
      on_tstring_beg on_tstring_content on_tstring_end on_unary on_undef on_unless on_unless_mod on_until on_until_mod
      on_update_references on_var_alias on_var_field on_var_ref on_vcall on_void_stmt on_when on_while on_while_mod on_word_add
      on_word_new on_words_add on_words_beg on_words_new on_words_sep on_xstring_add on_xstring_literal on_xstring_new on_yield
      on_yield0 on_zsuper one_file_system oneshot_lines open open_timeout opt optname or original_context owned? p pack
      partial_script path performance period_for_utc pipe? plain pool pos pos= prepare_message prepend prepend_features
      prepended print print_command prism private private? private_call? proc process_wait ptrdiff_t public putc puts quo r
      raise_error rand rationalize rb_control_frame_t rb_iseq_t rbuf_size read read_nonblock readable? readable_real?
      readagain_bytes readline readlines readlink readpartial real? realdirpath realpath receive receiver recursive redo
      reference_chain remainder remote_address remove_const remove_method rename renegotiation_cb replace_checksum
      replace_encoding req require rescue reset resolv_timeout resolving respond_to? respond_to_missing? rest result retry
      return reverse_each rewind rgengc_allow_full_mark rmdir round ruby2_keywords salt salt_length scalar scheduler_close
      scopes sec seek send serial_number session_get_cb session_id_context session_new_cb session_remove_cb set set_backtrace
      set_encoding setgid? setuid? shareable short signm signo since singleton_method_added singleton_method_removed
      singleton_method_undefined singletonclass size size? size_t sleep sliceafter_enum sliceafter_pat sliceafter_pred
      slicebefore_enumerable slicebefore_sep_pat slicebefore_sep_pred slicewhen_enum slicewhen_inverted slicewhen_pred socket?
      sort_by source_encoding source_encoding_name split ssize_t start_document start_mapping start_sequence start_stream stat
      status stderr step sticky? storage store strategy strftime strict_unused_block style sub sub! subject_certificate
      subject_request submicro subsec succ symbolize_names symlink symlink? sync_close sysopen tag tag_class tagging
      tcp_fast_fallback test_mode_settings the_answer_to_life_the_universe_and_everything timeout timeout_after tmp_dh_callback
      to to_a to_ary to_c to_der to_enum to_f to_hash to_i to_int to_io to_json to_open to_path to_proc to_ptr to_r to_regexp
      to_s to_str to_strio to_sym to_time top toward translate true_cause truncate try_convert tty? type uintptr_t unblock
      uncompressed undef_method uniq unlink unpack unused_bits update usec utc utc_offset utc_to_local utime value value=
      variadic verify verify_callback verify_certificate_identity verify_depth verify_hostname verify_mode version void voidp
      wait warn warn_on_outdated_bundler warning wb_protected wday win32_last_error= win32_last_socket_error= world_readable?
      world_writable? writable? writable_real? write write_nonblock year yield yield_value zero? zone
    ].to_set.freeze #: Set[String]

    # Whether Ruby may call a method of the name with no text that says so.
    # A writer and an operator run from places that are no call of the name.
    # @rbs name: String
    def self.may_call?(name) = NAMES.include?(name) || !name.match?(/\A[[:alpha:]_][[:alnum:]_]*[?!]?\z/) #: bool
  end
end
