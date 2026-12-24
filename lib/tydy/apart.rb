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

    # @rbs @rows: Array[Row]
    # @rbs @read: Hash[String, String]
    # @rbs @unread: [String?]?

    # @rbs json: Hash[String, untyped]?
    def self.of(json) #: Apart
      rows = Array(json && json["rows"]) #: Array[Hash[String, untyped]]
      read = (json && json["read"]) || {} #: Hash[String, String]
      new(rows.map { Row.new(owners: _1.fetch("owners").map(&:to_s), assumes: _1.fetch("assumes").to_s, calls: _1.fetch("calls")) }, read)
    end

    # @rbs rows: Array[Row]
    # @rbs read: Hash[String, String] -- the SHA-256 of each text the generator read, by path
    def initialize(rows, read) #: void
      @rows = rows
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
