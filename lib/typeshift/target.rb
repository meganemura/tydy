# frozen_string_literal: true
# rbs_inline: enabled

module Typeshift
  # A method as RBS names it: `::Room#score` (instance) or `::Room.find`
  # (singleton). The leading `::` is added when it is missing, because the
  # calls JSON always prints absolute names.
  class Target
    attr_reader :owner #: String
    attr_reader :name #: String
    attr_reader :kind #: :instance | :singleton

    # @rbs text: String
    def self.parse(text) #: Target
      match = text.match(/\A(.+?)([#.])([^#.]+)\z/) or raise ArgumentError, "a method is Owner#name or Owner.name, not #{text}"
      owner = match[1] || ""
      owner = "::#{owner}" unless owner.start_with?("::")
      new(owner, match[3] || "", match[2] == "." ? :singleton : :instance)
    end

    # @rbs owner: String
    # @rbs name: String
    # @rbs kind: :instance | :singleton
    def initialize(owner, name, kind) #: void
      @owner = owner
      @name = name
      @kind = kind
    end

    def separator #: String
      kind == :singleton ? "." : "#"
    end

    # The same method declared by another class or module of the hierarchy.
    # @rbs owner: String
    def in(owner) #: String
      "#{owner}#{separator}#{name}"
    end

    def to_s #: String
      self.in(owner)
    end

    # The name without the `=` of a writer, which is how it is spelled at a
    # call site (`a.score = 1`) and in `attr_writer :score`.
    def bare #: String
      name.delete_suffix("=")
    end
  end
end
