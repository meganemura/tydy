# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Which handlers of the project do nothing with an exception but report it
  # to a person: in the log (`Rails.logger.error "failed: #{error.message}"`),
  # to Sentry, or in the failure of a test. An exception that no handler takes
  # ends there too, with its message, so the program computes the same after
  # a rename and only the report says the new name. ExceptionReaders asks it,
  # and a rename says each such place as an assumption.
  #
  # It is an allowlist: every read of the exception has to be one of these
  # forms, and a project that may read its own log or reports back, in a form
  # that its text shows, has none of them.
  class ReportedExceptions
    # @rbs @texts: ^() -> Array[Prism::Node]
    # @rbs @read_back: Hash[String, bool]
    # @rbs @failures: Hash[Prism::Node, bool]?
    # @rbs @uses: ExceptionUses
    # @rbs @fixed_doubles: Hash[Prism::Node, bool]?
    # @rbs @required: Hash[Prism::Node, bool]?

    LEVELS = %i[debug info warn error fatal unknown].freeze #: Array[Symbol]
    # What else code may ask the logger that hands on no line of the log.
    ASKS = %i[debug? info? warn? error? fatal? level level= tagged flush].freeze #: Array[Symbol]
    DOUBLES = %i[expects stubs].freeze #: Array[Symbol]
    # What an exception says of itself, and what makes a shorter text of it.
    SAYS = %i[message full_message detailed_message to_s inspect].freeze #: Array[Symbol]
    SHORTENS = %i[lines first last chomp strip squish to_s inspect].freeze #: Array[Symbol]
    # What Sentry is told beside an exception, and its settings.
    SENTRY = %i[init capture_exception capture_message set_user set_tags set_extras set_context add_breadcrumb with_scope configure_scope initialized?].freeze #: Array[Symbol]
    # The hooks that hand each report to code of the project.
    HOOKS = /\A(?:before_|traces_sampler|transport|async)/ #: Regexp
    # What takes the output of the process, or of a part of it.
    CAPTURES = %i[capture_io capture_subprocess_io assert_output assert_silent capture_output silence_stream].freeze #: Array[Symbol]
    RAILS_LOG = %r{(?:\A|/)(?:development|production|staging|test)\.log\z}n #: Regexp
    LOGGERS = %w[Logger ActiveSupport::Logger ActiveSupport::TaggedLogging STDOUT STDERR].freeze #: Array[String]
    FORMATTERS = %w[Logger::Formatter ActiveSupport::Logger::SimpleFormatter].freeze #: Array[String]
    # What the body of a formatter that only scrubs the line may hold.
    SCRUBS = [Prism::DefNode, Prism::StatementsNode, Prism::ParametersNode, Prism::RequiredParameterNode, Prism::ArgumentsNode, Prism::LocalVariableReadNode,
              Prism::ConstantWriteNode, Prism::ConstantReadNode, Prism::RegularExpressionNode, Prism::StringNode, Prism::ForwardingSuperNode].freeze #: Array[Class]
    # The libraries whose own bodies have to stand.
    OWNERS = %w[Rails Sentry Logger TaggedLogging BroadcastLogger].freeze #: Array[String]

    # @rbs uses: ExceptionUses
    # @rbs &texts: () -> Array[Prism::Node] -- every node of the project's Ruby and of its templates
    def initialize(uses, &texts) #: void
      @texts = texts
      @read_back = {}
      @failures = nil
      @uses = uses
      @fixed_doubles = nil
      @required = nil
    end

    # What the handler, with the nodes around it, does with the exception:
    # :report where it reports it, :nothing where no read of it tells a name
    # (ExceptionUses), and nil for anything else.
    # @rbs handler: Prism::RescueNode
    # @rbs parents: Array[Prism::Node]
    # @rbs file: String -- where it is written
    def use(handler, parents, file) #: (:report | :nothing)?
      name = handler.reference
      return unless name.is_a?(Prism::LocalVariableTargetNode)
      return :report if gathered?(handler, name.name, parents)
      scope = ExceptionUses.scope(parents) or return
      reports = [] #: Array[String]
      return unless ExceptionUses.each(scope, name.name) { |around| @uses.same?(around) || ((found = report(around)) && reports << found) }
      return if @uses.own_errors? || reports.uniq.any? { read_back?(_1, file) }
      reports.empty? ? :nothing : :report
    end

    # Whether the node stands in the text that a failed assertion prints of
    # what the handlers of a test gathered.
    # @rbs node: Prism::Node
    def failure_text?(node) #: bool
      failures.key?(node)
    end

    private

    # What a read of the exception goes into, and nothing else: a level of
    # the log, "sentry", or the "output" of a command.
    # @rbs around: Array[Prism::Node]
    def report(around) #: String?
      node = around.last
      rest = around[0...-1].to_a
      while (call = rest.last).is_a?(Prism::CallNode) && call.receiver.equal?(node) && call.arguments.nil? && call.block.nil?
        return unless (node.is_a?(Prism::LocalVariableReadNode) ? SAYS : SHORTENS).include?(call.name)
        node = rest.pop
      end
      while rest.last.is_a?(Prism::StatementsNode) && (part = rest[-2]).is_a?(Prism::EmbeddedStatementsNode) && (text = rest[-3]).is_a?(Prism::InterpolatedStringNode)
        return unless part.statements&.body&.one?
        node = text
        rest.pop(3)
      end
      list = rest.pop
      call = rest.last
      return unless list.is_a?(Prism::ArgumentsNode) && call.is_a?(Prism::CallNode) && call.block.nil? && list.arguments.first.equal?(node)
      return "output" if call.name == :puts && call.receiver.nil? && list.arguments.one?
      return call.name.to_s if LEVELS.include?(call.name) && list.arguments.one? && logger?(call.receiver)
      return unless call.name == :capture_exception && ExceptionUses.constant(call.receiver) == "Sentry" && node.is_a?(Prism::LocalVariableReadNode)
      # It gives the event, which holds the message.
      above = rest[-2]
      "sentry" if above.is_a?(Prism::StatementsNode) && !above.body.last.equal?(call)
    end

    # @rbs node: Prism::Node?
    def logger?(node) #: bool
      node.is_a?(Prism::CallNode) && node.name == :logger && node.arguments.nil? && node.block.nil? && ExceptionUses.constant(node.receiver) == "Rails"
    end

    # Whether the project shows a way to read the log's lines of the level,
    # or the reports, or to write them in another way, or to take what the
    # file prints.
    # @rbs report: String
    # @rbs file: String
    def read_back?(report, file) #: bool
      # What nothing loads prints into no other code of the project.
      return true if report == "output" && (runs?(file) || @uses.own?(:puts))
      return false if report == "output" && File.extname(file).empty?
      @read_back.fetch(report) do
        @read_back[report] = if report == "output" then @texts.call.any? { takes_output?(_1) }
        else @texts.call.any? { reads?(_1, report) } || escapes? || !formatters_plain? || !loggers_plain?
        end
      end
    end

    # Whether the code may take what the process itself prints.
    # @rbs node: Prism::Node
    def takes_output?(node) #: bool
      case node
      when Prism::GlobalVariableWriteNode, Prism::GlobalVariableTargetNode then %i[$stdout $> $, $\\].include?(node.name)
      when Prism::CallNode
        # Active Support's `capture(:stdout)`.
        stream = node.arguments&.arguments&.first
        CAPTURES.include?(node.name) || (node.name == :reopen && !node.receiver.nil?) || (node.name == :capture && stream.is_a?(Prism::SymbolNode))
      else false
      end
    end

    # Whether a text names the file, or a pattern of files that may find it,
    # as one that loads it, or runs it and takes what it prints, has to.
    # @rbs file: String
    def runs?(file) #: bool
      name = File.basename(file, ".rb")
      folder = file.split("/").first.to_s
      @texts.call.any? do |node|
        next false unless node.is_a?(Prism::StringNode) && !required.key?(node)
        text = node.unescaped.b
        text.include?(name) || (text.include?("*") && (text.include?(folder) || text.start_with?("**/")))
      end
    end

    # Whether each formatter that the project gives a logger is a library's, or
    # a class whose body only puts fixed texts in place of what fixed patterns
    # find in the line. Such a pattern may find a name too: the line of the log
    # says it then in another way, and no more.
    def formatters_plain? #: bool
      nodes = @texts.call
      nodes.all? do |node|
        next true unless node.is_a?(Prism::CallNode) && %i[formatter= log_formatter=].include?(node.name)
        made = node.arguments&.arguments&.first
        next false unless made.is_a?(Prism::CallNode) && made.name == :new && made.arguments.nil? && made.block.nil?
        name = ExceptionUses.constant(made.receiver) or next false
        next true if FORMATTERS.include?(name)
        bodies = nodes.select { _1.is_a?(Prism::ClassNode) && ExceptionUses.constant(_1.constant_path) == name }
        body = bodies.first
        bodies.one? && body.is_a?(Prism::ClassNode) && FORMATTERS.include?(ExceptionUses.constant(body.superclass)) && scrubs?(body)
      end
    end

    # Whether each logger that the project sets is a library's, writing to the
    # output of the process.
    def loggers_plain? #: bool
      @texts.call.all? do |node|
        next true unless node.is_a?(Prism::CallNode) && node.name == :logger= && !node.receiver.nil?
        inside = [*node.arguments&.compact_child_nodes] #: Array[Prism::Node]
        inside.each { inside.concat(_1.compact_child_nodes) }
        given = inside.flat_map { _1.is_a?(Prism::BlockNode) ? _1.locals.map(&:to_s) : [] }
        inside.all? do |part|
          case part
          when Prism::ConstantReadNode, Prism::ConstantPathNode
            name = ExceptionUses.constant(part).to_s
            LOGGERS.include?(name) || LOGGERS.any? { _1.start_with?("#{name}::") } || inside.any? { |one| one.is_a?(Prism::CallNode) && one.name == :formatter= && one.slice.include?(name) }
          when Prism::LocalVariableReadNode then given.include?(part.name.to_s)
          when Prism::CallNode then !part.receiver.nil? && %i[new tap then logger formatter= level=].include?(part.name)
          when Prism::BlockNode, Prism::BlockParametersNode, Prism::ParametersNode, Prism::RequiredParameterNode, Prism::StatementsNode, Prism::ArgumentsNode then true
          else false
          end
        end
      end
    end

    # @rbs body: Prism::ClassNode
    def scrubs?(body) #: bool
      inside = [*body.body&.compact_child_nodes] #: Array[Prism::Node]
      inside.each { inside.concat(_1.compact_child_nodes) }
      names = inside.filter_map { _1.name if _1.is_a?(Prism::DefNode) }
      inside.all? do |node|
        next [*names, :gsub, :sub, :private, :freeze].include?(node.name) && node.block.nil? if node.is_a?(Prism::CallNode)
        SCRUBS.include?(node.class)
      end
    end

    # @rbs node: Prism::Node
    # @rbs report: String
    def reads?(node, report) #: bool
      case node
      when Prism::ClassNode, Prism::ModuleNode then OWNERS.include?(node.constant_path.slice.split("::").last)
      when Prism::ConstantWriteNode, Prism::ConstantOrWriteNode, Prism::ConstantAndWriteNode, Prism::ConstantOperatorWriteNode, Prism::ConstantTargetNode, Prism::ConstantPathTargetNode
        OWNERS.include?(node.name.to_s)
      when Prism::ConstantPathWriteNode, Prism::ConstantPathOrWriteNode, Prism::ConstantPathAndWriteNode, Prism::ConstantPathOperatorWriteNode then OWNERS.include?(node.target.name.to_s)
      when Prism::SingletonClassNode then !(OWNERS & ExceptionUses.constant(node.expression).to_s.split("::")).empty? || logger?(node.expression)
      when Prism::DefNode then !(OWNERS & ExceptionUses.constant(node.receiver).to_s.split("::")).empty? || logger?(node.receiver)
      # The file that Rails writes its log to.
      when Prism::InterpolatedStringNode then node.slice.include?("Rails.env") && node.slice.include?(".log")
      when Prism::SymbolNode then %w[logger broadcast_to Rails Sentry Logger].include?(node.unescaped) || node.unescaped.start_with?("before_send", "before_breadcrumb")
      when Prism::StringNode then !required.key?(node) && %w[logger broadcast_to Rails Sentry Logger].include?(node.unescaped) || node.unescaped.b.match?(RAILS_LOG)
      when Prism::CallNode then reading_call?(node, report)
      else false
      end
    end

    # The libraries that the texts name to load them, as `require "logger"`
    # and a Steepfile's `library "logger"` do, and the files it checks.
    def required #: Hash[Prism::Node, bool]
      known = @required
      return known if known
      found = {} #: Hash[Prism::Node, bool]
      found.compare_by_identity
      @texts.call.each do |node|
        next unless node.is_a?(Prism::CallNode) && %i[require library check].include?(node.name) && node.receiver.nil?
        node.arguments&.arguments&.each { found[_1] = true }
      end
      @required = found
    end

    # @rbs node: Prism::CallNode
    # @rbs report: String
    def reading_call?(node, report) #: bool
      # A call on self is a channel's own.
      return true if node.name == :broadcast_to && !node.receiver.nil?
      owner = ExceptionUses.constant(node.receiver)
      return true if owner == "Rails" && node.name == :logger=
      return true if ExceptionUses.mixes?(node, OWNERS)
      case report
      when "sentry" then owner == "Sentry" && !SENTRY.include?(node.name) || (!node.receiver.nil? && node.name.match?(HOOKS) && node.name.end_with?("=", "send", "breadcrumb"))
      else logger?(node.receiver) && !LEVELS.include?(node.name) && !ASKS.include?(node.name) && !double_of_another?(node, report) && !fixed_doubles.key?(node)
      end
    end

    # A double of one level sees no line of the others.
    # @rbs node: Prism::CallNode
    # @rbs level: String
    def double_of_another?(node, level) #: bool
      args = node.arguments&.arguments.to_a
      DOUBLES.include?(node.name) && args.one? && (named = args.first).is_a?(Prism::SymbolNode) && named.unescaped != level
    end

    # The doubles that ask a line only for a fixed text that no name is in, as
    # `expects(:warn).with(regexp_matches(/Errno::EPIPE/))` does.
    def fixed_doubles #: Hash[Prism::Node, bool]
      known = @fixed_doubles
      return known if known
      found = {} #: Hash[Prism::Node, bool]
      found.compare_by_identity
      @texts.call.each do |node|
        next unless node.is_a?(Prism::CallNode) && node.name == :with && node.block.nil? && (double = node.receiver).is_a?(Prism::CallNode) && DOUBLES.include?(double.name)
        given = node.arguments&.arguments.to_a
        asked = given.first
        next unless given.one? && asked.is_a?(Prism::CallNode) && asked.name == :regexp_matches && asked.receiver.nil?
        pattern = asked.arguments&.arguments.to_a
        fixed = pattern.first
        next unless pattern.one? && fixed.is_a?(Prism::RegularExpressionNode) && !fixed.extended? && fixed.unescaped.match?(/\A[\w: #,-]+\z/)
        found[double] = true if ExceptionUses.apart_from_names?(fixed) && !@uses.own?(:regexp_matches)
      end
      @fixed_doubles = found
    end

    # Whether the logger itself goes anywhere but into a call on it.
    def escapes? #: bool
      nodes = @texts.call
      called = {} #: Hash[Prism::Node, bool]
      called.compare_by_identity
      nodes.each { |node| called[node.receiver] = true if node.is_a?(Prism::CallNode) && node.receiver }
      nodes.any? { logger?(_1) && !called.key?(_1) }
    end

    # Whether the handler only puts the exception into a list that the test
    # around it then wants empty. A test that gathered one fails before and
    # after a rename, so what else it does with the list changes nothing but
    # the text of the failure.
    # @rbs handler: Prism::RescueNode
    # @rbs name: Symbol
    # @rbs parents: Array[Prism::Node]
    def gathered?(handler, name, parents) #: bool
      body = handler.statements&.body
      return false unless body&.one? && handler.subsequent.nil?
      put = body.first
      if put.is_a?(Prism::CallNode) && put.name == :synchronize && put.arguments.nil? && (block = put.block).is_a?(Prism::BlockNode) && block.parameters.nil? &&
          (inside = block.body).is_a?(Prism::StatementsNode) && inside.body.one?
        put = inside.body.first
      end
      return false unless put.is_a?(Prism::CallNode) && put.name == :<< && (list = put.receiver).is_a?(Prism::LocalVariableReadNode)
      given = put.arguments&.arguments.to_a
      return false unless given.one? && (one = given.first).is_a?(Prism::LocalVariableReadNode) && one.name == name
      test = parents.reverse.find { test_body(_1) } or return false
      wanted_empty?(test, list.name) && ExceptionUses.each(test, name) { |around| gathers?(around, list.name) }
    end

    # Whether a read of the exception is the one that puts it into the list.
    # @rbs around: Array[Prism::Node]
    # @rbs list: Symbol
    def gathers?(around, list) #: bool
      put = around[-3]
      put.is_a?(Prism::CallNode) && put.name == :<< && (to = put.receiver).is_a?(Prism::LocalVariableReadNode) && to.name == list
    end

    # The statements of a test, or nil for another node.
    # @rbs node: Prism::Node
    def test_body(node) #: Array[Prism::Node]?
      body = case node
      when Prism::DefNode then node.body if node.name.start_with?("test_") && node.receiver.nil? && node.parameters.nil?
      when Prism::CallNode then (block = node.block).is_a?(Prism::BlockNode) && node.name == :test && node.receiver.nil? ? block.body : nil
      end
      body.body if body.is_a?(Prism::StatementsNode)
    end

    # Whether the test makes the list empty, only adds to it, and then
    # asserts at its own level that it is empty.
    # @rbs test: Prism::Node
    # @rbs list: Symbol
    def wanted_empty?(test, list) #: bool
      body = test_body(test) or return false
      asserts = body.select { empties?(_1, list) }
      made = body.index { _1.is_a?(Prism::LocalVariableWriteNode) && _1.name == list && (value = _1.value).is_a?(Prism::ArrayNode) && value.elements.empty? }
      return false unless asserts.any? && made && made < body.index(asserts.first).to_i
      nodes = [test] #: Array[Prism::Node]
      nodes.each { nodes.concat(_1.compact_child_nodes) }
      # Only the last assertion counts for a handler before it, `value` gives
      # the list that a thread ends with, and a `return` may skip the rest.
      last = body.rindex(asserts.last).to_i
      return false if body.drop(last + 1).any? { holds_handler?(_1) }
      return false if nodes.any? { |node| node.is_a?(Prism::ReturnNode) || (node.is_a?(Prism::CallNode) && %i[value skip binding flunk pass].include?(node.name)) }
      return false if nodes.count { writes?(_1, list) } != 1
      ExceptionUses.each(test, list) { |around| adds?(around) || asserts.any? { |one| around.any? { |node| node.equal?(one) } } } && !@uses.own?(:assert_empty)
    end

    # @rbs node: Prism::Node
    # @rbs list: Symbol
    def empties?(node, list) #: bool
      return false unless node.is_a?(Prism::CallNode) && node.name == :assert_empty && node.receiver.nil? && node.block.nil?
      first = node.arguments&.arguments&.first
      first.is_a?(Prism::LocalVariableReadNode) && first.name == list
    end

    # @rbs node: Prism::Node
    # @rbs list: Symbol
    def writes?(node, list) #: bool
      (node.is_a?(Prism::LocalVariableWriteNode) || node.is_a?(Prism::LocalVariableTargetNode)) && node.name == list
    end

    # @rbs around: Array[Prism::Node]
    def adds?(around) #: bool
      put = around[-2]
      put.is_a?(Prism::CallNode) && put.name == :<< && put.receiver.equal?(around.last)
    end

    # @rbs node: Prism::Node
    def holds_handler?(node) #: bool
      node.is_a?(Prism::RescueNode) || node.compact_child_nodes.any? { holds_handler?(_1) }
    end

    # Every node in the message that such an assertion is given.
    def failures #: Hash[Prism::Node, bool]
      known = @failures
      return known if known
      found = {} #: Hash[Prism::Node, bool]
      found.compare_by_identity
      @texts.call.each do |test|
        test_body(test)&.each do |one|
          next unless one.is_a?(Prism::CallNode) && one.name == :assert_empty
          args = one.arguments&.arguments.to_a
          list = args.first
          next unless list.is_a?(Prism::LocalVariableReadNode) && empties?(one, list.name) && wanted_empty?(test, list.name)
          nodes = [*args.drop(1)] #: Array[Prism::Node]
          nodes.each { nodes.concat(_1.compact_child_nodes) }
          nodes.each { found[_1] = true }
        end
      end
      @failures = found
    end
  end
end
