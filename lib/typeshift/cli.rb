# frozen_string_literal: true
# rbs_inline: enabled

require "json"
require "optparse"
require "shellwords"

module Typeshift
  # The `typeshift` command. It prints JSON Lines, one object per edit,
  # blocker, and assumption, then one result, so an agent reads it as it is.
  # Exit status: 0 renamable or written, 1 refused, 2 a usage error, 3
  # written but not the same program, and put back.
  class CLI
    # @rbs @out: IO
    # @rbs @err: IO

    USAGE = <<~TEXT #: String
      Usage:
        typeshift refs METHOD [options]          every place that reaches METHOD, and every place that might
        typeshift rename METHOD NEW [options]    plan the rename; with --write, write it and check it

      METHOD is Owner#name or Owner.name, as RBS names it (Room#score, Room.find).

      Options:
        --root DIR       the project (default: .)
        --calls FILE     read the type checker's calls JSON from FILE instead of running scarp
        --checker CMD    the command that prints the calls JSON (default: scarp); `steep` runs Steep in this process
        --strict         a literal that spells the name blocks too
        --members        rename a Data member, though to_h, members, and inspect show the new name
        --write          write the rename, then check that every call reaches what it reached
    TEXT

    # @rbs out: IO
    # @rbs err: IO
    def initialize(out, err) #: void
      @out = out
      @err = err
    end

    # @rbs argv: Array[String]
    def run(argv) #: Integer
      options = { root: ".", checker: ["scarp"], strict: false, write: false } #: Hash[Symbol, untyped]
      args = parser(options).parse(argv)
      command = args.shift
      case command
      when "refs" then refs(args, options)
      when "rename" then rename(args, options)
      else
        @err.puts USAGE
        2
      end
    rescue OptionParser::ParseError, ArgumentError, Error => e
      @err.puts "typeshift: #{e.message}"
      2
    end

    private

    # @rbs options: Hash[Symbol, untyped]
    def parser(options) #: OptionParser
      OptionParser.new do |o|
        o.on("--root DIR") { options[:root] = _1 }
        o.on("--calls FILE") { options[:calls] = _1 }
        o.on("--checker CMD") { options[:checker] = Shellwords.split(_1) }
        o.on("--strict") { options[:strict] = true }
        o.on("--write") { options[:write] = true }
        o.on("--members") { options[:members] = true }
      end
    end

    # @rbs options: Hash[Symbol, untyped]
    def load_calls(options) #: Calls
      options[:calls] ? Calls.read(options[:calls]) : Calls.check(options[:root], command: options[:checker])
    end

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def refs(args, options) #: Integer
      raise ArgumentError, "refs takes one METHOD" unless args.size == 1
      plan = plan(Target.parse(args.first.to_s), "#{Target.parse(args.first.to_s).name}__typeshift_refs", options)
      plan.edits.reject { _1.why == "signature keyword" }.each { line(reference: { path: _1.path, line: line_of(options, _1), kind: _1.why }) }
      report(plan, false)
      line(result: { method: plan.target.to_s, family: plan.family, references: plan.edits.size, elsewhere: plan.left,
                     blockers: plan.blockers.size, assumptions: plan.assumptions.size, complete: plan.renamable? })
      plan.renamable? ? 0 : 1
    end

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def rename(args, options) #: Integer
      raise ArgumentError, "rename takes METHOD and NEW" unless args.size == 2
      target = Target.parse(args.fetch(0))
      new_name = args.fetch(1)
      before_calls = load_calls(options)
      plan = plan(target, new_name, options, before_calls)
      plan.edits.each { line(edit: { path: _1.path, line: line_of(options, _1), kind: _1.why, text: _1.text }) }
      report(plan, true)
      result = { method: target.to_s, to: new_name, family: plan.family, edits: plan.edits.size, elsewhere: plan.left,
                 blockers: plan.blockers.size, assumptions: plan.assumptions.size } #: Hash[Symbol, untyped]
      unless plan.renamable?
        line(result: result.merge(verdict: "refused"))
        return 1
      end
      unless options[:write]
        line(result: result.merge(verdict: "renamable"))
        return 0
      end
      if options[:calls]
        raise ArgumentError, "--write runs the checker again after the write, so it does not take --calls"
      end
      input = plan.digest
      before = plan.write
      after_calls = Calls.check(options[:root], command: options[:checker])
      sameness = Sameness.new(before_calls, after_calls, plan)
      if sameness.same?
        line(result: result.merge(verdict: "written", proof: options[:members] ? "checked" : "proven", input: input,
                                  command: ["typeshift", "rename", target.to_s, new_name].join(" ")))
        0
      else
        before.each { |path, text| File.binwrite(File.join(options[:root], path), text) }
        sameness.differences.first(20).each { |k, a, b| line(difference: { key: k, before: a, after: b }) }
        line(result: result.merge(verdict: "not the same, put back", differences: sameness.differences.size))
        3
      end
    end

    # @rbs target: Target
    # @rbs new_name: String
    # @rbs options: Hash[Symbol, untyped]
    # @rbs calls: Calls?
    def plan(target, new_name, options, calls = nil) #: Rename
      calls ||= load_calls(options)
      root = options[:root].to_s
      Rename.new(target, new_name, calls: calls, hierarchy: Hierarchy.load(calls, root),
                 source: Source.new(root, calls.ruby_paths), strict: options[:strict] == true,
                 members: options[:members] == true)
    end

    # @rbs plan: Rename
    # @rbs renaming: bool
    def report(plan, renaming) #: void
      plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }.compact) }
      plan.assumptions.each { line(assumption: { path: _1.path, line: _1.line, reason: _1.reason }) }
    end

    # @rbs options: Hash[Symbol, untyped]
    # @rbs edit: Rename::Edit
    def line_of(options, edit) #: Integer
      text = File.binread(File.join(options[:root], edit.path))
      text.byteslice(0, edit.from).to_s.count("\n") + 1
    end

    # @rbs object: Hash[Symbol, untyped]
    def line(object) #: void
      @out.puts JSON.generate(object)
    end
  end
end
