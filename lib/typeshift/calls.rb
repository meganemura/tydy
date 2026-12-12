# frozen_string_literal: true
# rbs_inline: enabled

require "json"
require "open3"

module Typeshift
  # What the type checker says about every call: the JSON that
  # `scarp check --format=json --calls` prints (docs/calls.md). It is the one
  # input typeshift takes from a type checker, so another checker that prints
  # the same JSON can stand in for scarp.
  class Calls
    # @rbs @by_name: Hash[String, Array[Call]]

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

      def built? #: bool
        data["built"] == true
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
      out, err, status = Open3.capture3(*command, "check", "--format=json", "--calls", chdir: root)
      # scarp exits 1 when a diagnostic is an error; the JSON is complete then too.
      raise Error, "#{command.join(" ")} failed: #{err.lines.last(3).join}" unless [0, 1].include?(status.exitstatus) && out.start_with?("{")
      new(JSON.parse(out))
    end

    # @rbs path: String
    def self.read(path) #: Calls
      new(JSON.parse(File.read(path)))
    end

    attr_reader :json #: Hash[String, untyped]

    # The RBS environment the checker built, when it runs in this process.
    attr_reader :env #: RBS::Environment?

    # @rbs json: Hash[String, untyped]
    # @rbs env: RBS::Environment?
    def initialize(json, env: nil) #: void
      @json = json
      @env = env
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

    def diagnostics #: Array[[String, Hash[String, untyped]]]
      files.flat_map { |f| Array(f["diagnostics"]).map { [f["path"].to_s, _1] } }
    end
  end
end
