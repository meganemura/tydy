# frozen_string_literal: true
# rbs_inline: enabled

require "tmpdir"

module Tydy
  # An assertion can change a variable's type even if no call uses it.
  # Compare the value, the binding and each read in an isolated Steep run.
  class DropAssertion < InlineLocal
    # @rbs @steep: SteepCalls
    # @rbs @before: Calls
    # @rbs @locations: Array[Prism::Location]
    # @rbs @types: Array[String]
    # @rbs @removed: Integer

    # @rbs source: Source
    # @rbs path: String
    # @rbs line: Integer
    # @rbs steep: SteepCalls
    # @rbs before: Calls
    def initialize(source, path, line, steep, before) #: void
      @steep = steep
      @before = before
      @locations = []
      @types = []
      @removed = 0
      super(source, path, line)
    end

    # @rbs after: Calls
    # @rbs steep: SteepCalls
    def differences(after, steep) #: Array[[String, Integer, Integer]]
      changes = @before.differences(after, [])
      if @before.ruby_paths != after.ruby_paths || @before.signature_paths != after.signature_paths
        changes << ["files Steep checked", 1, 0]
      end
      changes << ["type of #{@name} at its assignment or a read", 1, 0] unless @types == types(steep)
      changes
    end

    private

    def plan #: void
      unless @before.ruby_paths.include?(@path) && @before.untyped_paths.empty? && @source.tree(@path).success?
        return refuse("Steep has not typed every file", "select a checked Ruby file and fix parse errors first")
      end
      if @before.diagnostics.any? { |file, d| file == @path && (d["code"] == "Ruby::UnexpectedError" || d.dig("start", "line") == @line) }
        return refuse("Steep cannot verify this assignment", "resolve the diagnostic or checker error before removing its assertion")
      end
      found = assignment or return refuse("no local assignment here", "choose a line like name = text.strip #: String")
      node, statements, scope = found
      @name = node.name.to_s
      unless scope.is_a?(Prism::DefNode) && direct?(scope, statements) && !parameter?(scope, node.name)
        return refuse("the assignment is not a new method local", "choose a local set directly in a method body")
      end
      writes, reads = uses(scope, node.name)
      unless writes == [node] && reads.any? && reads.all? { _1.location.start_offset > node.location.end_offset }
        return refuse("#{@name} needs a single assignment followed by its reads", "keep assertions on reassigned or unused locals")
      end
      text = @source.text(@path)
      loc = node.location
      line = text.lines.fetch(@line - 1).chomp
      tail = line.byteslice(loc.end_column..).to_s
      unless loc.end_line == @line && !heredoc?(node) && line.byteslice(0, loc.start_column).to_s.strip.empty? &&
          assertion?(tail) && @source.tree(@path).comments.any? { _1.location.start_line == @line && _1.location.start_offset >= loc.end_offset }
        return refuse("expected only a trailing type assertion", "choose a one-line assignment ending in #: TYPE without any explanation")
      end
      @locations = [node.value.location, *reads.map(&:location)]
      observed = types(@steep)
      unless observed && observed.first == observed[1]
        return refuse("the type of #{@name} is unknown, untyped or widened", "keep the assertion until the value and binding have the same concrete type")
      end
      @types = observed
      @removed = tail.dup.force_encoding(Encoding::UTF_8).size
      changed = text.dup
      changed[loc.end_offset, tail.bytesize] = ""
      unless signatures_match?(text, changed)
        return refuse("cannot reproduce the same generated RBS", "run rbs-inline and keep assertions used by the generator")
      end
      trial = SteepCalls.new(@source.root, overrides: { @path => changed.force_encoding(Encoding::UTF_8) })
      unless differences(trial.calls, trial).empty?
        return refuse("without the assertion Steep changes a type, call or diagnostic", "keep the assertion or improve the inferred type first")
      end
      edit(loc.end_offset, loc.end_offset + tail.bytesize, "", "assertion")
    end

    # @rbs scope: Prism::DefNode
    # @rbs statements: Prism::StatementsNode
    def direct?(scope, statements) #: bool
      body = scope.body
      body == statements || (body.is_a?(Prism::BeginNode) && body.statements == statements)
    end

    # @rbs scope: Prism::DefNode
    # @rbs name: Symbol
    def parameter?(scope, name) #: bool
      !!scope.parameters&.breadth_first_search do |param|
        case param
        when Prism::RequiredParameterNode, Prism::OptionalParameterNode,
             Prism::RequiredKeywordParameterNode, Prism::OptionalKeywordParameterNode,
             Prism::RestParameterNode, Prism::KeywordRestParameterNode, Prism::BlockParameterNode
          param.name == name
        else
          false
        end
      end
    end

    # The RBS parser accepts a trailing comment. Its location must cover
    # all the text we would remove, including any putative explanation.
    # @rbs tail: String
    def assertion?(tail) #: bool
      match = tail.match(/\A[ \t]+#:[ \t]*(.+)\z/) or return false
      text = match[1].to_s.strip
      type = RBS::Parser.parse_type(text, require_eof: true)
      type&.location&.source == text && !text.match?(/\buntyped\b/)
    rescue RBS::ParsingError
      false
    end

    # @rbs steep: SteepCalls
    def types(steep) #: Array[String]?
      local = steep.locals_at(@path, @line + 1, 0)&.[](@name.to_sym)
      # The value precedes the edit. All reads follow it, and Steep's
      # offsets count characters even when the source is multibyte.
      values = @locations.map do |loc|
        shift = loc.start_line > @line ? @removed : 0
        steep.type_at(@path, loc.start_character_offset - shift, loc.end_character_offset - shift).to_s
      end
      values.unshift(local.to_s)
      values unless values.any? { _1.empty? || _1.match?(/\buntyped\b/) }
    rescue StandardError
      # Steep can fail in a cursor query despite producing file diagnostics.
      nil
    end

    # The generator can consume comments that Steep regards as assertions.
    # Run it on the same scratch path so the generated headers compare too.
    # @rbs text: String
    # @rbs changed: String
    def signatures_match?(text, changed) #: bool
      return true unless text.match?(/^\s*#\s*rbs_inline:\s*enabled/) || @before.signature_paths.any? { _1.start_with?("sig/generated/") }
      Dir.mktmpdir("tydy") do |dir|
        outputs = [text, changed].map do |content|
          File.binwrite(File.join(dir, "source.rb"), content)
          output, _, status = Open3.capture3("rbs-inline", "--opt-out", "source.rb", chdir: dir)
          return false unless status.success? && !output.empty?
          output
        end
        outputs.first == outputs.last
      end
    rescue SystemCallError
      false
    end
  end
end
