# frozen_string_literal: true
# rbs_inline: enabled

require "json"
require "prism"

module Tydy
  # The compiled templates a caller hands tydy (docs/templates.md): for
  # each template of the project, a Ruby text whose line N is the
  # template's line N, and the type checker's calls over those texts. The
  # type checker does not read templates, so this is the one way tydy
  # learns what a call in a template reaches. It knows no template syntax
  # (TemplateText) and compiles nothing.
  class Templates
    # @rbs @dir: String
    # @rbs @entries: Hash[String, Entry]
    # @rbs @locals: Hash[String, Hash[Integer, Array[Symbol]]]

    # `compiled` is nil when the caller could not compile the template, and
    # `reason` says why.
    Entry = Data.define(:path, :handler, :compiled, :reason)

    attr_reader :calls #: Calls

    # A declaration of the compiled code that stands for methods of the
    # project, such as the view's copy of a controller's `helper_method`:
    # a call that reaches it reaches them.
    attr_reader :forwards #: Hash[String, Array[String]]

    # @rbs dir: String
    def self.read(dir) #: Templates
      manifest = File.join(dir, "templates.json")
      raise Error, "#{manifest} is missing" unless File.file?(manifest)
      json = JSON.parse(File.read(manifest))
      raise Error, "#{manifest} is version #{json["version"].inspect}, and tydy reads version 1" unless json["version"] == 1
      list = Array(json["templates"]) #: Array[Hash[String, untyped]]
      entries = list.map do |t|
        compiled = t["compiled"]&.to_s
        Entry.new(path: t.fetch("path").to_s, handler: t["handler"].to_s, compiled: compiled,
                  reason: compiled ? nil : (t["reason"] || "the caller did not compile it").to_s)
      end
      given = json["forwards"] || {} #: Hash[String, Array[String]]
      forwards = given.to_h { |k, v| [k.to_s, v.map(&:to_s)] }
      new(dir, entries, Calls.read(File.join(dir, "calls.json")), forwards: forwards)
    end

    # @rbs dir: String
    # @rbs entries: Array[Entry]
    # @rbs calls: Calls
    # @rbs forwards: Hash[String, Array[String]]
    def initialize(dir, entries, calls, forwards: {}) #: void
      @dir = dir
      @entries = entries.to_h { [_1.path, _1] }
      @calls = calls
      @forwards = forwards
      @locals = {}
    end

    # The declarations a call of a compiled template reaches, through the
    # forwards.
    # @rbs call: Calls::Call
    def decls(call) #: Array[String]
      call.decls.flat_map { forwards.fetch(_1, [_1]) }.uniq
    end

    # @rbs path: String
    def entry(path) #: Entry?
      @entries[path]
    end

    # Whether the checker typed the compiled text of the template.
    # @rbs entry: Entry
    def typed?(entry) #: bool
      calls.ruby_paths.include?(entry.compiled) && !calls.untyped_paths.include?(entry.compiled)
    end

    # The calls on line `line` of the compiled text with one of the names.
    # @rbs entry: Entry
    # @rbs line: Integer
    # @rbs names: Array[String]
    def calls_on(entry, line, names) #: Array[Calls::Call]
      names.flat_map { calls.named(_1) }.select { _1.path == entry.compiled && _1.line == line }.uniq
    end

    # How many locals and parameters named `bare` the compiled text has on
    # a line: those spellings in the template are no call.
    # @rbs entry: Entry
    # @rbs line: Integer
    # @rbs bare: String
    def locals_on(entry, line, bare) #: Integer
      lines = @locals[entry.compiled.to_s] ||= locals(entry)
      lines.fetch(line, []).count(bare.to_sym)
    end

    private

    # @rbs entry: Entry
    def locals(entry) #: Hash[Integer, Array[Symbol]]
      path = File.join(@dir, entry.compiled.to_s)
      found = Hash.new { |h, k| h[k] = [] } #: Hash[Integer, Array[Symbol]]
      return found unless File.file?(path)
      result = Prism.parse_file(path)
      TemplateText.locals(result.value).each { |loc, name| found[loc.start_line] << name }
      found
    end
  end
end
