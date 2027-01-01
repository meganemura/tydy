# frozen_string_literal: true
# rbs_inline: enabled

require "json"
require "optparse"
require "shellwords"
require "stringio"

module Tydy
  # The `tydy` command. It prints JSON Lines, one object per edit,
  # blocker, and assumption, then one result, so an agent reads it as it is.
  # Exit status: 0 renamable or written, 1 refused, 2 a usage error, 3
  # written but not the same program, and put back.
  class CLI
    # @rbs @out: IO | StringIO
    # @rbs @err: IO | StringIO
    # @rbs @templates: Templates?

    USAGE = <<~TEXT #: String
      Usage:
        tydy refs METHOD [options]          every place that reaches METHOD, and every place that might
        tydy refs --each FILE [options]     refs for every method of FILE (one a line; - reads stdin), one JSON line each
        tydy fits FILE:LINE:COLUMN --keyword NAME   suggest locals for an existing keyword value
        tydy merge-when FILE:LINE          combine adjacent symbol branches with identical bodies, using Steep
        tydy extract-interface METHOD PARAM _NAME   suggest an RBS interface for the operations on a parameter
        tydy fill-case FILE:LINE           list symbols left out of the when clauses, using Steep
        tydy rename METHOD NEW [options]    plan the rename; with --write, write it and check it
        tydy extract FILE:FIRST-LAST NEW    move those lines into a new private method; runs Steep
        tydy inline METHOD [options]        put the body in place of every call, and remove the method
        tydy inline-call METHOD FILE:LINE   bypass a forwarding method at one call and keep the method
        tydy split-flag METHOD POSITION TRUE_NAME FALSE_NAME   suggest wrappers for a boolean argument (positions from 1)
        tydy delegate METHOD SECOND --as NAME   suggest a public method for a two-call chain
        tydy use-method METHOD FILE:LINE    replace a matching statement with a call of a private helper
        tydy move METHOD PARAM [options]    move the method to the class of PARAM, which becomes self
        tydy delete METHOD [options]        remove a method that nothing calls, with its signature
        tydy private METHOD [options]       make a method private when every call is on self
        tydy require-keyword METHOD PARAM [options] make a keyword required and supply its default at calls
        tydy omit-default METHOD PARAM [options] omit a keyword at calls that repeat its literal default
        tydy inline-param METHOD PARAM [options] move a literal every call passes into the body
        tydy drop METHOD PARAM [options]    remove a parameter the body never reads, from every call too
        tydy keyword METHOD PARAM [options] turn the last positional parameter into a keyword
        tydy param METHOD OLD NEW [options] rename a parameter; a keyword is renamed at every call too
        tydy reorder METHOD A,B,... [options] put the required positional parameters in a new order
        tydy preserve-object METHOD         suggest passing one object instead of its readers
        tydy group METHOD A,B,... CLASS [--as NAME] [options] turn parameters that travel together into one Data object
        tydy add METHOD NAME DEFAULT [--type TYPE] [options] add a keyword parameter with a default; calls stay
        tydy constant OLD NEW [options] rename a constant that holds a value, at every reference
        tydy drop-assertion FILE:LINE      remove a redundant Steep assertion on a local assignment
        tydy split-local FILE:LINE NAME    give one assignment and the reads it supplies a new local name
        tydy inline-local FILE:LINE [options] put a local's value where it is read, and remove the assignment
        tydy extract-local FILE:LINE TEXT NAME [options] name an expression on that line, before its statement
        tydy pull-up METHOD [options] move a public method to the superclass, with its signature
        tydy push-down METHOD SUBCLASS [options] move a public method to the one subclass every call's receiver is typed as
        tydy instance METHOD PARAM          make the first argument the receiver of a class method using Steep
        tydy static METHOD [options]        make an instance method that reads nothing of its object a method of its class
        tydy rename-ivar CLASS @OLD @NEW [options] rename an instance variable and its handwritten declaration
        tydy encapsulate CLASS @NAME [options] read an instance variable through a private reader in the class's methods
        tydy class OLD NEW [--move-file] [options] rename a class or a module, its RBS types, and with --move-file its files
        tydy class A::B A::C::B [options]   put a class or a module into a namespace below its own
        tydy move-file FILE... FOLDER [options]  move files a project requires to another folder, with every path that reaches them
        tydy delete-class NAME [options]  remove a class or a module that nothing names, and a file that holds nothing else
        tydy inline-constant CONSTANT [options] put a constant's literal value in place of every reference, and remove it
        tydy unify-overloads METHOD        merge two private RBS overloads that differ at one argument
        tydy rename-type-param FILE:LINE:COLUMN NEW   rename one method type parameter in handwritten RBS
        tydy rename-type TYPE NEW         rename a project-local type alias in handwritten RBS
        tydy inline-type TYPE              expand a non-generic RBS alias in a project and remove it
        tydy extract-type FILE:LINE:COLUMN NAME    name one type in a handwritten RBS method signature
        tydy extract-constant FILE:LINE TEXT NAME [options] name a literal as a constant of its class
        tydy move-constant CONSTANT CLASS [options] move a constant that holds a literal into another class
        tydy extract-module CLASS NAME METHODS [options] move public methods to a new module NAME that CLASS includes
        tydy split CLASS NEW_FILE MEMBERS [--in FILE] [options] move members of a class to a new file that opens it again
        tydy block FILE:LINE NAME [options] write &:NAME on that line out as { _1.NAME }, when the method yields one value
        tydy data-keywords FILE:LINE       label positional arguments at a Data constructor call
        tydy cop COP [FILE:LINE] [options] screen typed candidates for an unsafe RuboCop rule
        tydy safe BASE [HEAD]               say which commits after BASE leave the program as it was, and what to read in the others
        tydy annotate METHOD [options]      write the return type Steep infers where the signature says untyped

      METHOD is Owner#name or Owner.name, as RBS names it (Room#score, Room.find).

      Options:
        --root DIR       the project (default: .)
        --calls FILE     read the type checker's calls JSON from FILE instead of running the checker
        --checker CMD    the command that prints the calls JSON; `steep` runs Steep in this process
                         (default: scarp when it is on the PATH, else steep)
        --keyword NAME   the keyword argument to inspect with fits
        --strict         a literal that spells the name blocks too; with safe, a commit with an assumption is to read
        --members        rename a Data member, though to_h, members, and inspect show the new name
        --write          write the change, then check that every call reaches what it reached
        --as NAME        the new name for a move or a proposed delegate
        --each FILE      with refs: answer every method of FILE in one process
        --templates DIR  with rename and refs: the compiled templates and their calls (docs/templates.md)
        --premises FILE  with rename: show matching rows of a saved JSON Lines assumption report
        --compile CMD    with rename --write: the command, run in the project, that writes the templates folder again
    TEXT

    # @rbs out: IO | StringIO
    # @rbs err: IO | StringIO
    def initialize(out, err) #: void
      @out = out
      @err = err
    end

    # @rbs argv: Array[String]
    def run(argv) #: Integer
      options = { root: ".", checker: default_checker, strict: false, write: false } #: Hash[Symbol, untyped]
      args = parser(options).parse(argv)
      command = args.shift
      raise ArgumentError, "--keyword is for fits" if options[:keyword] && command != "fits"
      raise ArgumentError, "--each is for refs" if options[:each] && command != "refs"
      raise ArgumentError, "--premises is for rename" if options[:premises] && command != "rename"
      raise ArgumentError, "--templates is for rename and refs" if options[:templates] && !%w[rename refs].include?(command)
      raise ArgumentError, "--compile is for rename --write with --templates" if options[:compile] && !(command == "rename" && options[:write] && options[:templates])
      case command
      when "refs" then refs(args, options)
      when "fits" then fits(args, options)
      when "merge-when" then merge_when(args, options)
      when "extract-interface" then extract_interface(args, options)
      when "fill-case" then fill_case(args, options)
      when "rename" then rename(args, options)
      when "extract" then extract(args, options)
      when "inline" then inline(args, options)
      when "inline-call" then change(args, options, command, ["FILE:LINE"]) { |r, s, h, a| InlineCall.new(r, s, h, at: a.fetch(0)) }
      when "split-flag" then split_flag(args, options)
      when "delegate" then delegate(args, options)
      when "use-method" then change(args, options, command, ["FILE:LINE"]) { |r, s, h, a| UseMethod.new(r, s, h, at: a.fetch(0)) }
      when "move" then move(args, options)
      when "delete" then change(args, options, "delete", []) { |r, s, h, _| Delete.new(r, s, h) }
      when "private" then change(args, options, "private", []) { |r, s, h, _| Privatize.new(r, s, h) }
      when "require-keyword" then change(args, options, "require-keyword", %w[PARAM]) { |r, s, h, a| RequireKeyword.new(r, s, h, param: a.fetch(0)) }
      when "omit-default" then change(args, options, command, %w[PARAM]) { |r, s, h, a| OmitDefault.new(r, s, h, param: a.fetch(0)) }
      when "inline-param" then change(args, options, "inline-param", %w[PARAM]) { |r, s, h, a| InlineParam.new(r, s, h, param: a.fetch(0)) }
      when "drop" then change(args, options, "drop", %w[PARAM]) { |r, s, h, a| Drop.new(r, s, h, param: a.fetch(0)) }
      when "add" then change(args, options, "add", %w[NAME DEFAULT]) { |r, s, h, a| Add.new(r, s, h, name: a.fetch(0), default: a.fetch(1), type: options[:type]) }
      when "preserve-object" then preserve_object(args, options)
      when "group" then change(args, options, "group", %w[PARAMS CLASS]) { |r, s, h, a| Group.new(r, s, h, names: a.fetch(0).split(","), klass: a.fetch(1), local: options[:as]) }
      when "reorder" then change(args, options, "reorder", %w[ORDER]) { |r, s, h, a| Reorder.new(r, s, h, order: a.fetch(0).split(",")) }
      when "keyword" then change(args, options, "keyword", %w[PARAM]) { |r, s, h, a| Keyword.new(r, s, h, param: a.fetch(0)) }
      when "param" then change(args, options, "param", %w[OLD NEW]) { |r, s, h, a| Param.new(r, s, h, from: a.fetch(0), to: a.fetch(1)) }
      when "instance"
        raise ArgumentError, "instance needs Steep to type the first argument, so it does not take --calls" if options[:calls]
        steep = SteepCalls.new(options[:root].to_s)
        change(args, options, command, ["PARAM"], steep.calls) { |r, s, h, a| Instance.new(r, s, h, types: steep, param: a.fetch(0)) }
      when "annotate" then annotate(args, options)
      when "block" then block(args, options)
      when "data-keywords" then data_keywords(args, options)
      when "cop" then cop(args, options)
      when "inline-constant" then inline_constant(args, options)
      when "move-constant" then move_constant(args, options)
      when "unify-overloads" then unify_overloads(args, options)
      when "rename-type-param" then rename_type_param(args, options)
      when "inline-type", "extract-type", "rename-type" then inline_type(args, options, command)
      when "extract-constant" then extract_constant(args, options)
      when "constant" then constant(args, options)
      when "class" then rename_class(args, options)
      when "move-file" then move_file(args, options)
      when "delete-class" then delete_class(args, options)
      when "extract-module" then extract_module(args, options)
      when "split" then split(args, options)
      when "drop-assertion" then drop_assertion(args, options)
      when "split-local" then split_local(args, options)
      when "inline-local" then inline_local(args, options)
      when "extract-local" then extract_local(args, options)
      when "pull-up" then pull_up(args, options)
      when "rename-ivar" then rename_ivar(args, options)
      when "encapsulate" then encapsulate(args, options)
      when "push-down" then pull_up(args, options, down: true)
      when "static" then pull_up(args, options, static: true)
      when "safe" then safe(args, options)
      else
        @err.puts USAGE
        2
      end
    rescue OptionParser::ParseError, ArgumentError, Error => e
      @err.puts "tydy: #{e.message}"
      2
    end

    private

    # A commit's message is text from outside, so a step of it may choose the
    # refactoring and nothing about how it runs: no folder, no command.
    # The parser of the options knows more than the usage says, such as a
    # --help that ends the process with success, so a step is held to these
    # lists before anything reads it.
    STEPS = %w[
      rename extract inline inline-call use-method move delete private require-keyword omit-default inline-param drop
      keyword param reorder group add constant drop-assertion split-local inline-local extract-local pull-up push-down
      instance static rename-ivar encapsulate class move-file delete-class inline-constant unify-overloads
      rename-type-param rename-type inline-type extract-type extract-constant move-constant extract-module split block
      data-keywords annotate merge-when
    ].freeze #: Array[String]
    STEP_OPTIONS = %w[--members --strict --as --type --move-file --in].freeze #: Array[String]
    # The folders in a clone that are no part of the commit.
    NOT_OURS = %w[.. .git .gem_rbs_collection].freeze #: Array[String]

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def safe(args, options) #: Integer
      raise ArgumentError, "safe takes BASE and HEAD, commits or branches" unless [1, 2].include?(args.size)
      raise ArgumentError, "safe writes nothing and runs the checker itself, omit --write and --calls" if options[:write] || options[:calls]
      commits = Commits.new(options[:root].to_s) { |step, folder| replay(step, folder, options[:checker]) }
      judged = [] #: Array[bool]
      commits.between(args.fetch(0), args[1] || "HEAD") do |c|
        safe = c.parts.empty? && !(options[:strict] && c.assumptions.any?)
        judged << safe
        c.steps.each { line(step: { commit: c.sha, command: _1 }) }
        c.assumptions.each { line(assumption: { commit: c.sha }.merge(_1)) }
        c.parts.each { |path, part| line(read: { commit: c.sha, path: path, line: part.line, name: part.name, reason: part.reason }.compact) }
        line(commit: { sha: c.sha, subject: c.subject, kinds: c.kinds, verdict: safe ? "safe" : "read" })
      end
      left = judged.count(false)
      skipped = commits.skipped_replays
      line(result: { commits: judged.size, safe: judged.size - left, read: left, verdict: left.zero? ? "safe" : "read",
        skipped_replays: skipped.empty? ? nil : skipped }.compact)
      left.zero? ? 0 : 1
    end

    # @rbs step: Array[String]
    # @rbs folder: String
    # @rbs checker: Array[String]
    def replay(step, folder, checker) #: [bool, Array[Hash[String, untyped]]]
      refused = step_refused(step)
      return [false, [{ "error" => refused }]] if refused
      out = StringIO.new
      err = StringIO.new
      status = CLI.new(out, err).run(["--root", folder, "--checker", Shellwords.join(checker), "--write", *step])
      lines = out.string.lines.map { JSON.parse(_1) }
      lines << { "error" => err.string.lines.first.to_s.chomp } unless err.string.empty?
      [status.zero? && lines.any? { _1.dig("result", "verdict") == "written" }, lines]
    end

    # Why a step is not run at all. A value that only looks like a path
    # outside the project is refused too: the commit is then one to read.
    # @rbs step: Array[String]
    def step_refused(step) #: String?
      return "`#{step.first}` is no refactoring that a step may name" unless STEPS.include?(step.first.to_s)
      step.drop(1).each do |arg|
        option = arg[/\A-[^=]*/]
        return "a step may not set #{option}" if option && !STEP_OPTIONS.include?(option)
        value = arg.delete_prefix("#{option}=")
        outside = value.start_with?("/", "~") || value.split(%r{[/\\:,]}).any? { NOT_OURS.include?(_1.downcase) }
        return "`#{value}` may be a path outside the project" if outside
      end
      nil
    end

    # scarp prints the same calls about 20 times faster, so it is the
    # default where it is installed; Steep is what every RBS project has.
    def default_checker #: Array[String]
      found = ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).any? { File.executable?(File.join(_1, "scarp")) }
      found ? ["scarp"] : ["steep"]
    end

    # @rbs options: Hash[Symbol, untyped]
    def parser(options) #: OptionParser
      OptionParser.new do |o|
        o.on("--root DIR") { options[:root] = _1 }
        o.on("--calls FILE") { options[:calls] = _1 }
        o.on("--premises FILE") { options[:premises] = _1 }
        o.on("--checker CMD") { options[:checker] = Shellwords.split(_1) }
        o.on("--keyword NAME") { options[:keyword] = _1 }
        o.on("--strict") { options[:strict] = true }
        o.on("--write") { options[:write] = true }
        o.on("--members") { options[:members] = true }
        o.on("--as NAME") { options[:as] = _1 }
        o.on("--type TYPE") { options[:type] = _1 }
        o.on("--move-file") { options[:move_file] = true }
        o.on("--in FILE") { options[:in] = _1 }
        o.on("--each FILE") { options[:each] = _1 }
        o.on("--templates DIR") { options[:templates] = File.expand_path(_1) }
        o.on("--compile CMD") { options[:compile] = Shellwords.split(_1) }
      end
    end

    # A name no project uses, of the same kind as the target's, for the plans
    # that find every place a name occurs without renaming it.
    # @rbs target: Target
    # @rbs word: String
    def placeholder(target, word) #: String
      "#{target.bare.delete_suffix('?').delete_suffix('!')}__tydy_#{word}#{'=' if target.name.end_with?('=')}"
    end

    # @rbs options: Hash[Symbol, untyped]
    def load_calls(options) #: Calls
      calls = options[:calls] ? Calls.read(options[:calls]) : Calls.check(options[:root], command: options[:checker])
      (templates = templates_of(options)) ? templates.merge(calls, options[:root].to_s) : calls
    end

    # The templates folder, read once (docs/templates.md).
    # @rbs options: Hash[Symbol, untyped]
    def templates_of(options) #: Templates?
      options[:templates] ? (@templates ||= Templates.read(options[:templates])) : nil
    end

    # What a write that was put back prints: the first differences, or one
    # line when the signatures stopped loading, which turns every call into
    # a difference and hides the cause.
    # @rbs result: Hash[Symbol, untyped]
    # @rbs differences: Array[[String, Integer, Integer]]
    # @rbs before_calls: Calls
    # @rbs after_calls: Calls
    def put_back_report(result, differences, before_calls, after_calls) #: void
      if (reason = after_calls.unloaded(before_calls))
        line(result: result.merge(verdict: "not the same, put back", differences: differences.size, reason: reason))
      else
        differences.first(20).each { |k, a, b| line(difference: { key: k, before: a, after: b }) }
        line(result: result.merge(verdict: "not the same, put back", differences: differences.size))
      end
    end

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def split_flag(args, options) #: Integer
      raise ArgumentError, "split-flag takes METHOD POSITION TRUE_NAME FALSE_NAME" unless args.size == 4
      raise ArgumentError, "split-flag only suggests wrappers, omit --write" if options[:write]
      raise ArgumentError, "split-flag checks the proposal with Steep, omit --calls" if options[:calls]
      plan = SplitFlag.new(options[:root].to_s, Target.parse(args.fetch(0)), args.fetch(1), args.drop(2))
      plan.records.each { line(_1) }
      line(result: plan.result)
      plan.result[:verdict] ? 1 : 0
    end

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def delegate(args, options) #: Integer
      raise ArgumentError, "delegate takes METHOD SECOND --as NAME" unless args.size == 2 && options[:as]
      raise ArgumentError, "delegate only suggests a method, omit --write" if options[:write]
      raise ArgumentError, "delegate checks the proposed body with Steep, omit --calls" if options[:calls]
      plan = Delegate.new(options[:root].to_s, Target.parse(args.fetch(0)), args.fetch(1), options[:as].to_s)
      plan.records.each { line(_1) }
      line(result: plan.result)
      plan.result[:verdict] ? 1 : 0
    end

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def cop(args, options) #: Integer
      raise ArgumentError, "cop takes COP [FILE:LINE]" unless [1, 2].include?(args.size)
      raise ArgumentError, "cop --write needs a live type checker, omit --calls" if options[:write] && options[:calls]
      root = options[:root].to_s
      calls = load_calls(options)
      source = Source.new(root, calls.ruby_paths)
      hierarchy = Hierarchy.load(calls, root)
      checker = options[:calls] ? nil : options[:checker]
      plan = Cop.new(calls, source, hierarchy, cop: args.fetch(0), at: args[1], checker: checker)
      plan.candidates.each do |c|
        line(candidate: {
          path: c.path, line: c.line, before: c.before, after: c.after,
          before_decl: c.before_decl, after_decl: c.after_decl,
          before_type: c.before_type, after_type: c.after_type,
          assumptions: c.assumptions
        })
      end
      plan.rejections.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }.compact) }
      if options[:write] && plan.ok?
        failure = plan.write(root, checker || [])
        if failure
          line(blocker: { path: root, line: 0, reason: failure })
          line(result: { cop: args.fetch(0), syntax: plan.syntax_count, candidates: plan.candidates.size,
                         writes: 0, blockers: plan.rejections.size + 1, verdict: "reverted" })
          return 3
        end
        line(result: { cop: args.fetch(0), syntax: plan.syntax_count, candidates: plan.candidates.size,
                       writes: plan.candidates.size, blockers: plan.rejections.size,
                       verdict: "written", proof: "checked" })
        return 0
      end
      verdict = plan.ok? ? "suggested" : "refused"
      line(result: { cop: args.fetch(0), syntax: plan.syntax_count, candidates: plan.candidates.size,
                     blockers: plan.rejections.size, verdict: verdict })
      plan.ok? ? 0 : 1
    end

    def fits(args, options) #: Integer
      raise ArgumentError, "fits takes FILE:LINE:COLUMN --keyword NAME" unless args.size == 1 && options[:keyword]
      raise ArgumentError, "fits only suggests values, omit --write" if options[:write]
      raise ArgumentError, "fits needs Steep's local types, omit --calls" if options[:calls]
      plan = Fits.new(options[:root].to_s, args.fetch(0), keyword: options[:keyword].to_s)
      plan.records.each { line(_1) }
      line(result: plan.result)
      plan.result[:verdict] ? 1 : 0
    end

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def merge_when(args, options) #: Integer
      raise ArgumentError, "merge-when takes FILE:LINE" unless args.size == 1
      raise ArgumentError, "merge-when needs Steep's expression types, omit --calls" if options[:calls]
      at = args.fetch(0)
      root = options[:root].to_s
      steep = SteepCalls.new(root)
      calls = steep.calls
      plan = MergeWhen.new(calls, Source.new(root, calls.ruby_paths), steep, at: at)
      plan.edits.each { line(edit: { path: _1.path, line: line_of(options, _1), kind: _1.why, text: _1.text }) }
      plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }) }
      result = { at: at, edits: plan.edits.size, blockers: plan.blockers.size } #: Hash[Symbol, untyped]
      result[:missing] = plan.missing.map(&:inspect) if plan.ok?
      written(plan, result, calls, options, "tydy merge-when #{quoted(at)}")
    end

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def extract_interface(args, options) #: Integer
      raise ArgumentError, "extract-interface takes METHOD PARAM _NAME" unless args.size == 3
      raise ArgumentError, "extract-interface only suggests a contract, omit --write" if options[:write]
      raise ArgumentError, "extract-interface needs Steep’s resolved signatures, omit --calls" if options[:calls]
      target = Target.parse(args.fetch(0))
      root = options[:root].to_s
      calls = SteepCalls.check(root)
      plan = ExtractInterface.new(calls, Source.new(root, calls.ruby_paths), target, param: args.fetch(1), name: args.fetch(2))
      result = { method: target.to_s, parameter: args.fetch(1), blockers: plan.blockers.size }
      unless plan.candidate
        plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }) }
        line(result: result.merge(verdict: "refused"))
        return 1
      end
      line(candidate: plan.candidate)
      plan.mappings.each { line(mapping: _1) }
      line(result: result.merge(verdict: "suggested", warning: "This broadens the contract. At the mapped calls refs and rename would follow the interface and lose the concrete implementation."))
      0
    end

    # Listing the values a case leaves to else is safe. Adding a when
    # would call === again and can make the fallback unreachable to Steep.
    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def preserve_object(args, options) #: Integer
      raise ArgumentError, "preserve-object takes one METHOD" unless args.size == 1
      raise ArgumentError, "preserve-object only suggests a change, omit --write" if options[:write]
      raise ArgumentError, "preserve-object needs live Steep types, omit --calls" if options[:calls]
      target = Target.parse(args.fetch(0))
      root = options[:root].to_s
      calls = SteepCalls.check(root)
      source = Source.new(root, calls.ruby_paths)
      hierarchy = Hierarchy.load(calls, root)
      rename = Rename.new(target, placeholder(target, "preserve_object"), calls: calls, hierarchy: hierarchy, source: source)
      plan = PreserveObject.new(rename, source, hierarchy)
      plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }.compact) }
      result = { method: target.to_s, blockers: plan.blockers.size }
      unless plan.ok? && plan.candidate
        line(result: result.merge(verdict: "refused"))
        return 1
      end
      line(candidate: plan.candidate)
      plan.sites.each { line(site: _1) }
      line(result: result.merge(verdict: "suggested", calls: plan.sites.size,
        warning: "The helper now depends on the whole object. Review side effects and exceptions as the reads move into the helper."))
      0
    end

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def fill_case(args, options) #: Integer
      raise ArgumentError, "fill-case takes FILE:LINE" unless args.size == 1
      raise ArgumentError, "fill-case only lists symbols, omit --write" if options[:write]
      raise ArgumentError, "fill-case needs Steep's expression types, omit --calls" if options[:calls]
      at = args.fetch(0)
      match = at.match(/\A(.+):(\d+)\z/) or raise ArgumentError, "the place is FILE:LINE"
      path = match[1].to_s
      number = match[2].to_i
      root = options[:root].to_s
      steep = SteepCalls.new(root)
      checked = steep.calls
      source = Source.new(root, checked.ruby_paths)
      cases = [] #: Array[Prism::CaseNode]
      if checked.ruby_paths.include?(path) && source.ruby_paths.include?(path) && source.tree(path).success?
        source.each_visit(path) do |visit|
          node = visit.node
          cases << node if node.is_a?(Prism::CaseNode) && node.location.start_line == number
        end
      end
      node = cases.first
      if cases.size != 1 || !node || !node.predicate
        line(blocker: { path: path, line: number, reason: "expected one case with a subject", fix: "select the case line of a case/when in a file Steep checks" })
      elsif !(values = steep.symbols_at(path, node.predicate.location))
        line(blocker: { path: path, line: number, reason: "the subject has no finite set of symbols", fix: "give it a literal union such as :paid | :open" })
      else
        conditions = node.conditions.flat_map { _1.conditions }
        literals = conditions.filter_map { _1.unescaped.to_sym if _1.is_a?(Prism::SymbolNode) }
        if conditions.size == literals.size
          missing = values - literals
          line(result: { at: at, missing: missing.map(&:inspect).sort, complete: missing.empty? })
          return 0
        end
        line(blocker: { path: path, line: number, reason: "a when is not a symbol literal", fix: "list the symbols explicitly in each when" })
      end
      line(result: { at: at, verdict: "refused" })
      1
    end

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    # @rbs command: String
    def inline_type(args, options, command) #: Integer
      extract = command == "extract-type"
      rename = command == "rename-type"
      expected = extract ? "FILE:LINE:COLUMN and NAME" : (rename ? "TYPE and NEW" : "TYPE")
      raise ArgumentError, "#{command} takes #{expected}" unless args.size == (extract || rename ? 2 : 1)
      raise ArgumentError, "#{command} needs Steep’s resolved signatures, omit --calls" if options[:calls]
      root = options[:root].to_s
      calls = SteepCalls.check(root, type_arguments: command == "inline-type")
      name = rename ? args.fetch(0) : args.fetch(-1)
      plan = TypeAlias.new(calls, Source.new(root, calls.ruby_paths), name: name, at: extract ? args.fetch(0) : nil, to: rename ? args.fetch(1) : nil)
      plan.candidates.each { |l, col| line(candidate: { path: args.fetch(0).sub(/:\d+:\d+\z/, ""), line: l, column: col }) }
      target = { type: name } #: Hash[Symbol, String]
      target[:to] = args.fetch(1) if rename
      signature_change(plan, calls, options, target, [command, *args])
    end

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def unify_overloads(args, options) #: Integer
      raise ArgumentError, "unify-overloads takes METHOD" unless args.size == 1
      raise ArgumentError, "unify-overloads needs Steep’s inferred types, omit --calls" if options[:calls]
      target = Target.parse(args.fetch(0))
      root = options[:root].to_s
      steep = SteepCalls.new(root)
      calls = steep.calls
      plan = UnifyOverloads.new(calls, Source.new(root, calls.ruby_paths), target, steep)
      signature_change(plan, calls, options, { method: target.to_s }, ["unify-overloads", *args])
    end

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def rename_type_param(args, options) #: Integer
      raise ArgumentError, "rename-type-param takes FILE:LINE:COLUMN and NEW" unless args.size == 2
      raise ArgumentError, "rename-type-param needs Steep’s resolved signatures, omit --calls" if options[:calls]
      root = options[:root].to_s
      calls = SteepCalls.check(root)
      at = args.fetch(0)
      to = args.fetch(1)
      plan = RenameTypeParam.new(calls, Source.new(root, calls.ruby_paths), at: at, to: to)
      signature_change(plan, calls, options, { at: at, to: to }, ["rename-type-param", *args])
    end

    # @rbs plan: TypeAlias | UnifyOverloads | RenameTypeParam
    # @rbs calls: Calls
    # @rbs options: Hash[Symbol, untyped]
    # @rbs target: Hash[Symbol, String]
    # @rbs args: Array[String]
    def signature_change(plan, calls, options, target, args) #: Integer
      root = options[:root].to_s
      plan.edits.each do |edit|
        column = plan.column(edit) if plan.is_a?(RenameTypeParam)
        line(edit: { path: edit.path, line: line_of(options, edit), column: column, kind: edit.why, text: edit.text }.compact)
      end
      plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }) }
      result = target.merge(edits: plan.edits.size, blockers: plan.blockers.size)
      unless plan.ok? && options[:write]
        line(result: result.merge(verdict: plan.ok? ? "possible" : "refused"))
        return plan.ok? ? 0 : 1
      end
      before = plan.write
      keep = false
      begin
        steep = SteepCalls.new(root)
        after = steep.calls(type_arguments: args.first == "inline-type")
        differences = plan.is_a?(UnifyOverloads) ? plan.differences(after, steep) : plan.differences(after)
        if differences.empty?
          keep = true
          line(result: result.merge(verdict: "written", proof: "checked", command: (["tydy", *args].map { quoted(_1) }.join(" "))))
          0
        else
          put_back_report(result, differences, calls, after)
          3
        end
      ensure
        before.each { |file, text| File.binwrite(File.join(root, file), text) } unless keep
      end
    end

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def refs(args, options) #: Integer
      return refs_each(args, options) if options[:each]
      raise ArgumentError, "refs takes one METHOD" unless args.size == 1
      target = Target.parse(args.first.to_s)
      references(plan(target, placeholder(target, "refs"), options), options)
    end

    # The lines of one method's references, and its exit status.
    # @rbs plan: Rename
    # @rbs options: Hash[Symbol, untyped]
    def references(plan, options) #: Integer
      plan.require_found
      plan.edits.reject { _1.why == "signature keyword" }.each { line(reference: { path: _1.path, line: line_of(options, _1), kind: _1.why }) }
      report(plan, false)
      line(result: { method: plan.asked, family: plan.family, references: plan.edits.size, elsewhere: plan.left,
                     blockers: plan.blockers.size, assumptions: plan.assumptions.size, complete: plan.renamable? })
      plan.renamable? ? 0 : 1
    end

    # `refs --each FILE` answers every method of FILE, one a line, or of
    # stdin for `-`. A caller that asks about every def of an app ran one
    # process a method, and each read the calls, the RBS, and the sources
    # again; here they are read once. Each method gives one line, in the
    # order asked: its exit status and the lines `refs METHOD` prints for
    # it, so one that fails does not stop the others.
    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def refs_each(args, options) #: Integer
      raise ArgumentError, "refs --each reads the methods from FILE, so it takes no METHOD" unless args.empty?
      file = options[:each].to_s
      names = (file == "-" ? $stdin.read : File.read(file)).to_s.lines.map(&:strip).reject(&:empty?)
      calls = load_calls(options)
      root = options[:root].to_s
      hierarchy = Hierarchy.load(calls, root)
      source = Source.new(root, calls.ruby_paths)
      out = @out
      names.map do |name|
        buffer = StringIO.new
        @out = buffer
        record = { method: name } #: Hash[Symbol, untyped]
        begin
          target = Target.parse(name)
          record[:exit] = references(rename_plan(target, placeholder(target, "refs"), options, calls, hierarchy, source), options)
        rescue ArgumentError, Error => e
          record.merge!(exit: 2, error: e.message)
        rescue StandardError => e
          record.merge!(exit: 1, error: "#{e.class}: #{e.message}")
        end
        record[:lines] = buffer.string.lines.map { JSON.parse(_1) }
        out.puts JSON.generate(record)
        record[:exit].zero? ? 0 : 1
      end.max || 0
    ensure
      @out = out if out
    end

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def rename(args, options) #: Integer
      raise ArgumentError, "rename takes METHOD and NEW" unless args.size == 2
      target = Target.parse(args.fetch(0))
      new_name = args.fetch(1)
      before_calls = load_calls(options)
      plan = plan(target, new_name, options, before_calls)
      plan.require_edits
      locations = [] #: Array[String]
      plan.edits.each do |edit|
        number = line_of(options, edit)
        locations << "#{edit.path}:#{number}"
        line(edit: { path: edit.path, line: number, kind: edit.why, text: edit.text })
      end
      if (file = options[:premises])
        Premises.new(plan.family + plan.twins, locations).review(file).each { line(_1) }
      end
      plan.moves.each { |from, to| line(move: { from: from, to: to }) }
      report(plan, true)
      result = { method: target.to_s, to: new_name, family: plan.family + plan.twins, edits: plan.edits.size, elsewhere: plan.left,
                 blockers: plan.blockers.size, assumptions: plan.assumptions.size } #: Hash[Symbol, untyped]
      result[:moves] = plan.moves.size unless plan.moves.empty?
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
      after_templates, differences = compiled_again(plan, options)
      if after_templates && (stale = after_templates.stale(options[:root].to_s)).any?
        # The plain file's calls miss what the notes gave, so every call
        # there would differ; the cause is the one line to print.
        stale.each do |path, reason|
          difference = ["the noted text of #{path} after the write: #{reason}", 1, 0] #: [String, Integer, Integer]
          differences << difference
        end
      elsif after_templates || differences.empty?
        # A failed compile leaves only plain calls to compare with the
        # noted ones. Keep the failure itself as the reason to put back.
        after_calls = after_templates.merge(after_calls, options[:root].to_s) if after_templates
        differences += Sameness.new(before_calls, after_calls, plan).differences
      end
      if differences.empty?
        line(result: result.merge(verdict: "written", proof: options[:members] || plan.by_interface? || plan.apart_calls? ? "checked" : "proven", input: input,
                                  command: (["tydy", "rename", target.to_s, new_name] + (options[:members] ? ["--members"] : [])).join(" ")))
        0
      else
        plan.put_back(before)
        put_back_report(result, differences, before_calls, after_calls)
        3
      end
    end

    # A write that changes a template, or a file whose calls came from a
    # noted text, is checked on the folder written again after it, the same
    # way as the project's Ruby. The folder after the write is nil when it
    # was not needed or could not be read; a failure is a difference, so
    # the files go back, like any other.
    # @rbs plan: Rename
    # @rbs options: Hash[Symbol, untyped]
    def compiled_again(plan, options) #: [Templates?, Array[[String, Integer, Integer]]]
      before = @templates or return [nil, []]
      templated = plan.edits.any? { _1.why == "template call" }
      return [nil, []] unless templated || before.usable(options[:root].to_s).any?
      _, err, status = Open3.capture3(*options[:compile], chdir: options[:root].to_s)
      return [nil, [["#{options[:compile].join(" ")} failed after the write: #{err.lines.last.to_s.strip}", 1, 0]]] unless status.success?
      after = Templates.read(options[:templates])
      return [after, []] unless templated
      [after, Sameness.new(before.calls, after.calls, plan, forwards: [before.forwards, after.forwards]).differences]
    rescue Error => e
      [nil, [["the templates folder after the write: #{e.message}", 1, 0]]]
    end



    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def inline(args, options) #: Integer
      raise ArgumentError, "inline takes one METHOD" unless args.size == 1
      target = Target.parse(args.fetch(0))
      before_calls = load_calls(options)
      root = options[:root].to_s
      source = Source.new(root, before_calls.ruby_paths)
      rename = Rename.new(target, placeholder(target, "inline"), calls: before_calls, hierarchy: Hierarchy.load(before_calls, root),
                          source: source, strict: options[:strict] == true)
      plan = Inline.new(rename, source)
      plan.edits.each { line(edit: { path: _1.path, line: line_of(options, _1), kind: _1.why, text: _1.text }) }
      plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }.compact) }
      plan.assumptions.each { line(assumption: { path: _1.path, line: _1.line, reason: _1.reason }) }
      result = { method: target.to_s, calls: plan.calls, blockers: plan.blockers.size } #: Hash[Symbol, untyped]
      unless plan.inlinable?
        line(result: result.merge(verdict: "refused"))
        return 1
      end
      unless options[:write]
        line(result: result.merge(verdict: "inlinable"))
        return 0
      end
      raise ArgumentError, "--write runs the checker again after the write, so it does not take --calls" if options[:calls]
      before = plan.write
      after_calls = Calls.check(root, command: options[:checker])
      differences = settled(before_calls, after_calls, target)
      if differences.empty?
        line(result: result.merge(verdict: "written", proof: "checked", command: ["tydy", "inline", target.to_s].join(" ")))
        0
      else
        before.each { |file, text| File.binwrite(File.join(root, file), text) }
        put_back_report(result, differences, before_calls, after_calls)
        3
      end
    end

    # A change of one method's shape that keeps every call: the plan comes
    # from the block, and after the write every call reaches what it
    # reached, no call loses its type, and every diagnostic stays.
    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    # @rbs command: String
    # @rbs extra: Array[String]
    # @rbs calls: Calls?
    # @rbs &block: (Rename, Source, Hierarchy, Array[String]) -> Plan
    def change(args, options, command, extra, calls = nil, &block) #: Integer
      raise ArgumentError, "#{command} takes #{['METHOD', *extra].join(' ')}" unless args.size == 1 + extra.size
      target = Target.parse(args.fetch(0))
      before_calls = calls || load_calls(options)
      root = options[:root].to_s
      source = Source.new(root, before_calls.ruby_paths)
      hierarchy = Hierarchy.load(before_calls, root)
      rename = Rename.new(target, placeholder(target, command.tr("-", "_")), calls: before_calls, hierarchy: hierarchy,
                          source: source, strict: options[:strict] == true)
      plan = block.call(rename, source, hierarchy, args.drop(1))
      plan.edits.each { line(edit: { path: _1.path, line: line_of(options, _1), kind: _1.why, text: _1.text }) }
      plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }.compact) }
      plan.assumptions.each { line(assumption: { path: _1.path, line: _1.line, reason: _1.reason }) }
      result = { method: target.to_s, edits: plan.edits.size, blockers: plan.blockers.size } #: Hash[Symbol, untyped]
      unless plan.ok?
        line(result: result.merge(verdict: "refused"))
        return 1
      end
      unless options[:write]
        line(result: result.merge(verdict: "possible"))
        return 0
      end
      raise ArgumentError, "--write runs the checker again after the write, so it does not take --calls" if options[:calls]
      before = plan.write
      begin
        after_calls = calls ? SteepCalls.new(root).calls : Calls.check(root, command: options[:checker])
        differences = case plan
        when InlineCall, UseMethod, InlineParam, RequireKeyword, OmitDefault, Instance
          plan.differences(after_calls)
        else
          unchanged(before_calls, after_calls, target, plan.removed)
        end
        if plan.is_a?(Delete) && Hierarchy.load(after_calls, root).requires_definition?(target)
          differences << ["missing implementation of #{target} required by RBS", 0, 1]
        end
      rescue StandardError
        before.each { |file, text| File.binwrite(File.join(root, file), text) }
        raise
      end
      if differences.empty?
        line(result: result.merge(verdict: "written", proof: "checked", command: (["tydy", command, *args] + (options[:type] ? ["--type", options[:type].to_s] : []) + (options[:as] ? ["--as", options[:as].to_s] : [])).map { quoted(_1) }.join(" ")))
        0
      else
        before.each { |file, text| File.binwrite(File.join(root, file), text) }
        put_back_report(result, differences, before_calls, after_calls)
        3
      end
    end

    # The return type comes from Steep's typing of the body, which only
    # Steep gives today, so annotate runs Steep whatever --checker says.
    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def annotate(args, options) #: Integer
      raise ArgumentError, "annotate takes METHOD" unless args.size == 1
      steep = SteepCalls.new(options[:root].to_s)
      change(args, options, "annotate", [], steep.calls) { |r, s, h, _| Annotate.new(r, s, h, types: steep) }
    end

    # An argument a shell would split or expand, such as a default of
    # `"box"`, is quoted, so the command replays as printed. A method name
    # is left as written.
    # @rbs word: String
    def quoted(word) #: String
      word.match?(/[\s"'$`;|&()<>\\]/) ? Shellwords.escape(word) : word
    end

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def drop_assertion(args, options) #: Integer
      raise ArgumentError, "drop-assertion takes FILE:LINE" unless args.size == 1
      checked_local(args.fetch(0), options)
    end

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def split_local(args, options) #: Integer
      raise ArgumentError, "split-local takes FILE:LINE and NAME" unless args.size == 2
      checked_local(args.fetch(0), options, args.fetch(1))
    end

    # @rbs at: String
    # @rbs options: Hash[Symbol, untyped]
    # @rbs name: String?
    def checked_local(at, options, name = nil) #: Integer
      command = name ? "split-local" : "drop-assertion"
      raise ArgumentError, "#{command} needs Steep's local types, omit --calls" if options[:calls]
      match = at.match(/\A(.+):(\d+)\z/) or raise ArgumentError, "the place is FILE:LINE"
      path = match[1].to_s
      root = options[:root].to_s
      steep = SteepCalls.new(root)
      before = steep.calls
      source = Source.new(root, before.ruby_paths)
      plan = if name
        SplitLocal.new(source, path, match[2].to_i, steep, before, name: name)
      else
        DropAssertion.new(source, path, match[2].to_i, steep, before)
      end
      plan.edits.each { line(edit: { path: path, line: line_of(options, _1), kind: _1.why, text: _1.text }) }
      plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }) }
      result = { local: plan.name, at: at, edits: plan.edits.size, blockers: plan.blockers.size } #: Hash[Symbol, untyped]
      result[:to] = name if name
      unless plan.ok? && options[:write]
        line(result: result.merge(verdict: plan.ok? ? "possible" : "refused"))
        return plan.ok? ? 0 : 1
      end
      original = source.text(path)
      keep = false
      begin
        plan.write
        check = SteepCalls.new(root)
        after = check.calls
        changes = plan.differences(after, check)
        unless changes.empty?
          put_back_report(result, changes, before, after)
          return 3
        end
        line(result: result.merge(verdict: "written", proof: "checked", command: ["tydy", command, at, name].compact.map { quoted(_1) }.join(" ")))
        keep = true
        0
      ensure
        File.binwrite(File.join(root, path), original) unless keep
      end
    end

    # A local has no calls of its own, so the check after the write is the
    # one a constant gets: no call loses its type and every diagnostic stays.
    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def inline_local(args, options) #: Integer
      raise ArgumentError, "inline-local takes FILE:LINE" unless args.size == 1
      match = args.fetch(0).match(/\A(.+):(\d+)\z/) or raise ArgumentError, "the place is FILE:LINE, not #{args[0]}"
      root = options[:root].to_s
      before_calls = load_calls(options)
      plan = InlineLocal.new(Source.new(root, before_calls.ruby_paths), match[1].to_s, match[2].to_i)
      plan.edits.each { line(edit: { path: _1.path, line: line_of(options, _1), kind: _1.why, text: _1.text }) }
      plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }.compact) }
      result = { local: plan.name, at: args.fetch(0), edits: plan.edits.size, blockers: plan.blockers.size } #: Hash[Symbol, untyped]
      written(plan, result, before_calls, options, ["tydy", "inline-local", *args].join(" "))
    end

