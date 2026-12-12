# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # A public method moved from its class to the superclass, with its
  # comments and its signature, so every subclass has it. Calls stay as
  # they are: a call that reached the method on the subclass reaches it on
  # the superclass. The body runs with the same self, so only what it
  # names by place can change: a constant it resolves through the nesting,
  # and a super, which would start one class higher. Those refuse it. A
  # method, an instance variable, or a type the superclass lacks is a
  # diagnostic in the check after the write, which puts the files back.
  class PullUp < Move
    # @rbs rename: Rename
    # @rbs calls: Calls
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    def initialize(rename, calls, source, hierarchy) #: void
      super(rename, calls, source, hierarchy, param: "")
    end

    # A call in the body on self was typed to the subclass's method and is
    # typed to the superclass's after the move. Both are one method, and on
    # an instance of the subclass the call runs what it ran, so the check
    # after the write reads each such declaration as the subclass's.
    def equivalents #: Hash[String, String]
      entry = @hierarchy.env.class_decls[RBS::TypeName.parse(staying)] or return {}
      names = [] #: Array[String]
      entry.each_decl do |decl|
        next unless decl.respond_to?(:members)
        decl.members.each { names << _1.name.to_s if _1.is_a?(RBS::AST::Members::MethodDefinition) && _1.kind == :instance }
      end
      map = {} #: Hash[String, String]
      names.uniq.each do |name|
        own = Target.parse("#{staying}##{name}")
        @hierarchy.family(own).each { map[_1] = own.to_s unless _1 == own.to_s }
      end
      map
    end

    # Every other subclass of the superclass answers the name after the
    # move: a framework that looks methods up by name, such as Rails
    # routing to a controller's public methods, sees one more there.
    def assumptions #: Array[Rename::Assumption]
      return @rename.assumptions if @to.empty? || !@blockers.empty?
      @rename.assumptions + [Rename::Assumption.new(path: "", line: 0, reason: "every subclass of #{@to} answers #{target.name} after the move, which a framework that looks methods up by name sees")]
    end

    private

    # The class whose instances run the body, before and after.
    def staying #: String
      target.owner
    end

    # Whether a super in the body would start from another class.
    def super_moves? #: bool
      true
    end

    def plan #: void
      @index = -1
      # The name stays and so does self, so a literal, a template, or a call
      # on an untyped receiver that reached the method still reaches it. A
      # rename's blockers are about those, and do not hold here.
      @blockers = []
      return refuse("", 0, "pull-up takes an instance method") unless target.kind == :instance
      if @rename.family.size > 1
        return refuse("", 0, "#{@rename.family.join(', ')} are one method: it overrides or is overridden", "pull up a method that nothing overrides")
      end
      @rename.edits.select { _1.why == "member" }.each do
        refuse(_1.path, line_of(_1), "the name is also a member, which a pull-up does not carry")
      end
      return refuse("", 0, "#{target} is private or protected", "pull up a public method") if @hierarchy.private?(target, [target.owner])
      return unless find_def && find_superclass && body_stays?
      plan_def([])
      plan_signatures
    end

    # The superclass, from the RBS, which must be a class of the project
    # that does not answer the name yet.
    def find_superclass #: bool?
      entry = @hierarchy.env.class_decls[RBS::TypeName.parse(target.owner)]
      decl = entry&.primary_decl
      parent = decl.is_a?(RBS::AST::Declarations::Class) ? decl.super_class : nil
      return refuse("", 0, "#{target.owner} has no superclass in the RBS") unless parent
      @to = parent.name.to_s
      # Making an action private would also take it away from its
      # original route. The routes of siblings may live outside the
      # checked project, so even a parent with no known siblings is unsafe.
      if %w[::ApplicationController ::ActionController::Base ::ActionController::API].any? { |base| @to == base || @hierarchy.under?(@to, base) }
        return refuse(@def_path, @def&.location&.start_line || 0,
                      "moving #{target.name} to #{@to} could expose it as a Rails action on other controllers",
                      "keep the action on #{target.owner} and share its implementation through a private helper")
      end
      return refuse("", 0, "#{@to} is not a class the project declares") if @hierarchy.own_files_of(@to).empty?
      return refuse("", 0, "#{@to}##{@name} already exists") if @hierarchy.answers?(@to, :instance, @name)
      members = members_of(target.owner)
      return refuse("", 0, "#{target} has #{members.size} signatures", "declare it once") unless members.size == 1
      @member = members.fetch(0)
      true
    end

    # A super, or a constant that the nesting of the superclass resolves to
    # another constant, would change what the body does.
    def body_stays? #: bool
      definition = @def or return false
      resolver = RBS::Resolver::ConstantResolver.new(builder: RBS::DefinitionBuilder.new(env: @hierarchy.env))
      here = context(target.owner)
      there = context(@to)
      stack = [definition.body] #: Array[Prism::Node?]
      while (node = stack.pop)
        case node
        when Prism::SuperNode, Prism::ForwardingSuperNode
          if super_moves?
            return !!refuse(@def_path, node.location.start_line, "super would start from #{@to}'s superclass", "pull up by hand")
          end
        when Prism::CallNode
          # A call on self to what only the subclass has, such as its private
          # helper, would find nothing on the superclass. The check after the
          # write puts that back; saying so here names the call.
          name = node.name.to_s
          if (node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)) && name != @name && !@hierarchy.answers?(@to, :instance, name)
            return !!refuse(@def_path, node.location.start_line, "the body calls #{name}, which #{@to} does not have", "pull up #{name} first, or declare it in #{@to}")
          end
        when Prism::ConstantReadNode
          a = resolver.resolve(node.name, context: here)&.name
          b = resolver.resolve(node.name, context: there)&.name
          unless a && a == b
            return !!refuse(@def_path, node.location.start_line, "#{node.slice} may name another constant from #{@to}", "write it as #{a || '::...'}")
          end
        end
        node&.compact_child_nodes&.each { stack << _1 }
      end
      true
    rescue RBS::BaseError
      !!refuse(@def_path, 0, "the RBS cannot resolve a constant in the body")
    end

    # The nesting a class's own body has when it is written as nested
    # modules, one per part of its name.
    # @rbs name: String
    def context(name) #: RBS::Resolver::context
      parts = name.delete_prefix("::").split("::")
      context = nil #: RBS::Resolver::context
      parts.each_index { |i| context = [context, RBS::TypeName.parse("::" + parts[0..i].to_a.join("::"))] }
      context
    end
  end
end
