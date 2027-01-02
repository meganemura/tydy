# frozen_string_literal: true
# rbs_inline: enabled

require "digest"

module Tydy
  # The calls that a generator shows to reach no object of some classes,
  # though their receiver has no type (docs/templates.md, "Calls apart from
  # a class"). The generator reads every text of the project for that, so
  # its answer stands only while each of those texts is as it read it. What
  # it takes for granted is its own sentence, and a rename that leaves a
  # call on it says so.
  class Apart
    # `owners` are the classes and modules no listed call reaches a method
    # of, and `calls` holds, by method name and path, the line and column
    # each call starts at.
    Row = Data.define(:owners, :assumes, :calls)

    # `classes` are the classes whose objects, with those of the classes
    # below them, are all that a listed call stands on, but for nil.
    Within = Data.define(:classes, :assumes, :calls)

    # @rbs @rows: Array[Row]
    # @rbs @within: Array[Within]
    # @rbs @read: Hash[String, String]
    # @rbs @unread: [String?]?

    # @rbs json: Hash[String, untyped]?
    def self.of(json) #: Apart
      rows = Array(json && json["rows"]) #: Array[Hash[String, untyped]]
      read = (json && json["read"]) || {} #: Hash[String, String]
      within = Array(json && json["within"]) #: Array[Hash[String, untyped]]
      new(rows.map { Row.new(owners: _1.fetch("owners").map(&:to_s), assumes: _1.fetch("assumes").to_s, calls: _1.fetch("calls")) }, read,
        within.map { Within.new(classes: _1.fetch("classes").map(&:to_s), assumes: _1.fetch("assumes").to_s, calls: _1.fetch("calls")) })
    end

    # @rbs rows: Array[Row]
    # @rbs read: Hash[String, String] -- the SHA-256 of each text the generator read, by path
    # @rbs within: Array[Within]
    def initialize(rows, read, within = []) #: void
      @rows = rows
      @within = within
      @read = read
      @unread = nil
    end

    # What the generator takes for granted when it says that the call reaches
    # no object of the owners, or nil where it does not say so.
    # @rbs call: Calls::Call
    # @rbs owners: Array[String]
    def assumes(call, owners) #: String?
      @rows.find { |r| (owners - r.owners).empty? && r.calls.dig(call.name, call.path)&.include?([call.line, call.column]) }&.assumes
    end

    # The row that names the classes whose objects the call stands on.
    # @rbs call: Calls::Call
    def within(call) #: Within?
      @within.find { |r| r.calls.dig(call.name, call.path)&.include?([call.line, call.column]) }
    end

    # The row that names the classes of the objects that a `delegate` line
    # calls the name on, where the symbol of the name starts at the place.
    # @rbs name: String
    # @rbs path: String
    # @rbs line: Integer
    # @rbs column: Integer
    def within_symbol(name, path, line, column) #: Within?
      @within.find { |r| r.calls.dig(name, path)&.include?([line, column]) }
    end

    # The rows that list a call of the name.
    # @rbs name: String
    def listing(name) = @within.select { _1.calls.key?(name) } #: Array[Within]

    # The first text that is not as the generator read it, or a Ruby file of
    # the project that it did not read: with one, no row stands.
    # @rbs source: Source
    def unread(source) #: String?
      kept = @unread
      return kept.first if kept
      found = source.ruby_paths.find { !@read.key?(_1) } || @read.find { |path, digest| digest != digest_of(File.join(source.root, path)) }&.first
      @unread = [found]
      found
    end

    private

    # @rbs file: String
    def digest_of(file) #: String?
      Digest::SHA256.file(file).hexdigest if File.file?(file)
    end
  end
end
