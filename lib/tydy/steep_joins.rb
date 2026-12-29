# frozen_string_literal: true
# rbs_inline: enabled

require "steep"

module Tydy
  # How Steep joins types while tydy reads which declaration a call reached.
  # Steep's own join of the arms of an `if`, a `case`, or a `rescue` leaves
  # an untyped arm out, so `(flag ? Left.new : other).stamp` with an untyped
  # `other` reads as a call on Left alone, and a rename would miss what
  # `other` answers. A checker that reports may do that. Here such a join is
  # untyped, as scarp's --exact-joins makes it, and the call is a blocker.
  module SteepJoins
    KEY = :tydy_exact_joins #: Symbol

    # Runs the block with joins that keep untyped.
    # @rbs &: () -> untyped
    def self.exact #: untyped
      previous = Thread.current[KEY]
      Thread.current[KEY] = true
      yield
    ensure
      Thread.current[KEY] = previous
    end

    # Whether a type is untyped or holds it, as `::Array[untyped]` does.
    # @rbs type: untyped
    def self.open?(type) #: bool
      type.to_s.match?(/\buntyped\b/)
    end

    # What Construction calls on the class of Steep's that it is put on.
    # Steep ships no signature of that class, so the self type names the
    # methods and not the class.
    # @rbs!
    #   interface _Typing
    #     def synthesize: (untyped, ?hint: untyped, ?condition: bool) -> untyped
    #     def context: () -> untyped
    #     def union_type: (*untyped) -> untyped
    #     def union_type_unify: (*untyped) -> untyped
    #     def no_subtyping?: (sub_type: untyped, super_type: untyped, **untyped) -> untyped
    #     def type_hash: (untyped, hint: untyped) -> untyped
    #   end

    # Steep's own methods, where joins keep untyped.
    # @rbs module-self _Typing
    module Construction
      ANY = Steep::AST::Types::Any #: untyped
      BOT = Steep::AST::Types::Bot #: untyped
      UNION = Steep::AST::Types::Union #: untyped
      HASH = Steep::AST::Builtin::Hash #: untyped

      # Steep 2.2 assigns the right side unconditionally for a local.
      # Ruby may keep the old value, including an untyped caller's value.
      # @rbs node: untyped
      # @rbs hint: untyped
      # @rbs condition: bool
      def synthesize(node, hint: nil, condition: false) #: untyped
        return super unless Thread.current[KEY] && (node.type == :or_asgn || node.type == :and_asgn)
        variable, value = node.children
        # Instance and global assignments check the declared type, but
        # Steep returns only the right side as the expression's type.
        # Keep its diagnostics even when the result must stay unknown.
        if variable.type == :ivasgn || variable.type == :gvasgn
          pair = join_skipped_rhs(super)
          return pair if context.type_env[variable.children.first] == pair.type
          return pair.constr.add_typing(node, type: ANY.instance)
        end
        return super unless variable.type == :lvasgn
        previous = context.type_env[variable.children.first]
        return super if previous.nil? && node.type == :or_asgn
        pair = join_skipped_rhs(synthesize(value, hint: hint))
        pair.constr.lvasgn(variable, previous == pair.type ? pair.type : ANY.instance)
      end

      # Short circuiting also skips writes to other locals inside the RHS.
      # @rbs pair: untyped
      def join_skipped_rhs(pair) #: untyped
        before = context.type_env
        pair.with(constr: pair.constr.update_type_env { |after| before.join(before, after) })
      end

      # Steep keeps the larger of two types where one holds the other.
      # `::Array[untyped]` and `::Array[::Left]` hold each other for it, so
      # it may keep either: here the one with the untyped part stands.
      # @rbs *types: untyped
      def union_type_unify(*types) #: untyped
        return super unless Thread.current[KEY]
        arms = types.flat_map { _1.is_a?(UNION) ? _1.types : [_1] }.reject { _1.is_a?(BOT) }.uniq
        return ANY.instance if arms.any? { _1.is_a?(ANY) }
        return super if arms.size < 2 || arms.none? { SteepJoins.open?(_1) }
        kept = [] #: Array[untyped]
        arms.each do |arm|
          at = kept.index { !no_subtyping?(sub_type: _1, super_type: arm) || !no_subtyping?(sub_type: arm, super_type: _1) }
          next kept << arm unless at
          joined = exact_join(kept.fetch(at), arm)
          return joined if joined.is_a?(ANY)
          kept[at] = joined
        end
        union_type(*kept)
      end

      # Steep leaves out an arm of a `rescue` whose type is below bot, as a
      # `raise` is, and takes untyped for one too.
      # @rbs sub_type: untyped
      # @rbs super_type: untyped
      # @rbs **options: untyped
      def no_subtyping?(sub_type:, super_type:, **options) #: untyped
        sub_type = Steep::AST::Types::Top.instance if Thread.current[KEY] && sub_type.is_a?(ANY) && super_type.is_a?(BOT)
        super
      end

      # The keys and the values of a hash literal, each untyped where one of
      # them is.
      # @rbs hash_node: untyped
      # @rbs hint: untyped
      def type_hash(hash_node, hint:) #: untyped
        pair = super
        return pair unless Thread.current[KEY] && HASH.instance_type?(pair.type)
        parts = hash_node.children.map { |element| element.children.map { exact_part(pair.constr.typing, _1, element.type) } }
        key, value = pair.type.args
        key = ANY.instance if parts.any? { _1.first == :untyped }
        value = ANY.instance if parts.any? { _1.last == :untyped }
        return pair if [key, value] == pair.type.args
        pair.constr.add_typing(hash_node, type: HASH.instance_type(key, value))
      end

      private

      # Two types of which one holds the other, as one type that leaves no
      # untyped part of either out: untyped where neither stands for both.
      # @rbs one: untyped
      # @rbs other: untyped
      def exact_join(one, other) #: untyped
        wider = no_subtyping?(sub_type: one, super_type: other) ? one : other
        dropped = wider.equal?(one) ? other : one
        return wider unless SteepJoins.open?(dropped)
        return dropped unless SteepJoins.open?(wider) || no_subtyping?(sub_type: wider, super_type: dropped)
        ANY.instance
      end

      # :untyped for a key or a value the checker did not type, and for a
      # `**` of anything but a Hash with both typed.
      # @rbs typing: untyped
      # @rbs node: untyped
      # @rbs kind: Symbol
      def exact_part(typing, node, kind) #: Symbol
        type = typing.type_of(node: node)
        return type.is_a?(ANY) ? :untyped : :typed unless kind == :kwsplat
        HASH.instance_type?(type) && type.args.none? { _1.is_a?(ANY) } ? :typed : :untyped
      rescue Steep::Typing::UnknownNodeError
        :untyped
      end
    end

    Steep::TypeConstruction.prepend(Construction)
  end
end
