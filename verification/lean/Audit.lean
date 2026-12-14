import Lean.Util.CollectAxioms
import Lean.Elab.Command
import Main
import Shop
import ForwardShop
import EffectShop
import RaiseShop
import ArgumentOrder
import SplitShop
import GuardShop
import Catalog
import PriceTag
import LineOf
import LocalDispatch
import CliDispatch
import CliDiff
import CliSelector
import CliConstructor
import CliStartup
import CliPrefix
import SafeNavigation
import Modifier
import IndexReceiver
import BlockLocal
import EarlySymbol
import DiagnosticRange
import SignatureBytes
import InlineComment
import ReaderMetadata
import ConstantMetadata
import DeleteClass
import ImportSites
import RenameSites
import ParameterSites
import DeclarationOwner
import AliasCapture
import TypeVariable
import InlineBound
import ConstructorBound
import Continuation
import InlineImports
import AliasUnion
import AliasTuple
import TypeArguments
import SymbolProc
import Allocation
import ConstantParent
import LiteralSharing
import ConstantMove
import ConstantLocation
import ConstantLocationShop
import ConstantOrder
import EnsureCleanup
import ConstantObserver
import MixinSuper
import ByteLineTransport
import MismatchRange
import HierarchyMove
import MismatchShift
import MismatchGap
import SiblingLine
import RescueElse
import ReturnExchange
import CopRewrite
import ExtractUseMethod
import MethodRelocation
import ParameterEdits
import SignatureControlEdits

open Lean