# @rbs args: Array[String]
# @rbs options: Hash[Symbol, untyped]
    def inline_constant(args, options) #: Integer
      raise ArgumentError, "inline-constant takes CONSTANT" unless args.size == 1
      root = options[:root].to_s
      before_calls = load_calls(options)
      plan = InlineConstant.new(before_calls, Source.new(root, before_calls.ruby_paths), Hierarchy.load(before_calls, root), old: args.fetch(0))
      plan.edits.each { line(edit: { path: _1.path, line: line_of(options, _1), kind: _1.why, text: _1.text }) }
      plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }.compact) }
      result = { constant: plan.target, edits: plan.edits.size, blockers: plan.blockers.size } #: Hash[Symbol, untyped]
      written(plan, result, before_calls, options, ["tydy", "inline-constant", *args].join(" "))
    end

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def move_constant(args, options) #: Integer
      raise ArgumentError, "move-constant takes CONSTANT and CLASS" unless args.size == 2
      root = options[:root].to_s
      before_calls = load_calls(options)
      plan = MoveConstant.new(before_calls, Source.new(root, before_calls.ruby_paths), Hierarchy.load(before_calls, root), old: args.fetch(0), to: args.fetch(1))
      plan.edits.each { line(edit: { path: _1.path, line: line_of(options, _1), kind: _1.why, text: _1.text }) }
      plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }.compact) }
      plan.assumptions.each { line(assumption: { path: _1.path, line: _1.line, reason: _1.reason }) }
      result = { constant: plan.target, to: plan.moved, edits: plan.edits.size, blockers: plan.blockers.size } #: Hash[Symbol, untyped]
      written(plan, result, before_calls, options, ["tydy", "move-constant", *args].join(" "))
    end

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def extract_constant(args, options) #: Integer
      raise ArgumentError, "extract-constant takes FILE:LINE, TEXT, and NAME" unless args.size == 3
      match = args.fetch(0).match(/\A(.+):(\d+)\z/) or raise ArgumentError, "the place is FILE:LINE, not #{args[0]}"
      root = options[:root].to_s
      before_calls = load_calls(options)
      plan = ExtractConstant.new(before_calls, Source.new(root, before_calls.ruby_paths), Hierarchy.load(before_calls, root),
                                 path: match[1].to_s, line: match[2].to_i, text: args.fetch(1), new: args.fetch(2))
      plan.edits.each { line(edit: { path: _1.path, line: line_of(options, _1), kind: _1.why, text: _1.text }) }
      plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }.compact) }
      result = { constant: plan.target, at: args.fetch(0), edits: plan.edits.size, blockers: plan.blockers.size } #: Hash[Symbol, untyped]
      written(plan, result, before_calls, options, ["tydy", "extract-constant", *args].map { quoted(_1) }.join(" "))
    end

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def data_keywords(args, options) #: Integer
      raise ArgumentError, "data-keywords takes FILE:LINE" unless args.size == 1
      checked = load_calls(options)
      source = Source.new(options[:root].to_s, checked.ruby_paths)
      plan = DataKeywords.new(checked, source, at: args.fetch(0))
      plan.edits.each { line(edit: { path: _1.path, line: line_of(options, _1), kind: _1.why, text: _1.text }) }
      plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }) }
      result = { at: args.fetch(0), edits: plan.edits.size, blockers: plan.blockers.size } #: Hash[Symbol, untyped]
      written(plan, result, checked, options, "tydy data-keywords #{quoted(args.fetch(0))}")
    end

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def block(args, options) #: Integer
      raise ArgumentError, "block takes FILE:LINE and NAME" unless args.size == 2
      match = args.fetch(0).match(/\A(.+):(\d+)\z/) or raise ArgumentError, "the place is FILE:LINE, not #{args[0]}"
      root = options[:root].to_s
      before_calls = load_calls(options)
      source = Source.new(root, before_calls.ruby_paths)
      plan = ExpandBlock.new(before_calls, source, Hierarchy.load(before_calls, root), path: match[1].to_s, line: match[2].to_i, name: args.fetch(1))
      plan.edits.each { line(edit: { path: _1.path, line: line_of(options, _1), kind: _1.why, text: _1.text }) }
      plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }.compact) }
      result = { block: args.fetch(1), at: args.fetch(0), edits: plan.edits.size, blockers: plan.blockers.size } #: Hash[Symbol, untyped]
      written(plan, result, before_calls, options, ["tydy", "block", *args].join(" "))
    end

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def extract_local(args, options) #: Integer
      raise ArgumentError, "extract-local takes FILE:LINE, TEXT, and NAME" unless args.size == 3
      match = args.fetch(0).match(/\A(.+):(\d+)\z/) or raise ArgumentError, "the place is FILE:LINE, not #{args[0]}"
      root = options[:root].to_s
      before_calls = load_calls(options)
      plan = ExtractLocal.new(Source.new(root, before_calls.ruby_paths), match[1].to_s, match[2].to_i, text: args.fetch(1), name: args.fetch(2))
      plan.edits.each { line(edit: { path: _1.path, line: line_of(options, _1), kind: _1.why, text: _1.text }) }
      plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }.compact) }
      result = { local: plan.name, at: args.fetch(0), edits: plan.edits.size, blockers: plan.blockers.size } #: Hash[Symbol, untyped]
      written(plan, result, before_calls, options, ["tydy", "extract-local", *args].map { quoted(_1) }.join(" "))
    end

    # A pull-up and a push-down are checked like a move: every call reaches
    # what it reached, with the method's calls now reaching it in its new class.
    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    # @rbs down: bool
    # @rbs static: bool
    def pull_up(args, options, down: false, static: false) #: Integer
      command = down ? "push-down" : (static ? "static" : "pull-up")
      raise ArgumentError, down ? "push-down takes METHOD and SUBCLASS" : "#{command} takes METHOD" unless args.size == (down ? 2 : 1)
      target = Target.parse(args.fetch(0))
      before_calls = load_calls(options)
      root = options[:root].to_s
      source = Source.new(root, before_calls.ruby_paths)
      hierarchy = Hierarchy.load(before_calls, root)
      rename = Rename.new(target, placeholder(target, command.tr("-", "_")), calls: before_calls, hierarchy: hierarchy,
                          source: source, strict: options[:strict] == true)
      plan = if down
        PushDown.new(rename, before_calls, source, hierarchy, subclass: args.fetch(1))
      elsif static
        Static.new(rename, before_calls, source, hierarchy)
      else
        PullUp.new(rename, before_calls, source, hierarchy)
      end
      plan.edits.each { line(edit: { path: _1.path, line: line_of(options, _1), kind: _1.why, text: _1.text }) }
      plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }.compact) }
      plan.assumptions.each { line(assumption: { path: _1.path, line: _1.line, reason: _1.reason }) }
      result = { method: target.to_s, to: plan.to.empty? ? nil : plan.moved, blockers: plan.blockers.size }.compact #: Hash[Symbol, untyped]
      unless plan.movable?
        line(result: result.merge(verdict: "refused"))
        return 1
      end
      unless options[:write]
        line(result: result.merge(verdict: "possible"))
        return 0
      end
      raise ArgumentError, "--write runs the checker again after the write, so it does not take --calls" if options[:calls]
      before = plan.write
      after_calls = Calls.check(root, command: options[:checker])
      moved = Moved.new(before_calls, after_calls, target.to_s, plan.moved, same: plan.is_a?(PullUp) ? plan.equivalents : {})
      if moved.same?
        line(result: result.merge(verdict: "written", proof: "checked", command: ["tydy", command, *args].join(" ")))
        0
      else
        before.each { |file, text| File.binwrite(File.join(root, file), text) }
        put_back_report(result, moved.differences, before_calls, after_calls)
        3
      end
    end

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def rename_ivar(args, options) #: Integer
      raise ArgumentError, "rename-ivar takes CLASS, @OLD, and @NEW" unless args.size == 3
      root = options[:root].to_s
      before_calls = load_calls(options)
      plan = RenameIvar.new(before_calls, Source.new(root, before_calls.ruby_paths), Hierarchy.load(before_calls, root),
                            owner: args.fetch(0), old: args.fetch(1), new: args.fetch(2))
      plan.edits.each { line(edit: { path: _1.path, line: line_of(options, _1), kind: _1.why, text: _1.text }) }
      plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }) }
      line(assumption: { path: "", line: 0, reason: plan.assumption }) if plan.ok?
      result = { class: args.fetch(0), from: args.fetch(1), to: args.fetch(2), edits: plan.edits.size, blockers: plan.blockers.size } #: Hash[Symbol, untyped]
      written(plan, result, before_calls, options, ["tydy", "rename-ivar", *args].join(" "))
    end

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def encapsulate(args, options) #: Integer
      raise ArgumentError, "encapsulate takes CLASS and @NAME" unless args.size == 2
      root = options[:root].to_s
      before_calls = load_calls(options)
      plan = Encapsulate.new(before_calls, Source.new(root, before_calls.ruby_paths), Hierarchy.load(before_calls, root),
                             owner: args.fetch(0), ivar: args.fetch(1))
      plan.edits.each { line(edit: { path: _1.path, line: line_of(options, _1), kind: _1.why, text: _1.text }) }
      plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }.compact) }
      result = { reader: plan.reader, edits: plan.edits.size, blockers: plan.blockers.size } #: Hash[Symbol, untyped]
      written(plan, result, before_calls, options, ["tydy", "encapsulate", *args].join(" "))
    end

    # Moved methods are checked like a pull-up: every call reaches what it
    # reached, with each moved method now declared in the module.
    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def extract_module(args, options) #: Integer
      raise ArgumentError, "extract-module takes CLASS, NAME, and METHODS" unless args.size == 3
      root = options[:root].to_s
      before_calls = load_calls(options)
      source = Source.new(root, before_calls.ruby_paths)
      hierarchy = Hierarchy.load(before_calls, root)
      owner = "::" + args.fetch(0).delete_prefix("::")
      renames = args.fetch(2).split(",").map do |m|
        target = Target.parse("#{owner}##{m}")
        Rename.new(target, placeholder(target, "extract_module"), calls: before_calls, hierarchy: hierarchy, source: source,
                   strict: options[:strict] == true)
      end
      plan = ExtractModule.new(renames, before_calls, source, hierarchy, name: args.fetch(1))
      plan.edits.each { line(edit: { path: _1.path, line: line_of(options, _1), kind: _1.why, text: _1.text }) }
      plan.created.each_key { line(create: { path: _1 }) }
      plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }.compact) }
      result = { module: plan.name.delete_prefix("::"), methods: renames.size, edits: plan.edits.size, blockers: plan.blockers.size } #: Hash[Symbol, untyped]
      unless plan.ok?
        line(result: result.merge(verdict: "refused"))
        return 1
      end
      unless options[:write]
        line(result: result.merge(verdict: "possible"))
        return 0
      end
      raise ArgumentError, "--write runs the checker again after the write, so it does not take --calls" if options[:calls]
      before = plan.write
      after_calls = Calls.check(root, command: options[:checker])
      first = renames.fetch(0).target.to_s
      moved = Moved.new(before_calls, after_calls, first, first, same: plan.equivalents, added: plan.added)
      if moved.same?
        line(result: result.merge(verdict: "written", proof: "checked", command: ["tydy", "extract-module", *args].join(" ")))
        0
      else
        plan.put_back(before)
        put_back_report(result, moved.differences, before_calls, after_calls)
        3
      end
    end

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def split(args, options) #: Integer
      raise ArgumentError, "split takes CLASS, NEW_FILE, and MEMBERS" unless args.size == 3
      root = options[:root].to_s
      before_calls = load_calls(options)
      source = Source.new(root, before_calls.ruby_paths)
      plan = Split.new(before_calls, source, Hierarchy.load(before_calls, root), owner: args.fetch(0), file: args.fetch(1), members: args.fetch(2), from: options[:in])
      plan.edits.each { line(edit: { path: _1.path, line: line_of(options, _1), kind: _1.why, text: _1.text }) }
      plan.created.each_key { line(create: { path: _1 }) }
      plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }.compact) }
      plan.assumptions.each { line(assumption: { path: _1.path, line: _1.line, reason: _1.reason }) }
      result = { class: args.fetch(0).delete_prefix("::"), file: plan.file, members: plan.moved.size, edits: plan.edits.size,
                 blockers: plan.blockers.size, assumptions: plan.assumptions.size } #: Hash[Symbol, untyped]
      unless plan.ok?
        line(result: result.merge(verdict: "refused"))
        return 1
      end
      unless options[:write]
        line(result: result.merge(verdict: "possible"))
        return 0
      end
      raise ArgumentError, "--write runs the checker again after the write, so it does not take --calls" if options[:calls]
      before = plan.write
      begin
        after_calls = Calls.check(root, command: options[:checker])
        differences = plan.differences(after_calls)
      rescue StandardError
        plan.put_back(before)
        raise
      end
      if differences.empty?
        line(result: result.merge(verdict: "written", proof: "checked", command: ["tydy", "split", *args, *["--in", options[:in]].take(options[:in] ? 2 : 0)].map { quoted(_1.to_s) }.join(" ")))
        0
      else
        plan.put_back(before)
        put_back_report(result, differences, before_calls, after_calls)
        3
      end
    end

    # A class's rename is checked like a constant's, and a put back also
    # moves the files back.
    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def rename_class(args, options) #: Integer
      raise ArgumentError, "class takes OLD and NEW" unless args.size == 2
      root = options[:root].to_s
      before_calls = load_calls(options)
      old = args.fetch(0).delete_prefix("::")
      new = args.fetch(1).delete_prefix("::")
      new = new.split("::").last.to_s if new.rpartition("::").first == old.rpartition("::").first
      source = Source.new(root, before_calls.ruby_paths)
      hierarchy = Hierarchy.load(before_calls, root)
      nested = new.include?("::")
      raise ArgumentError, "a class goes into a namespace with move-file for its files, not with --move-file" if nested && options[:move_file]
      plan = nested ? NestClass.new(before_calls, source, hierarchy, old: old, new: new) :
        RenameClass.new(before_calls, source, hierarchy, old: old, new: new, move: options[:move_file] == true)
      plan.edits.each { line(edit: { path: _1.path, line: line_of(options, _1), kind: _1.why, text: _1.text }) }
      plan.renames.each { |from, to| line(move: { from: from, to: to }) }
      plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }.compact) }
      result = { class: plan.target, edits: plan.edits.size, moves: plan.renames.size, blockers: plan.blockers.size } #: Hash[Symbol, untyped]
      unless plan.ok?
        line(result: result.merge(verdict: "refused"))
        return 1
      end
      unless options[:write]
        line(result: result.merge(verdict: "possible"))
        return 0
      end
      raise ArgumentError, "--write runs the checker again after the write, so it does not take --calls" if options[:calls]
      before = plan.write
      after_calls = Calls.check(root, command: options[:checker])
      differences = plan.differences(before_calls, after_calls)
      if differences.empty?
        command = ["tydy", "class", *args] + (options[:move_file] ? ["--move-file"] : [])
        line(result: result.merge(verdict: "written", proof: nested ? "checked" : "proven", command: command.join(" ")))
        0
      else
        plan.put_back(before)
        put_back_report(result, differences, before_calls, after_calls)
        3
      end
    end

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def move_file(args, options) #: Integer
      raise ArgumentError, "move-file takes FILE... and FOLDER" if args.size < 2
      root = options[:root].to_s
      before_calls = load_calls(options)
      *files, folder = args
      plan = MoveFile.new(before_calls, Source.new(root, before_calls.ruby_paths), files: files, folder: folder.to_s)
      plan.edits.each { line(edit: { path: _1.path, line: line_of(options, _1), kind: _1.why, text: _1.text }) }
      plan.moves.each { |from, to| line(move: { from: from, to: to }) }
      plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }.compact) }
      plan.assumptions.each { line(assumption: { path: _1.path, line: _1.line, reason: _1.reason }) }
      result = { folder: folder, edits: plan.edits.size, moves: plan.moves.size, blockers: plan.blockers.size, assumptions: plan.assumptions.size } #: Hash[Symbol, untyped]
      unless plan.ok? && (!options[:strict] || plan.assumptions.empty?)
        line(result: result.merge(verdict: "refused"))
        return 1
      end
      unless options[:write]
        line(result: result.merge(verdict: "possible"))
        return 0
      end
      raise ArgumentError, "--write runs the checker again after the write, so it does not take --calls" if options[:calls]
      before = plan.write
      after_calls = Calls.check(root, command: options[:checker])
      differences = plan.differences(before_calls, after_calls)
      if differences.empty?
        line(result: result.merge(verdict: "written", proof: "checked", command: ["tydy", "move-file", *args].join(" ")))
        0
      else
        plan.put_back(before)
        put_back_report(result, differences, before_calls, after_calls)
        3
      end
    end

    # A delete of a class is checked like a delete of a method: no call lost
    # its type, and every diagnostic outside the removed code stays.
    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def delete_class(args, options) #: Integer
      raise ArgumentError, "delete-class takes NAME" unless args.size == 1
      root = options[:root].to_s
      before_calls = load_calls(options)
      plan = DeleteClass.new(before_calls, Source.new(root, before_calls.ruby_paths), Hierarchy.load(before_calls, root), old: args.fetch(0))
      plan.edits.each { line(edit: { path: _1.path, line: line_of(options, _1), kind: _1.why, text: _1.text }) }
      plan.gone.each { line(remove: { path: _1 }) }
      plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }.compact) }
      result = { class: plan.target, edits: plan.edits.size, removes: plan.gone.size, blockers: plan.blockers.size } #: Hash[Symbol, untyped]
      unless plan.ok?
        line(result: result.merge(verdict: "refused"))
        return 1
      end
      unless options[:write]
        line(result: result.merge(verdict: "possible"))
        return 0
      end
      raise ArgumentError, "--write runs the checker again after the write, so it does not take --calls" if options[:calls]
      removed = plan.removed
      before = plan.write
      after_calls = Calls.check(root, command: options[:checker])
      differences = unchanged(before_calls, after_calls, nil, removed)
      if differences.empty?
        line(result: result.merge(verdict: "written", proof: "checked", command: ["tydy", "delete-class", *args].join(" ")))
        0
      else
        plan.put_back(before)
        put_back_report(result, differences, before_calls, after_calls)
        3
      end
    end

    # @rbs plan: InlineLocal | Constant | Encapsulate | RenameIvar | ExpandBlock | DataKeywords | MergeWhen
    # @rbs result: Hash[Symbol, untyped]
    # @rbs before_calls: Calls
    # @rbs options: Hash[Symbol, untyped]
    # @rbs command: String
    def written(plan, result, before_calls, options, command) #: Integer
      unless plan.ok?
        line(result: result.merge(verdict: "refused"))
        return 1
      end
      unless options[:write]
        line(result: result.merge(verdict: "possible"))
        return 0
      end
      raise ArgumentError, "--write runs the checker again after the write, so it does not take --calls" if options[:calls]
      root = options[:root].to_s
      before = plan.write
      begin
        if plan.is_a?(MergeWhen)
          steep = SteepCalls.new(root)
          after_calls = steep.calls
          differences = plan.differences(after_calls, steep)
        else
          after_calls = Calls.check(root, command: options[:checker])
          differences = (plan.is_a?(DataKeywords) || plan.is_a?(RenameIvar)) ? plan.differences(after_calls) : unchanged(before_calls, after_calls, nil)
        end
        if plan.is_a?(Encapsulate) && !plan.reader_defined?(after_calls)
          differences << ["missing private reader #{plan.reader} or its signature", 0, 1]
        end
      rescue StandardError
        before.each { |file, text| File.binwrite(File.join(root, file), text) }
        raise
      end
      if differences.empty?
        line(result: result.merge(verdict: "written", proof: "checked", command: command))
        0
      else
        before.each { |file, text| File.binwrite(File.join(root, file), text) }
        # Knowing the block takes one argument does not establish its type.
        if plan.is_a?(ExpandBlock) && differences.any? { |key, a, b| key == "untyped call" && b > a }
          name = result.fetch(:block).to_s.delete_prefix(":").delete_prefix("&:")
          result = result.merge(fix: "check the type yielded to the block before calling #{name} on it")
        end
        put_back_report(result, differences, before_calls, after_calls)
        3
      end
    end

    # A constant has no calls in the calls JSON, so the check after the
    # write is that no call lost its type and every diagnostic stays: a
    # reference left behind is an unknown constant.
    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def constant(args, options) #: Integer
      raise ArgumentError, "constant takes OLD and NEW" unless args.size == 2
      root = options[:root].to_s
      before_calls = load_calls(options)
      source = Source.new(root, before_calls.ruby_paths)
      plan = Constant.new(before_calls, source, Hierarchy.load(before_calls, root), old: args.fetch(0), new: args.fetch(1))
      plan.edits.each { line(edit: { path: _1.path, line: line_of(options, _1), kind: _1.why, text: _1.text }) }
      plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }.compact) }
      result = { constant: plan.target, edits: plan.edits.size, blockers: plan.blockers.size } #: Hash[Symbol, untyped]
      written(plan, result, before_calls, options, ["tydy", "constant", *args].join(" "))
    end

    # No call of the method is lost or added, no call lost its type, and
    # every diagnostic stays.
    # @rbs before: Calls
    # @rbs after: Calls
    # @rbs target: Target?
    # @rbs removed: Hash[String, Range[Integer]]
    def unchanged(before, after, target, removed = {}) #: Array[[String, Integer, Integer]]
      a = loose_keys(before, target, removed)
      b = loose_keys(after, target)
      (a.keys | b.keys).filter_map do |k|
        [k, a[k].to_i, b[k].to_i] if b[k].to_i > a[k].to_i || (a[k].to_i > b[k].to_i && !k.end_with?(" call"))
      end
    end

    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def move(args, options) #: Integer
      raise ArgumentError, "move takes METHOD and PARAM" unless args.size == 2
      target = Target.parse(args.fetch(0))
      before_calls = load_calls(options)
      root = options[:root].to_s
      source = Source.new(root, before_calls.ruby_paths)
      hierarchy = Hierarchy.load(before_calls, root)
      rename = Rename.new(target, placeholder(target, "move"), calls: before_calls, hierarchy: hierarchy,
                          source: source, strict: options[:strict] == true)
      plan = Move.new(rename, before_calls, source, hierarchy, param: args.fetch(1), name: options[:as])
      plan.edits.each { line(edit: { path: _1.path, line: line_of(options, _1), kind: _1.why, text: _1.text }) }
      plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }.compact) }
      plan.assumptions.each { line(assumption: { path: _1.path, line: _1.line, reason: _1.reason }) }
      result = { method: target.to_s, to: plan.to.empty? ? nil : plan.moved, calls: plan.call_count, blockers: plan.blockers.size }.compact #: Hash[Symbol, untyped]
      unless plan.movable?
        line(result: result.merge(verdict: "refused"))
        return 1
      end
      unless options[:write]
        line(result: result.merge(verdict: "movable"))
        return 0
      end
      raise ArgumentError, "--write runs the checker again after the write, so it does not take --calls" if options[:calls]
      before = plan.write
      after_calls = Calls.check(root, command: options[:checker])
      moved = Moved.new(before_calls, after_calls, target.to_s, plan.moved)
      if moved.same?
        command = ["tydy", "move", target.to_s, args.fetch(1)] + (options[:as] ? ["--as", options[:as].to_s] : [])
        line(result: result.merge(verdict: "written", proof: "checked", command: command.join(" ")))
        0
      else
        before.each { |file, text| File.binwrite(File.join(root, file), text) }
        put_back_report(result, moved.differences, before_calls, after_calls)
        3
      end
    end

    # An inline puts the body where the calls were, so the calls in the body
    # may now see narrower types. What must hold: no call of the method is
    # left, no call lost its type, and every diagnostic stays.
    # @rbs before: Calls
    # @rbs after: Calls
    # @rbs target: Target
    def settled(before, after, target) #: Array[[String, Integer, Integer]]
      a = loose_keys(before, target)
      a.delete("call of #{target}")
      b = loose_keys(after, target)
      (a.keys | b.keys).filter_map do |k|
        [k, a[k].to_i, b[k].to_i] if b[k].to_i > a[k].to_i || (a[k].to_i > b[k].to_i && !k.end_with?(" call"))
      end
    end

    # @rbs calls: Calls
    # @rbs target: Target?
    # @rbs removed: Hash[String, Range[Integer]]
    def loose_keys(calls, target, removed = {}) #: Hash[String, Integer]
      list = calls.each_call.filter_map { "#{_1.kind} call" unless _1.kind == "typed" }
      list += calls.each_call.filter_map { "call of #{target}" if _1.decls.include?(target.to_s) } if target
      kept = calls.diagnostics.reject { |path, d| removed[path]&.cover?(d.dig("start", "line").to_i) }
      list += kept.map { |path, d| [path, d["code"], d["message"].to_s.gsub(/\b([A-Z][A-Za-z_]*)\(\d+\)/, '(_)')].to_s }
      list.tally
    end

    # Extract needs the type of each local variable at the cut, which only
    # Steep gives today, so it runs Steep whatever --checker says.
    # @rbs args: Array[String]
    # @rbs options: Hash[Symbol, untyped]
    def extract(args, options) #: Integer
      raise ArgumentError, "extract takes FILE:FIRST-LAST and NEW" unless args.size == 2
      match = args.fetch(0).match(/\A(.+):(\d+)(?:-(\d+))?\z/) or raise ArgumentError, "the lines are FILE:FIRST-LAST, not #{args[0]}"
      path = match[1].to_s
      first = match[2].to_i
      lines = first..(match.captures.last&.to_i || first)
      root = options[:root].to_s
      steep = SteepCalls.new(root)
      before_calls = steep.calls
      plan = Extract.new(path: path, lines: lines, name: args.fetch(1), source: Source.new(root, before_calls.ruby_paths),
                         hierarchy: Hierarchy.load(before_calls, root), types: steep)
      plan.edits.each { line(edit: { path: _1.path, line: line_of(options, _1), kind: _1.why, text: _1.text }) }
      plan.blockers.each { line(blocker: { path: _1.path, line: _1.line, reason: _1.reason, fix: _1.fix }.compact) }
      plan.assumptions.each { line(assumption: { path: _1.path, line: _1.line, reason: _1.reason }) }
      result = { method: plan.method, from: "#{path}:#{lines.begin}-#{lines.end}", signature: plan.signature,
                 parameters: plan.inputs.map(&:first), returns: plan.outputs.map(&:first), blockers: plan.blockers.size } #: Hash[Symbol, untyped]
      unless plan.extractable?
        line(result: result.merge(verdict: "refused"))
        return 1
      end
      unless options[:write]
        line(result: result.merge(verdict: "extractable"))
        return 0
      end
      before = plan.write
      begin
        after_calls = SteepCalls.new(root).calls
        kept = Kept.new(before_calls, after_calls, plan.method, early: plan.nil_check?)
      rescue StandardError
        before.each { |file, text| File.binwrite(File.join(root, file), text) }
        raise
      end
      if kept.same?
        line(result: result.merge(verdict: "written", proof: "checked", command: ["tydy", "extract", args[0], args[1]].join(" ")))
        0
      else
        before.each { |file, text| File.binwrite(File.join(root, file), text) }
        put_back_report(result, kept.differences, before_calls, after_calls)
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
      rename_plan(target, new_name, options, calls, Hierarchy.load(calls, root), Source.new(root, calls.ruby_paths))
    end

    # @rbs target: Target
    # @rbs new_name: String
    # @rbs options: Hash[Symbol, untyped]
    # @rbs calls: Calls
    # @rbs hierarchy: Hierarchy
    # @rbs source: Source
    def rename_plan(target, new_name, options, calls, hierarchy, source) #: Rename
      templates = templates_of(options)
      Rename.new(target, new_name, calls: calls, hierarchy: hierarchy, source: source, strict: options[:strict] == true,
                 members: options[:members] == true, templates: templates, compiles: !options[:write] || !options[:compile].nil?, mailer_actions: true, rename_members: true)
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
