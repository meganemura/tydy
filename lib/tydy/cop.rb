# frozen_string_literal: true
# rbs_inline: enabled

require "fileutils"
require "tmpdir"

module Tydy
  # Type-aware screening and checked rewriting for RuboCop rules whose
  # syntactic autocorrection is unsafe without receiver types, resolved
  # declarations, and post-edit verification. Never depends on the rubocop gem.
  class Cop
    # @rbs @calls: Calls
    # @rbs @source: Source
    # @rbs @hierarchy: Hierarchy
    # @rbs @cop: String
    # @rbs @target_path: String?
    # @rbs @target_line: Integer?
    # @rbs @checker: Array[String]?
    # @rbs @checked: Array[String]

    Candidate = Data.define(:path, :line, :from, :to, :replacement, :before, :after,
      :before_decl, :after_decl, :before_type, :after_type, :assumptions)
    Rejection = Data.define(:path, :line, :reason, :fix)

    SUPPORTED = %w[Style/ArrayFirstLast Style/NumericPredicate Performance/Count Style/HashEachMethods].freeze #: Array[String]
    NUMERIC_PREDICATES = { :> => "positive?", :< => "negative?", :== => "zero?" }.freeze #: Hash[Symbol, String]

    attr_reader :candidates #: Array[Candidate]
    attr_reader :rejections #: Array[Rejection]
    attr_reader :syntax_count #: Integer

    # @rbs calls: Calls
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs cop: String
    # @rbs at: String?
    # @rbs checker: Array[String]?
    def initialize(calls, source, hierarchy, cop:, at: nil, checker: nil) #: void
      raise ArgumentError, "unsupported cop #{cop}; expected one of: #{SUPPORTED.join(', ')}" unless SUPPORTED.include?(cop)
      @calls = calls
      @source = source
      @hierarchy = hierarchy
      @cop = cop
      @target_path, @target_line = parse_location(at)
      @checker = checker
      @checked = calls.ruby_paths - calls.untyped_paths
      @candidates = []
      @rejections = []
      @syntax_count = 0
      plan
    end

    def ok? #: bool
      !candidates.empty?
    end

    # Apply all verified candidates to disk, re-run the type checker on the
    # updated project, and restore original file contents if any check fails.
    # Returns nil on success or a failure reason string after rolling back.
    # @rbs root: String
    # @rbs checker: Array[String]
    def write(root, checker) #: String?
      return "no verified candidates to write" if candidates.empty?
      backups = {} #: Hash[String, String]
      candidates.group_by(&:path).each do |path, list|
        full = File.join(root, path)
        original = File.binread(full)
        backups[full] = original
        out = original.dup
        list.sort_by(&:from).reverse_each do |cand|
          out[cand.from...cand.to] = cand.replacement.b
        end
        File.binwrite(full, out)
      end

      failure = verify_written(root, checker)
      if failure
        backups.each { |full, original| File.binwrite(full, original) }
        return failure
      end
      nil
    end

    private

    # @rbs root: String
    # @rbs checker: Array[String]
    def verify_written(root, checker) #: String?
      after_calls = Calls.check(root, command: checker)
      if (reason = after_calls.unloaded(@calls))
        return "post-write check failed: #{reason}"
      end
      unless normalized_diagnostics(@calls) == normalized_diagnostics(after_calls)
        return "post-write check changed type diagnostics"
      end
      candidates.each do |cand|
        method_name = cand.after_decl.split("#").last.to_s
        matched = after_calls.named(method_name).find do |c|
          c.path == cand.path && c.line == cand.line && c.kind == "typed" && c.decls == [cand.after_decl]
        end
        return "after write #{cand.path}:#{cand.line} did not resolve to #{cand.after_decl}" unless matched
        after_ret = matched.data["return_type"].to_s
        unless return_type_compatible?(cand.before_type, after_ret)
          return "after write #{cand.path}:#{cand.line} return type changed from #{cand.before_type} to #{after_ret}"
        end
      end
      nil
    end

    # @rbs at: String?
    def parse_location(at) #: [String?, Integer?]
      return [nil, nil] unless at
      path, line_str = at.rpartition(":").values_at(0, 2)
      raise ArgumentError, "expected FILE:LINE, got #{at}" if path.to_s.empty? || !line_str.to_s.match?(/\A\d+\z/)
      [path.to_s, line_str.to_i]
    end

    def plan #: void
      case @cop
      when "Style/ArrayFirstLast"
        scan_array_first_last
      when "Style/NumericPredicate"
        scan_numeric_predicate
      when "Performance/Count"
        scan_performance_count
      when "Style/HashEachMethods"
        scan_hash_each_methods
      end
      verify_candidates if @checker && !candidates.empty?
    end

    def target_files #: Array[String]
      if (path = @target_path)
        @checked.include?(path) ? [path] : []
      else
        @checked
      end
    end

    # @rbs path: String
    # @rbs line: Integer
    # @rbs reason: String
    # @rbs fix: String?
    def reject_site(path, line, reason, fix = nil) #: void
      @rejections << Rejection.new(path: path, line: line, reason: reason, fix: fix)
    end

    # @rbs klass: String
    # @rbs methods: Array[Symbol]
    def core_altered?(klass, methods) #: String?
      core_name = "::#{klass}"
      @hierarchy.below(core_name).each do |sub|
        overridden = methods.find { |m| @hierarchy.overrides?(sub, m, core_name) }
        return "#{sub} subclasses #{core_name} and overrides #{overridden}" if overridden
      end
      @source.ruby_paths.each do |path|
        @source.each_visit(path) do |visit|
          node = visit.node
          case node
          when Prism::ClassNode
            name = node.constant_path.slice.delete_prefix("::")
            return "#{path}:#{node.location.start_line} reopens #{klass}" if name == klass
          when Prism::CallNode
            if node.receiver.nil? && %i[refine using].include?(node.name)
              return "#{path}:#{node.location.start_line} uses #{node.name}"
            end
          end
        end
      end
      nil
    end

    # @rbs path: String
    # @rbs node: Prism::CallNode
    def call_record(path, node) #: Calls::Call?
      @calls.named(node.name.to_s).find do |c|
        c.path == path && c.line == node.location.start_line &&
          @source.offset(path, c.line, c.column) == node.location.start_offset
      end
    end

    def scan_array_first_last #: void
      altered = core_altered?("Array", %i[[] first last])
      target_files.each do |path|
        text = @source.text(path)
        @source.each_visit(path) do |visit|
          node = visit.node
          next unless node.is_a?(Prism::CallNode) && node.name == :[]
          next if node.receiver.nil? || node.safe_navigation? || node.block
          next unless node.location.start_line == node.location.end_line
          next if @target_line && node.location.start_line != @target_line
          args = Array(node.arguments&.arguments)
          next unless args.size == 1
          arg_slice = args.fetch(0).slice
          next unless arg_slice == "0" || arg_slice == "-1"
          next unless node.opening_loc && node.closing_loc

          @syntax_count += 1
          line = node.location.start_line
          if altered
            reject_site(path, line, "Array may be altered (#{altered})", "keep [] or remove the Array subclass/refinement")
            next
          end
          call = call_record(path, node)
          unless call && call.kind == "typed"
            reject_site(path, line, "the receiver type of [] is unknown or untyped", "add an Array[T] type annotation")
            next
          end
          recv_type = call.receiver_type.to_s
          ret_type = call.data["return_type"].to_s
          if recv_type.start_with?("[")
            reject_site(path, line, "receiver #{recv_type} is a tuple, not a homogeneous Array")
            next
          end
          unless call.decls == ["::Array#[]"]
            reject_site(path, line, "[] resolves to #{call.decls.join(', ')}, not ::Array#[]")
            next
          end
          if recv_type.include?("untyped") || ret_type.empty? || ret_type.include?("untyped")
            reject_site(path, line, "element type is untyped (#{recv_type} -> #{ret_type})", "replace untyped with a concrete element type")
            next
          end

          replacement = arg_slice == "0" ? ".first" : ".last"
          after_decl = arg_slice == "0" ? "::Array#first" : "::Array#last"
          open_loc = node.opening_loc
          close_loc = node.closing_loc
          next unless open_loc && close_loc
          before = text.byteslice(node.location.start_offset, node.location.length).to_s.dup.force_encoding(Encoding::UTF_8)
          unless before.valid_encoding?
            reject_site(path, line, "the expression is not valid UTF-8")
            next
          end
          recv_text = text.byteslice(node.location.start_offset, open_loc.start_offset - node.location.start_offset).to_s.dup.force_encoding(Encoding::UTF_8)
          @candidates << Candidate.new(
            path: path,
            line: line,
            from: open_loc.start_offset,
            to: close_loc.end_offset,
            replacement: replacement,
            before: before,
            after: "#{recv_text}#{replacement}",
            before_decl: "::Array#[]",
            after_decl: after_decl,
            before_type: ret_type,
            after_type: ret_type,
            assumptions: [
              "runtime receiver is an Array whose #{replacement.delete_prefix('.')} is not overridden by a subclass",
              "empty Array returns nil for both [] and #{replacement.delete_prefix('.')} (RBS may omit nil)"
            ]
          )
        end
      end
    end

    def scan_numeric_predicate #: void
      altered = core_altered?("Integer", %i[== < > zero? negative? positive?])
      target_files.each do |path|
        text = @source.text(path)
        @source.each_visit(path) do |visit|
          node = visit.node
          next unless node.is_a?(Prism::CallNode) && NUMERIC_PREDICATES.key?(node.name)
          next if node.receiver.nil? || node.safe_navigation? || node.block
          next unless node.location.start_line == node.location.end_line
          next if @target_line && node.location.start_line != @target_line
          args = Array(node.arguments&.arguments)
          next unless args.size == 1
          arg = args.fetch(0)
          next unless arg.is_a?(Prism::IntegerNode) && arg.slice == "0" && arg.value == 0

          @syntax_count += 1
          line = node.location.start_line
          if altered
            reject_site(path, line, "Integer may be altered (#{altered})", "keep the comparison or remove the Integer alteration")
            next
          end
          call = call_record(path, node)
          unless call && call.kind == "typed"
            reject_site(path, line, "the receiver type of #{node.name} is unknown or untyped", "add an Integer type annotation")
            next
          end
          recv_type = call.receiver_type.to_s
          unless recv_type == "::Integer" || recv_type == "Integer"
            reject_site(path, line, "receiver type #{recv_type} is not ::Integer")
            next
          end
          expected_decl = "::Integer##{node.name}"
          unless call.decls == [expected_decl]
            reject_site(path, line, "#{node.name} resolves to #{call.decls.join(', ')}, not #{expected_decl}")
            next
          end

          recv = node.receiver
          next unless recv
          before = text.byteslice(node.location.start_offset, node.location.length).to_s.dup.force_encoding(Encoding::UTF_8)
          recv_text = text.byteslice(recv.location.start_offset, recv.location.length).to_s.dup.force_encoding(Encoding::UTF_8)
          unless before.valid_encoding? && recv_text.valid_encoding?
            reject_site(path, line, "the expression is not valid UTF-8")
            next
          end
          predicate = NUMERIC_PREDICATES.fetch(node.name)
          after = "#{receiver_for_method_call(recv, recv_text)}.#{predicate}"
          unless Prism.parse(after).success?
            reject_site(path, line, "rewritten expression #{after} did not parse cleanly")
            next
          end
          @candidates << Candidate.new(
            path: path,
            line: line,
            from: node.location.start_offset,
            to: node.location.end_offset,
            replacement: after,
            before: before,
            after: after,
            before_decl: expected_decl,
            after_decl: "::Integer##{predicate}",
            before_type: call.data["return_type"].to_s,
            after_type: "bool",
            assumptions: [
              "runtime receiver is an Integer whose #{predicate} is not redefined"
            ]
          )
        end
      end
    end

    # Wrap non-atomic receivers (such as `-n` or `a + b`) in parentheses
    # before appending `.positive?` so operator precedence stays identical.
    # @rbs node: Prism::Node
    # @rbs text: String
    def receiver_for_method_call(node, text) #: String
      case node
      when Prism::LocalVariableReadNode, Prism::InstanceVariableReadNode,
           Prism::ClassVariableReadNode, Prism::GlobalVariableReadNode,
           Prism::ConstantReadNode, Prism::ConstantPathNode,
           Prism::SelfNode, Prism::ParenthesesNode
        text
      when Prism::CallNode
        if node.name.to_s.match?(/\A[a-z_][A-Za-z0-9_]*[?!]?\z/) && (node.arguments.nil? || !node.opening_loc.nil?)
          text
        else
          "(#{text})"
        end
      else
        "(#{text})"
      end
    end

    def scan_performance_count #: void
      altered = core_altered?("Array", %i[select count])
      target_files.each do |path|
        text = @source.text(path)
        @source.each_visit(path) do |visit|
          node = visit.node
          next unless node.is_a?(Prism::CallNode) && node.name == :count
          next if node.arguments || node.block || node.safe_navigation?
          recv = node.receiver
          next unless recv.is_a?(Prism::CallNode) && recv.name == :select
          next if recv.receiver.nil? || recv.arguments || recv.safe_navigation? || recv.block.nil?
          next if @target_line && node.location.start_line != @target_line && recv.location.start_line != @target_line

          @syntax_count += 1
          line = recv.location.start_line
          if altered
            reject_site(path, line, "Array may be altered (#{altered})", "keep select.count or remove the Array alteration")
            next
          end
          blk = recv.block
          unless blk.is_a?(Prism::BlockNode)
            reject_site(path, line, "select uses a & block argument instead of a literal block")
            next
          end
          if has_control_flow?(blk.body)
            reject_site(path, line, "the select block uses break, next, redo, or return, which changes select.count vs count")
            next
          end
          select_call = call_record(path, recv)
          count_call = call_record(path, node)
          unless select_call && select_call.kind == "typed" && count_call && count_call.kind == "typed"
            reject_site(path, line, "select or count receiver type is unknown or untyped")
            next
          end
          unless select_call.decls == ["::Array#select"] && count_call.decls == ["::Array#count"]
            reject_site(path, line, "chain resolves to #{select_call.decls.join(', ')} -> #{count_call.decls.join(', ')}, not ::Array#select -> ::Array#count")
            next
          end
          if select_call.receiver_type.to_s.include?("untyped")
            reject_site(path, line, "receiver element type is untyped (#{select_call.receiver_type})")
            next
          end

          select_msg = recv.message_loc
          next unless select_msg
          before = text.byteslice(node.location.start_offset, node.location.length).to_s.dup.force_encoding(Encoding::UTF_8)
          tail = text.byteslice(select_msg.end_offset, blk.location.end_offset - select_msg.end_offset).to_s.dup.force_encoding(Encoding::UTF_8)
          prefix = text.byteslice(node.location.start_offset, select_msg.start_offset - node.location.start_offset).to_s.dup.force_encoding(Encoding::UTF_8)
          unless before.valid_encoding? && tail.valid_encoding? && prefix.valid_encoding?
            reject_site(path, line, "the expression is not valid UTF-8")
            next
          end
          replacement = "count#{tail}"
          @candidates << Candidate.new(
            path: path,
            line: line,
            from: select_msg.start_offset,
            to: node.location.end_offset,
            replacement: replacement,
            before: before,
            after: "#{prefix}#{replacement}",
            before_decl: "::Array#select -> ::Array#count",
            after_decl: "::Array#count",
            before_type: count_call.data["return_type"].to_s,
            after_type: "::Integer",
            assumptions: [
              "runtime receiver is an Array whose select/count is not overridden by a subclass",
              "the predicate block does not mutate the receiver Array"
            ]
          )
        end
      end
    end

    # @rbs node: Prism::Node?
    def has_control_flow?(node) #: bool
      return false unless node
      case node
      when Prism::BreakNode, Prism::RedoNode, Prism::NextNode, Prism::ReturnNode
        true
      when Prism::DefNode, Prism::LambdaNode, Prism::ClassNode, Prism::ModuleNode
        false
      else
        node.compact_child_nodes.any? { has_control_flow?(_1) }
      end
    end

    def scan_hash_each_methods #: void
      altered = core_altered?("Hash", %i[each each_key each_value])
      target_files.each do |path|
        text = @source.text(path)
        @source.each_visit(path) do |visit|
          node = visit.node
          next unless node.is_a?(Prism::CallNode) && node.name == :each
          next if node.receiver.nil? || node.arguments || node.safe_navigation?
          next if @target_line && node.location.start_line != @target_line
          blk = node.block
          next unless blk.is_a?(Prism::BlockNode)

          recv = node.receiver
          if recv.is_a?(Prism::CallNode) && %i[keys values].include?(recv.name) && recv.arguments.nil? && recv.block.nil?
            @syntax_count += 1
            alt = recv.name == :keys ? "each_key" : "each_value"
            reject_site(path, node.location.start_line,
              "#{recv.name}.each snapshots an Array and returns that Array, whereas #{alt} returns the Hash and forbids mutation during iteration")
            next
          end

          bp = blk.parameters
          next unless bp.is_a?(Prism::BlockParametersNode) && bp.locals.empty?
          params = bp.parameters
          next unless params.is_a?(Prism::ParametersNode)
          next unless params.requireds.size == 2 &&
            params.optionals.empty? && params.rest.nil? && params.posts.empty? &&
            params.keywords.empty? && params.keyword_rest.nil? && params.block.nil?
          k_param = params.requireds.fetch(0)
          v_param = params.requireds.fetch(1)
          next unless k_param.is_a?(Prism::RequiredParameterNode) && v_param.is_a?(Prism::RequiredParameterNode)

          k_used = block_uses_local?(blk.body, k_param.name)
          v_used = block_uses_local?(blk.body, v_param.name)
          next if k_used && v_used

          @syntax_count += 1
          line = node.location.start_line
          if altered
            reject_site(path, line, "Hash may be altered (#{altered})", "keep each or remove the Hash alteration")
            next
          end
          if block_observes_binding?(blk.body)
            reject_site(path, line, "the block observes local bindings dynamically")
            next
          end
          unless k_used || v_used
            reject_site(path, line, "neither key nor value is used; choose each_key or each_value explicitly")
            next
          end
          call = call_record(path, node)
          unless call && call.kind == "typed"
            reject_site(path, line, "the receiver type of each is unknown or untyped")
            next
          end
          unless call.decls == ["::Hash#each"]
            reject_site(path, line, "each resolves to #{call.decls.join(', ')}, not ::Hash#each")
            next
          end
          if call.receiver_type.to_s.include?("untyped")
            reject_site(path, line, "Hash key/value type contains untyped (#{call.receiver_type})")
            next
          end

          msg = node.message_loc
          next unless msg
          new_method = k_used ? "each_key" : "each_value"
          kept = k_used ? k_param.name : v_param.name
          between = text.byteslice(msg.end_offset, bp.location.start_offset - msg.end_offset).to_s.dup.force_encoding(Encoding::UTF_8)
          before = text.byteslice(node.location.start_offset, bp.location.end_offset - node.location.start_offset).to_s.dup.force_encoding(Encoding::UTF_8)
          prefix = text.byteslice(node.location.start_offset, msg.start_offset - node.location.start_offset).to_s.dup.force_encoding(Encoding::UTF_8)
          unless between.valid_encoding? && before.valid_encoding? && prefix.valid_encoding?
            reject_site(path, line, "the expression is not valid UTF-8")
            next
          end
          replacement = "#{new_method}#{between}|#{kept}|"
          @candidates << Candidate.new(
            path: path,
            line: line,
            from: msg.start_offset,
            to: bp.location.end_offset,
            replacement: replacement,
            before: before,
            after: "#{prefix}#{replacement}",
            before_decl: "::Hash#each",
            after_decl: "::Hash##{new_method}",
            before_type: call.data["return_type"].to_s,
            after_type: call.data["return_type"].to_s,
            assumptions: [
              "runtime receiver is a Hash whose #{new_method} is not overridden by a subclass"
            ]
          )
        end
      end
    end

    # @rbs node: Prism::Node?
    # @rbs name: Symbol
    def block_uses_local?(node, name) #: bool
      return false unless node
      case node
      when Prism::LocalVariableReadNode, Prism::LocalVariableWriteNode,
           Prism::LocalVariableOperatorWriteNode, Prism::LocalVariableOrWriteNode,
           Prism::LocalVariableAndWriteNode, Prism::LocalVariableTargetNode
        return true if node.name == name
      when Prism::DefNode, Prism::ClassNode, Prism::ModuleNode
        return false
      end
      node.compact_child_nodes.any? { block_uses_local?(_1, name) }
    end

    # @rbs node: Prism::Node?
    def block_observes_binding?(node) #: bool
      return false unless node
      case node
      when Prism::CallNode
        return true if node.receiver.nil? && %i[binding local_variables].include?(node.name)
      when Prism::DefNode, Prism::ClassNode, Prism::ModuleNode
        return false
      end
      node.compact_child_nodes.any? { block_observes_binding?(_1) }
    end

    def verify_candidates #: void
      checker = @checker or return
      verified = [] #: Array[Candidate]
      @candidates.group_by(&:path).each do |path, list|
        # Reject overlapping byte ranges on the same file conservatively.
        sorted = list.sort_by(&:from)
        non_overlapping = [] #: Array[Candidate]
        last_to = -1
        sorted.each do |cand|
          if cand.from < last_to
            reject_site(cand.path, cand.line, "candidate overlaps another edit on the same line")
          else
            non_overlapping << cand
            last_to = cand.to
          end
        end
        next if non_overlapping.empty?

        trial_verify_file(path, non_overlapping, checker, verified)
      end
      @candidates = verified
    end

    # Apply one file's candidates in an isolated temporary copy and verify
    # that every rewritten call resolves to its expected declaration and
    # return type without introducing any new diagnostics or untyped files.
    # @rbs path: String
    # @rbs list: Array[Candidate]
    # @rbs checker: Array[String]
    # @rbs verified: Array[Candidate]
    def trial_verify_file(path, list, checker, verified) #: void
      Dir.mktmpdir("tydy-cop") do |tmp|
        copy_project(@source.root, tmp)
        full = File.join(tmp, path)
        out = File.binread(full)
        list.reverse_each do |cand|
          out[cand.from...cand.to] = cand.replacement.b
        end
        File.binwrite(full, out)

        after_calls = Calls.check(tmp, command: checker)
        if (reason = after_calls.unloaded(@calls))
          list.each { reject_site(_1.path, _1.line, "trial check failed: #{reason}") }
          return
        end

        before_diags = normalized_diagnostics(@calls)
        after_diags = normalized_diagnostics(after_calls)
        unless before_diags == after_diags
          list.each { reject_site(_1.path, _1.line, "trial check changed type diagnostics") }
          return
        end

        list.each do |cand|
          method_name = cand.after_decl.split("#").last.to_s
          matched = after_calls.named(method_name).find do |c|
            c.path == cand.path && c.line == cand.line && c.kind == "typed" && c.decls == [cand.after_decl]
          end
          unless matched
            reject_site(cand.path, cand.line, "after replacement the call did not resolve to #{cand.after_decl}")
            next
          end
          after_ret = matched.data["return_type"].to_s
          unless return_type_compatible?(cand.before_type, after_ret)
            reject_site(cand.path, cand.line, "return type changed from #{cand.before_type} to #{after_ret}")
            next
          end
          verified << cand.with(after_type: after_ret)
        end
      end
    end

    # Array#first/last returns `T?` in RBS whereas Array#[] returns `T`.
    # When post-edit diagnostics are unchanged, downstream code already
    # tolerates the explicit nilability.
    # @rbs before_type: String
    # @rbs after_type: String
    def return_type_compatible?(before_type, after_type) #: bool
      b = @calls.normalize_type_vars(before_type)
      a = @calls.normalize_type_vars(after_type)
      return true if a == b
      if @cop == "Style/ArrayFirstLast"
        return a == "#{b}?" || a == "(#{b} | nil)" || a == "(nil | #{b})"
      end
      if @cop == "Style/NumericPredicate"
        return a == "bool" && (b == "bool" || b.start_with?("<% Steep::AST::Types::Logic::"))
      end
      false
    end

    # @rbs calls: Calls
    def normalized_diagnostics(calls) #: Hash[String, Integer]
      calls.diagnostics.map do |path, d|
        @calls.normalize_type_vars([path, d.dig("start", "line").to_i, d["code"], d["message"]].to_s)
      end.tally
    end

    # @rbs src: String
    # @rbs dst: String
    def copy_project(src, dst) #: void
      Dir.children(src).each do |entry|
        next if %w[.git tmp node_modules].include?(entry)
        FileUtils.cp_r(File.join(src, entry), File.join(dst, entry))
      end
    end
  end
end
