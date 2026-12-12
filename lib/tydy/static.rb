# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # An instance method that reads nothing of its object, turned into a
  # method of its class: `def x` becomes `def self.x`, every call `r.x(a)`
  # becomes `Owner.x(a)`, and the signature becomes `def self.x`. The body
  # must not read self: no instance variable, no `self`, no `super`, and no
  # call without a receiver but a Kernel one the class answers too. A
  # receiver that goes away must be a variable or a constant, so dropping it
  # drops nothing the program does.
  class Static < Move
    # @rbs rename: Rename
    # @rbs calls: Calls
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    def initialize(rename, calls, source, hierarchy) #: void
      super(rename, calls, source, hierarchy, param: "")
    end

    # The method after the change, as RBS names it.
    def moved #: String
      "#{target.owner}.#{target.name}"
    end

    private

    def plan #: void
      @to = target.owner
      return refuse("", 0, "static takes an instance method") unless target.kind == :instance
      if @rename.family.size > 1
        return refuse("", 0, "#{@rename.family.join(', ')} are one method: an override would stay an instance method", "change a method that nothing overrides")
      end
      @rename.edits.reject { %w[def call signature].include?(_1.why) }.each do
        refuse(_1.path, line_of(_1), "the name is also a #{_1.why}, which this change does not carry")
      end
      return refuse("", 0, "#{target} is private or protected, and an instance method cannot call a private class method", "change a public method") if @hierarchy.private?(target, [target.owner])
      if @hierarchy.answers?(target.owner, :singleton, target.name)
        return refuse("", 0, "#{moved} already exists")
      end
      return unless find_def && body_reads_no_self
      plan_static_def
      plan_static_calls
      plan_static_signature
    end

    def body_reads_no_self #: bool
      definition = @def or return false
      ok = true
      walk_all(definition.body, 0) do |n, _, _|
        at = n.location.start_line
        case n
        when Prism::SelfNode, Prism::InstanceVariableReadNode, Prism::InstanceVariableWriteNode,
             Prism::InstanceVariableOrWriteNode, Prism::InstanceVariableAndWriteNode, Prism::InstanceVariableOperatorWriteNode,
             Prism::SuperNode, Prism::ForwardingSuperNode
          ok = !!refuse(@def_path, at, "the body reads its object (#{n.slice.split.first})", "pass what it needs as an argument, or change it by hand")
        when Prism::CallNode
          if n.receiver.nil? && !@hierarchy.kernel_method?(target.owner, n.name.to_s) && n.name.to_s != target.name
            ok = !!refuse(@def_path, at, "the body calls #{n.name} on its object", "pass what it needs as an argument, or change it by hand")
          end
        end
      end
      if definition.receiver
        ok = !!refuse(@def_path, definition.location.start_line, "the def has a receiver already")
      end
      ok
    end

    def plan_static_def #: void
      definition = @def or return
      at = definition.name_loc.start_offset
      edit(@def_path, at, at, "self.", "def")
    end

    # A call without a receiver runs in an instance method of the class,
    # so it reaches the class through its constant as any other call does.
    def plan_static_calls #: void
      owner = short(target.owner)
      @rename.edits.select { _1.why == "call" }.each do |found|
        call = call_at(found) or next refuse(found.path, line_of(found), "the call is not a plain call")
        line = call.location.start_line
        next refuse(found.path, line, "&. skips the call when the receiver is nil") if call.safe_navigation?
        receiver = call.receiver
        if receiver && PLAIN.none? { receiver.is_a?(_1) }
          next refuse(found.path, line, "the receiver goes away, and it is not a variable or a constant, so it may do something", "set it to a local variable first")
        end
        from = receiver ? receiver.location.start_offset : found.from
        edit(found.path, from, found.from, "#{owner}.", "call")
        @call_count += 1
      end
    end

    def plan_static_signature #: void
      signatures = @rename.edits.select { _1.why == "signature" }
      return refuse("", 0, "#{target} has #{signatures.size} signature lines") unless signatures.size == 1
      found = signatures.fetch(0)
      edit(found.path, found.from, found.from, "self.", "signature")
    end
  end
end
