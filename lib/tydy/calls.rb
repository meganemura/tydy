# frozen_string_literal: true
# rbs_inline: enabled

require "json"
require "open3"
require "rbs"

module Tydy
  # What the type checker says about every call: the JSON that
  # `scarp check --format=json --calls` prints (docs/calls.md). It is the one
  # input tydy takes from a type checker, so another checker that prints
  # the same JSON can stand in for scarp.
  class Calls
    # @rbs @raising: Hash[String, Array[String]]
    # @rbs @by_name: Hash[String, Array[Call]]
    # @rbs @by_start: Hash[[String, Integer, Integer], Array[Call]]
    # @rbs @by_path: Hash[String, Array[Call]]?
    # @rbs @by_position: Hash[[String, Integer, Integer], Array[[String, Hash[String, untyped]]]]

    # One call of a Ruby file.
    class Call
      attr_reader :path #: String
      attr_reader :data #: Hash[String, untyped]

      # @rbs path: String
      # @rbs data: Hash[String, untyped]
      def initialize(path, data) #: void
        @path = path
        @data = data
      end

      def name #: String
        data["method_name"].to_s
      end

      def line #: Integer
        data.dig("start", "line").to_i
      end

      def column #: Integer
        data.dig("start", "column").to_i
      end

      def kind #: String?
        data["kind"]
      end

      def node #: String
        data["node"].to_s
      end

      def decls #: Array[String]
        Array(data["method_decls"])
      end

      def receiver_type #: String?
        data["receiver_type"]
      end

      # Whether the generator of a templates folder read the call with each
      # call on nil taken to raise (Calls#past_nil).
      def past_nil? #: bool
        data["past_nil"] == true
      end

      # Whether nil is among the values the call may run on, and raises
      # there, as that reading says. A name that nil answers, as `present?`,
      # reaches nil's method like any other.
      def raises_on_nil? #: bool
        past_nil? && data["raises_on_nil"] == true
      end

      def built? #: bool
        data["built"] == true
      end

      def arguments #: Array[Hash[String, untyped]]
        Array(data["arguments"])
      end

      # A checker can select the first overload when an argument has no
      # type. A later call on that result cannot rely on the choice.
      def unknown_input? #: bool
        arguments.any? { unknown_argument?(_1) } ||
          unknown_values?(data["keywords"]) || Array(data["keyword_splats"]).any?
      end

      # An entry type can itself be a record supplied by the checker.
      # Trust a literal record only when the call reports the actual
      # value of every key, including those spelled as strings.
      # @rbs arg: Hash[String, untyped]
      def unknown_argument?(arg) #: bool
        type = arg["type"].to_s
        entries = arg["node"] == "kwargs" ? data["keywords"] : arg["entries"]
        return true if unknown_type?(type) || unknown_values?(entries)
        return false unless %w[hash kwargs array].include?(arg["node"]) && type.include?("{")

        record = RBS::Parser.parse_type(type, require_eof: true)
        return true unless record.is_a?(RBS::Types::Record)

        record.fields.keys.any? { |key| !key.is_a?(Symbol) || !entries || !entries.key?(key.to_s) }
      rescue RBS::ParsingError
        true
      end

      # A record can take its outer type from the selected overload.
      # Its entries still say what the caller put into it.
      # @rbs values: Hash[String, String]?
      def unknown_values?(values) #: bool
        !!values && values.each_value.any? { _1.to_s.include?("{") || unknown_type?(_1) }
      end

      # Array[untyped] is as inconclusive for Array[String] against
      # Array[Integer] as an untyped argument is for String against Integer.
      # @rbs type: String?
      def unknown_type?(type) #: bool
        !!type && type.match?(/(?:\A|[\[({,|&>\s])untyped(?=\z|[\])},|&?\s])/)
      end

      # Where along the receiver chain the type was lost, for a call on an
      # `untyped` receiver: the root link, with the context it sits in.
      def lost_at #: Hash[String, untyped]?
        chain = data["receiver_chain"]
        chain.is_a?(Array) ? chain.last : nil
      end
    end

    # Runs scarp in a project and reads what it prints.
    # @rbs root: String
    # @rbs command: Array[String]
    def self.check(root, command: ["scarp"]) #: Calls
      return SteepCalls.check(root) if command == ["steep"]
      unless exact_joins?(root, command)
        raise Error, "#{command.join(" ")} does not know --exact-joins, without which a call on a value that may be untyped reads as typed: update scarp to 0.4.0 or later, or pass --checker steep"
      end
      out, err, status = run_checker(root, command, ["--format=json", "--calls", "--exact-joins"])
      # scarp exits 1 when a diagnostic is an error; the JSON is complete then too.
      raise Error, "#{command.join(" ")} failed: #{err.lines.last(3).join}" unless [0, 1].include?(status.exitstatus) && out.start_with?("{")
      new(JSON.parse(out))
    end

    # Whether the scarp of the command can keep an untyped arm in a join.
    # Its usage says so.
    # @rbs root: String
    # @rbs command: Array[String]
    def self.exact_joins?(root, command) #: bool
      out, err, = run_checker(root, command, ["--help"])
      (out + err).include?("--exact-joins")
    end

    # A RubyGems binstub can activate the caller's locked checker even
    # when the caller supplied a path to a different installation.
    # @rbs root: String
    # @rbs command: Array[String]
    # @rbs flags: Array[String]
    def self.run_checker(root, command, flags) #: [String, String, Process::Status]
      if command.first.to_s.end_with?("/scarp") && defined?(Bundler) && ENV["BUNDLE_GEMFILE"]
        Open3.capture3(Bundler.unbundled_env, *command, "check", *flags, chdir: root, unsetenv_others: true)
      else
        Open3.capture3(*command, "check", *flags, chdir: root)
      end
    end

    # @rbs path: String
    def self.read(path) #: Calls
      new(JSON.parse(File.read(path)))
    end

    # The same calls, with the reading past a nil in place of the plain one
    # where a call has both (docs/templates.md, "Calls past a nil"): the
    # plain one holds no type there. The call still says which it is, since a
    # rename has more to ask of it than of a call the checker accepted.
    def past_nil #: Calls
      files = self.files.map do |file|
        calls = Array(file["calls"]) #: Array[Hash[String, untyped]]
        next file if calls.none? { _1["past_nil"].is_a?(Hash) }
        file.merge("calls" => calls.map { |call| (told = call["past_nil"]).is_a?(Hash) ? call.merge(told).merge("past_nil" => true) : call })
      end
      Calls.new(json.merge("files" => files), env: env)
    end

    attr_reader :json #: Hash[String, untyped]

    # The RBS environment the checker built, when it runs in this process.
    attr_reader :env #: RBS::Environment?

    # Steep's attachment coordinates, indexed by checked file. Each row
    # gives the comment line and the call's selector line and column.
    attr_reader :type_argument_sites #: Hash[String, Array[[Integer, Integer, Integer]]]

    # @rbs json: Hash[String, untyped]
    # @rbs env: RBS::Environment?
    # @rbs type_argument_sites: Hash[String, Array[[Integer, Integer, Integer]]]
    def initialize(json, env: nil, type_argument_sites: {}) #: void
      @json = json
      @env = env
      @type_argument_sites = type_argument_sites
    end

    def files #: Array[Hash[String, untyped]]
      Array(json["files"])
    end

    def targets #: Array[Hash[String, untyped]]
      Array(json["targets"])
    end

    # The Ruby files the checker read, with or without a typing.
    def ruby_paths #: Array[String]
      files.select { _1["kind"] == "ruby" }.map { _1["path"].to_s }
    end

    # The Ruby files without a typing: their calls are unknown.
    def untyped_paths #: Array[String]
      files.select { _1["kind"] == "ruby" && _1["status"] != "typed" }.map { _1["path"].to_s }
    end

    # Why the checker could not read the project after a change, in one
    # sentence, or nil: a signature file that reports a new error, or Ruby
    # files that lost their typing, which Steep gives when its signatures do
    # not load. Either one turns every call into a difference.
    # @rbs before: Calls
    def unloaded(before) #: String?
      seen = before.signature_diagnostics.map(&:to_s)
      fresh = signature_diagnostics.reject { seen.include?(_1.to_s) }
      if (first = fresh.first)
        path, diagnostic = first
        return "signature error after the write: #{path}:#{diagnostic.dig("start", "line")}: #{diagnostic["code"]}: #{diagnostic["message"]}"
      end
      lost = untyped_paths - before.untyped_paths
      return if lost.empty? || lost.size < ruby_paths.size - before.untyped_paths.size
      "the signatures do not load after the write: no Ruby file the checker typed before has a typing (#{lost.size} files)"
    end

    # The diagnostics of the signature files.
    def signature_diagnostics #: Array[[String, Hash[String, untyped]]]
      files.reject { _1["kind"] == "ruby" }.flat_map { |f| Array(f["diagnostics"]).map { [f["path"].to_s, _1] } }
    end

    def signature_paths #: Array[String]
      targets.flat_map { Array(_1["signature_files"]) }.map(&:to_s).uniq
    end

    def library_paths #: Array[String]
      targets.flat_map { Array(_1["libraries"]) }.filter_map { _1["path"] }.map(&:to_s).uniq
    end

    def each_call #: Enumerator[Call, void]
      Enumerator.new do |out|
        files.each do |file|
          Array(file["calls"]).each { out << Call.new(file["path"].to_s, _1) }
        end
      end
    end

    # Calls named `name`, from every file.
    # @rbs name: String
    def named(name) #: Array[Call]
      (@by_name ||= each_call.group_by(&:name))[name] || []
    end

    # @rbs path: String
    def in_file(path) #: Array[Call]
      (@by_path ||= each_call.group_by(&:path))[path] || []
    end

    # @rbs path: String
    # @rbs line: Integer
    # @rbs column: Integer
    def starting_at(path, line, column) #: Array[Call]
      @by_start ||= each_call.group_by { |entry| [entry.path, entry.line, entry.column] }
      @by_start[[path, line, column]] || []
    end

    # The names of a file's calls that were read as if nil raised on them.
    # @rbs path: String
    def raising_on_nil(path) #: Array[String]
      @raising ||= each_call.select { _1.raises_on_nil? }.group_by(&:path).transform_values { |calls| calls.map(&:name).uniq }
      @raising[path] || []
    end

    # The earlier calls of the same receiver chain, including one whose
    # arguments span several lines. A call on an argument of the outer
    # call starts elsewhere.
    # @rbs call: Call
    def prefix_calls(call) #: Array[Call]
      last = call.data["end"] or return []
      starting_at(call.path, call.line, call.column).select do |entry|
        at = entry.data["end"]
        at && (at["line"] < last["line"] || (at["line"] == last["line"] && at["column"] < last["column"]))
      end
    end

    def diagnostics #: Array[[String, Hash[String, untyped]]]
      files.flat_map { |f| Array(f["diagnostics"]).map { [f["path"].to_s, _1] } }
    end

    # A chain may have several diagnostics on the same line.
    # @rbs path: String
    # @rbs line: Integer
    # @rbs column: Integer
    def diagnostics_at(path, line, column) #: Array[Hash[String, untyped]]
      @by_position ||= diagnostics.group_by do |file, row|
        [file, row.dig("start", "line"), row.dig("start", "column")] #: [String, Integer, Integer]
      end
      (@by_position[[path, line, column]] || []).map(&:last)
    end

    # Rechecking allocates fresh numbers to type variables. Keep their
    # names and compare the number of occurrences of each call per line.
    # @rbs after: Calls
    # @rbs shifts: Array[[String, Integer, Integer]]
    def differences(after, shifts) #: Array[[String, Integer, Integer]]
      a = call_counts(shifts)
      b = after.call_counts([])
      (a.keys | b.keys).filter_map { |k| [k, a[k].to_i, b[k].to_i] unless a[k] == b[k] }
    end

    # @rbs shifts: Array[[String, Integer, Integer]]
    def call_counts(shifts) #: Hash[String, Integer]
      list = each_call.map do |c|
        delta = shifts.sum { |path, line, count| c.path == path && c.line >= line ? count : 0 }
        [c.path, c.line + delta, c.kind, c.name, c.receiver_type, c.data["return_type"], c.decls.sort].to_s
      end
      list += diagnostics.map do |path, d|
        line = d.dig("start", "line").to_i
        delta = shifts.sum { |file, at, count| file == path && line >= at ? count : 0 }
        [path, line + delta, d["code"], d["message"]].to_s
      end
      list += untyped_paths
      list.map { normalize_type_vars(_1) }.tally
    end

    # @rbs text: String
    def normalize_type_vars(text) #: String
      Calls.comparable(text)
    end

    # A type as text, in a form that two runs of a checker share. Steep
    # freshens type variables with one or more `(<n>)` suffixes such as
    # `T(1)` or `T(1)(2)`, and goes on counting in a second run: each is
    # numbered again in the order it appears, so distinct ones stay distinct.
    # scarp prints the members of a union in an order that follows the order
    # of the files, which a moved file changes: they are sorted, innermost
    # first, by their text without those numbers, and then by the numbers, as
    # numbers: as text, `T(10)` would come before `T(9)`.
    # @rbs text: String
    def self.comparable(text) #: String
      if text.include?(" | ")
        text = text.gsub(/(?<=[\w)])\((\d+)\)/) { "\u2039#{$1}\u203a" }
        # The marks keep a sorted union whole while the one around it is read.
        nil while text.gsub!(/\(([^()]*)\)/) { "\u27e8#{$1.to_s.split(" | ").sort_by { |m| [m.gsub(/\u2039\d+\u203a/, ""), m.scan(/(?<=\u2039)\d+/).map { |n| n.to_s.to_i }] }.join(" \u2502 ")}\u27e9" }
        text = text.tr("\u27e8\u2502\u27e9\u2039\u203a", "(|)()")
      end
      seen = {} #: Hash[String, String]
      text.gsub(/\b([A-Z][A-Za-z_]*)((?:\(\d+\))+)/) do |full|
        name = Regexp.last_match(1).to_s
        seen[full] ||= "#{name}(_#{seen.size + 1})"
      end
    end
  end
end