-- Check private definitions as well as the concrete certificate theorems.
-- An unfinished proof introduces sorryAx even when it is never used.
run_cmd do
  let env ← getEnv
  let allowed := #[``propext, ``Classical.choice, ``Quot.sound]
  for claim in #[``Rename.probes_preserved, ``Rename.checkEdits_preserves_probes,
                 ``Rename.checkCoverage_preserves_body, ``Rename.checkReturns_preserves,
                 ``Rename.Shop.probes_clear, ``Rename.Shop.preserves, ``Rename.Forward.preserves, ``Rename.ForwardShop.preserves,
                 ``Rename.Effects.preserves, ``Rename.Effects.first_raises, ``Rename.EffectShop.preserves,
                 ``Rename.RaiseShop.sample, ``Rename.RaiseShop.preserves,
                 ``ArgumentOrder.read_swap_iff, ``ArgumentOrder.captured_read,
                 ``ArgumentOrder.block_read_iff, ``ArgumentOrder.block_write_iff,
                 ``ArgumentOrder.swap_iff, ``ArgumentOrder.swap_fixed, ``ArgumentOrder.drop_fixed,
                 ``ArgumentOrder.reorder, ``ArgumentOrder.reorder_and_drop_exception,
                 ``ArgumentOrder.inline_twice, ``ArgumentOrder.supplied_iff, ``ArgumentOrder.lost_keyword,
                 ``SplitLocal.validated, ``SplitLocal.branch_success, ``SplitLocal.branch_error,
                 ``SplitLocal.eval_pair, ``SplitLocal.eval_error, ``SplitLocal.perform_success,
                 ``SplitLocal.perform_error, ``SplitShop.preserves, ``GuardShop.preserves,
                 ``Catalog.accepted, ``Catalog.preserves, ``InlineLocal.eval_append, ``InlineLocal.inline_eq,
                 ``InlineLocal.validated, ``InlineProof.accepted, ``InlineProof.preserves,
                 ``Receiver.receiver_error, ``Receiver.argument_error, ``Receiver.later_error,
                 ``Receiver.NameUse.preserves_iff, ``Receiver.NameUse.skipped_error, ``Receiver.Defined.saved_iff,
                 ``Receiver.Defined.forced_call, ``Receiver.Defined.immediate_return,
                 ``Receiver.Defined.observed_eq_iff, ``Receiver.Defined.constant_ne,
                 ``Receiver.Defined.assigned_nil, ``Receiver.Defined.reader_iff,
                 ``Receiver.Defined.introduced_iff, ``Receiver.Defined.probes_iff,
                 ``Receiver.Reflection.preserved_iff, ``Receiver.Reflection.dispatch_iff,
                 ``LocalDispatch.origins_iff, ``LocalDispatch.unknown_iff, ``LocalDispatch.changed_iff, ``LocalDispatch.preserved_iff,
                 ``LocalDispatch.project_eq, ``LocalDispatch.copy_preserves,
                 ``CliDispatch.compatible_iff, ``CliDispatch.check_iff, ``CliDispatch.dispatch,
                 ``CliDiff.forwarded, ``CliDiff.keywords_accepted, ``CliDiff.resolved,
                 ``CliSelector.inline, ``CliSelector.roundtrip,
                 ``CliConstructor.criterion, ``CliConstructor.preserves,
                 ``CliStartup.sources, ``CliStartup.initial, ``CliStartup.remaining,
                 ``CliPrefix.receiver_iff, ``CliPrefix.criterion_iff,
                 ``SafeNavigation.argument_iff, ``SafeNavigation.order_iff, ``SafeNavigation.receiver_once,
                 ``Modifier.predicate_once, ``Modifier.skipped_raise, ``Modifier.in_body, ``Modifier.hoist_iff,
                 ``IndexReceiver.preserves, ``IndexReceiver.hit, ``IndexReceiver.miss,
                 ``BlockLocal.check_iff, ``BlockLocal.changed,
                 ``EarlySymbol.order, ``EarlySymbol.preserves,
                 ``DiagnosticRange.distinct, ``DiagnosticRange.location_iff, ``DiagnosticRange.unchanged,
                 ``SignatureBytes.encode, ``SignatureBytes.split, ``SignatureBytes.splice, ``SignatureBytes.move, ``SignatureBytes.write_exact, ``SignatureBytes.Layout.write_stable,
                 ``InlineComment.check_iff, ``InlineComment.protects,
                 ``ReaderMetadata.selected_others, ``ReaderMetadata.unchanged, ``ReaderMetadata.pending_iff,
                 ``ConstantMetadata.unchanged, ``ConstantMetadata.transferred, ``ConstantMetadata.removed,
                 ``DeleteClass.duplicate, ``DeleteClass.merged, ``DeleteClass.remaining,
                 ``ImportSites.check_iff, ``ImportSites.unreferenced,
                 ``ImportSites.renamed_sites, ``ImportSites.no_capture, ``ImportSites.selected_retarget,
                 ``ParameterSites.check_iff,
                 ``DeclarationOwner.resolved, ``DeclarationOwner.rename_at, ``DeclarationOwner.checked,
                 ``AliasCapture.capture_iff, ``AliasCapture.qualified,
                 ``TypeVariable.bare_iff, ``TypeVariable.protect, ``TypeVariable.replay,
                 ``InlineBound.preserves,
                 ``ConstructorBound.same_iff,
                 ``Continuation.splice_alias,
                 ``InlineImports.preserves, ``InlineImports.agreement, ``AliasUnion.preserves, ``AliasTuple.preserves,
                 ``TypeArguments.preserves, ``SymbolProc.send_iff, ``SymbolProc.run_agrees,
                 ``SymbolProc.alias_visibility_retained,
                 ``Receiver.send_skipped, ``Receiver.validated, ``LineOf.preserves,
                 ``Allocation.shared_value, ``Allocation.duplicated_value,
                 ``Allocation.mutation_lost, ``Allocation.append_argument, ``Allocation.identity,
                 ``ConstantParent.repeated_iff, ``ConstantParent.duplicate_parent, ``ConstantParent.reorder_parent,
                 ``ConstantParent.static_controls, ``ConstantParent.immediate,
                 ``LiteralSharing.inline_iff, ``LiteralSharing.extract_iff, ``LiteralSharing.argument_iff,
                 ``LiteralSharing.body_iff,
                 ``ConstantMove.validated, ``ConstantMove.one_read_iff,
                 ``ConstantMove.load_success, ``ConstantMove.move_load_iff,
                 ``ConstantLocation.preserved, ``ConstantLocation.wrong_choice, ``ConstantLocation.missing,
                 ``ConstantLocation.moved, ``ConstantLocation.inherited_step, ``ConstantLocation.receiver_direct,
                 ``ConstantLocation.skip_absent_prefix,
                 ``ConstantLocation.other_file_preserves_position,
                 ``ConstantLocation.lexical_shadow_diverges, ``ConstantLocation.other_file_preserves_position,
                 ``ConstantOrder.prepend_splits, ``ConstantOrder.include_agrees,
                 ``ConstantOrder.conflating_prepend, ``ConstantOrder.include_kept,
                 ``ConstantLocationShop.accepted, ``ConstantLocationShop.preserves, ``ConstantLocationShop.no_observation,
                 ``ConstantLocationShop.receiver_own_accepted, ``ConstantLocationShop.receiver_own_preserves,
                 ``ConstantLocationShop.cross_file_accepted, ``ConstantLocationShop.cross_file_preserves,
                 ``ConstantLocationShop.two_step_accepted, ``ConstantLocationShop.two_step_preserves,
                 ``EnsureCleanup.preserved, ``EnsureCleanup.missing_rejected,
                 ``EnsureCleanup.fabricated_rejected, ``EnsureCleanup.before_raise_skips_ensure,
                 ``EnsureCleanup.ensure_replaces_with_cause, ``EnsureCleanup.ensure_preserves_pending,
                 ``EnsureCleanup.move_before_into_ensure_changes_cause,
                 ``EnsureCleanup.swap_ensure_order_changes_log,
                 ``EnsureCleanup.same_steps_preserved,
                 ``ConstantObserver.preserved, ``ConstantObserver.missing_rejected,
                 ``ConstantObserver.fabricated_rejected,
                 ``ConstantObserver.move_changes_source_location,
                 ``ConstantObserver.inline_changes_source_location,
                 ``ConstantObserver.move_changes_defined,
                 ``ConstantObserver.inline_changes_defined_to_literal,
                 ``ConstantObserver.read_preserved_by_move,
                 ``ConstantObserver.read_preserved_by_inline,
                 ``ReturnExchange.exchange_moves, ``ReturnExchange.follows_string, ``ReturnExchange.follows_symbol,
                 ``ReturnExchange.swapped_print, ``ReturnExchange.extract_keeps,
                 ``ReturnExchange.exchange_keeps_runtime, ``ReturnExchange.exchange_moves_print,
                 ``MixinSuper.rename_preserves_chain, ``MixinSuper.prepend_before_self,
                 ``MixinSuper.include_between_self_and_parent,
                 ``MixinSuper.prepend_shadow_breaks_dispatch,
                 ``MixinSuper.include_shadow_breaks_super,
                 ``MixinSuper.omitted_mixin_breaks_super,
                 ``MixinSuper.preserved, ``MixinSuper.missing_rejected,
                 ``MixinSuper.wrong_owner_rejected,
                 ``MixinSuper.later_include_precedes, ``MixinSuper.later_prepend_precedes,
                 ``MixinSuper.no_superclass_method, ``MixinSuper.two_include_value,
                 ``MixinSuper.two_prepend_value,
                 ``ByteLineTransport.preserved, ``ByteLineTransport.prefix_preserves_line,
                 ``ByteLineTransport.stale_offset_rejected, ``ByteLineTransport.missing_line_rejected,
                 ``ByteLineTransport.line_mismatch_rejected, ``ByteLineTransport.bare_lf_rejected,
                 ``ByteLineTransport.non_lf_no_line_advance,
                 ``MismatchRange.definition_is_not_call, ``MismatchRange.reading_definition_as_call,
                 ``MismatchRange.distinct_place, ``MismatchRange.role_first,
                 ``HierarchyMove.preserved, ``HierarchyMove.missing_rejected,
                 ``HierarchyMove.fabricated_rejected,
                 ``HierarchyMove.pull_up_preserves_subclass,
                 ``HierarchyMove.push_down_preserves_subclass,
                 ``HierarchyMove.pull_up_super_breaks,
                 ``HierarchyMove.pull_up_missing_helper_breaks_base,
                 ``HierarchyMove.push_down_breaks_base_caller,
                 ``MismatchShift.one_step, ``MismatchShift.string_shifts, ``MismatchShift.symbol_shifts,
                 ``MismatchShift.stale_string, ``MismatchShift.columns_stay, ``MismatchShift.line_moves,
                 ``MismatchGap.diagnostic_stays, ``MismatchGap.reading_a_move,
                 ``MismatchGap.moved_line, ``MismatchGap.role_first,
                 ``MismatchGap.call_moves, ``MismatchGap.not_the_call,
                 ``SiblingLine.changed_line, ``SiblingLine.move_shifts, ``SiblingLine.inline_shifts,
                 ``SiblingLine.same_line, ``SiblingLine.move_delta, ``SiblingLine.inline_delta,
                 ``RescueElse.preserved, ``RescueElse.missing_rejected,
                 ``RescueElse.fabricated_rejected, ``RescueElse.normal_runs_else,
                 ``RescueElse.rescued_skips_else_and_binds_error,
                 ``RescueElse.unrescued_propagates,
                 ``RescueElse.moving_raising_setup_into_begin_breaks,
                 ``RescueElse.inlining_across_rescue_changes_dollar_bang,
                 ``CopRewrite.array_zero_eq_first,
                 ``CopRewrite.array_neg_one_eq_last,
                 ``CopRewrite.int_eq_zero_preserved,
                 ``CopRewrite.nil_eq_zero_diverges,
                 ``CopRewrite.select_count_eq_countP,
                 ``CopRewrite.select_count_break_diverges,
                 ``CopRewrite.hash_each_key_preserves_yields,
                 ``CopRewrite.keys_each_return_diverges,
                 ``CopRewrite.preserved,
                 ``CopRewrite.missing_rejected,
                 ``CopRewrite.fabricated_rejected,
                 ``ExtractUseMethod.extract_early_return_flag_preserves,
                 ``ExtractUseMethod.extract_early_return_without_flag_diverges,
                 ``ExtractUseMethod.extract_yield_diverges,
                 ``ExtractUseMethod.use_method_local_preserves,
                 ``ExtractUseMethod.use_method_stateful_diverges,
                 ``ExtractUseMethod.preserved,
                 ``ExtractUseMethod.missing_rejected,
                 ``ExtractUseMethod.fabricated_rejected,
                 ``MethodRelocation.move_pure_preserves,
                 ``MethodRelocation.move_reads_owner_ivar_diverges,
                 ``MethodRelocation.static_pure_preserves,
                 ``MethodRelocation.static_reads_ivar_diverges,
                 ``MethodRelocation.instance_rewritten_preserves,
                 ``MethodRelocation.instance_singleton_caller_diverges,
                 ``MethodRelocation.extract_module_preserves_lookup,
                 ``MethodRelocation.extract_module_shadowed_diverges,
                 ``MethodRelocation.preserved,
                 ``MethodRelocation.missing_rejected,
                 ``MethodRelocation.fabricated_rejected,
                 ``ParameterEdits.delete_unused_preserves,
                 ``ParameterEdits.delete_called_diverges,
                 ``ParameterEdits.add_optional_keyword_preserves,
                 ``ParameterEdits.param_rename_preserves,
                 ``ParameterEdits.param_unrewritten_diverges,
                 ``ParameterEdits.require_keyword_preserves,
                 ``ParameterEdits.require_keyword_omitted_diverges,
                 ``ParameterEdits.omit_default_preserves,
                 ``ParameterEdits.omit_non_default_diverges,
                 ``ParameterEdits.inline_param_preserves,
                 ``ParameterEdits.inline_param_distinct_diverges,
                 ``ParameterEdits.group_data_preserves,
                 ``ParameterEdits.data_keywords_preserves,
                 ``ParameterEdits.preserved,
                 ``ParameterEdits.missing_rejected,
                 ``ParameterEdits.fabricated_rejected,
                 ``SignatureControlEdits.comment_or_rbs_edit_preserves,
                 ``SignatureControlEdits.fill_case_duplicate_does_not_hide,
                 ``SignatureControlEdits.fill_case_complete_when_all_handled,
                 ``SignatureControlEdits.merge_when_identical_preserves,
                 ``SignatureControlEdits.merge_when_distinct_diverges,
                 ``SignatureControlEdits.extract_interface_preserves,
                 ``SignatureControlEdits.unify_overloads_preserves,
                 ``SignatureControlEdits.unify_correlated_returns_diverges,
                 ``SignatureControlEdits.rename_ivar_preserves,
                 ``SignatureControlEdits.rename_ivar_partial_diverges,
                 ``SignatureControlEdits.preserved,
                 ``SignatureControlEdits.missing_rejected,
                 ``SignatureControlEdits.fabricated_rejected] do
    let some (.thmInfo _) := env.find? claim | throwError "Missing theorem {claim}"
  let modules := #[`Rename, `Coverage, `Returns, `Main, `Shop, `Forward, `ForwardShop,
                  `Effects, `EffectShop, `RaiseShop, `ArgumentOrder, `SplitLocal, `SplitShop, `GuardShop, `Catalog,
                  `InlineLocal, `PriceTag, `Receiver, `LocalDispatch, `CliDispatch, `CliDiff, `CliSelector, `CliConstructor, `CliStartup, `CliPrefix, `SafeNavigation, `Modifier, `IndexReceiver, `BlockLocal, `EarlySymbol, `DiagnosticRange, `SignatureBytes, `InlineComment, `ReaderMetadata, `ConstantMetadata, `DeleteClass, `ImportSites, `RenameSites, `ParameterSites, `DeclarationOwner, `AliasCapture, `TypeVariable, `InlineBound, `ConstructorBound, `Continuation, `InlineImports, `AliasUnion, `AliasTuple, `TypeArguments, `SymbolProc, `LineOf, `Allocation, `ConstantParent, `LiteralSharing, `ConstantMove, `ConstantLocation, `ConstantLocationShop, `ConstantOrder, `EnsureCleanup, `ConstantObserver, `ReturnExchange, `MixinSuper, `ByteLineTransport, `MismatchRange, `HierarchyMove, `MismatchShift, `MismatchGap, `SiblingLine, `RescueElse, `CopRewrite, `ExtractUseMethod, `MethodRelocation, `ParameterEdits, `SignatureControlEdits]
  for mod in env.header.moduleNames, data in env.header.moduleData do
    unless modules.contains mod do continue
    for decl in data.constNames do
      let unexpected := (← collectAxioms decl).filter fun a => !allowed.contains a
      unless unexpected.isEmpty do
        logError m!"{mod}: {decl} depends on forbidden axioms {unexpected}"
    logInfo m!"{mod}: audited {data.constNames.size} declarations"
