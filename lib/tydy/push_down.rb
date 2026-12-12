# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # A public method moved from its class to one direct subclass, with its
  # comments and its signature, when the type checker typed every call's
  # receiver as that subclass or below it. The instances of the class and
  # of its other subclasses lose the method, so a call on any of them
  # refuses it, and so does every place a rename refuses. A super in the
  # body starts where it started, since the class no longer has the method.
  class PushDown < PullUp
    # @rbs @calls: Calls
    # @rbs @subclass: String

    # @rbs rename: Rename
    # @rbs calls: Calls
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs subclass: String
    def initialize(rename, calls, source, hierarchy, subclass:) #: void
      @calls = calls
      @subclass = subclass.start_with?("::") ? subclass : "::#{subclass}"
      super(rename, calls, source, hierarchy)
    end

    private

    def staying #: String
      @to
    end

    def super_moves? #: bool
      false
    end

    def plan #: void
      @index = -1
      return refuse("", 0, "push-down takes an instance method") unless target.kind == :instance
      if @rename.family.size > 1
        return refuse("", 0, "#{@rename.family.join(', ')} are one method: it overrides or is overridden", "push down a method that nothing overrides")
      end
      @rename.edits.reject { %w[def call signature].include?(_1.why) }.each do
        refuse(_1.path, line_of(_1), "the name is also a #{_1.why}, which a push-down does not carry")
      end
      return refuse("", 0, "#{target} is private or protected", "push down a public method") if @hierarchy.private?(target, [target.owner])
      return unless find_def && find_subclass && receivers_below? && body_stays?
      plan_def([])
      plan_signatures
    end

    # The subclass, from the RBS: a class of the project whose superclass is
    # the method's class, and that does not declare the method itself.
    def find_subclass #: bool?
      @to = @subclass
      entry = @hierarchy.env.class_decls[RBS::TypeName.parse(@to)]
      decl = entry&.primary_decl
      parent = decl.is_a?(RBS::AST::Declarations::Class) ? decl.super_class&.name.to_s : nil
      return refuse("", 0, "#{@to} is not a subclass of #{target.owner} in the RBS") unless parent == target.owner
      return refuse("", 0, "#{@to} is not a class the project declares") if @hierarchy.own_files_of(@to).empty?
      return refuse("", 0, "#{@to} declares #{@name} already") if @hierarchy.declares_itself?(@to, target)
      members = members_of(target.owner)
      return refuse("", 0, "#{target} has #{members.size} signatures", "declare it once") unless members.size == 1
      @member = members.fetch(0)
      true
    end

    # Every call that reaches the method has a receiver the type checker
    # typed as the subclass or a class below it.
    def receivers_below? #: bool
      ok = true
      @calls.each_call.each do |call|
        next unless call.decls.include?(target.to_s)
        type = call.receiver_type.to_s.sub(/\[.*\z/m, "")
        next if !type.empty? && @hierarchy.under?(type, @to)
        refuse(call.path, call.line, "a call on #{type.empty? ? 'an unknown receiver' : type} would lose the method", "type the receiver as #{@to}, or push down to another class")
        ok = false
      end
      ok
    end
  end
end
