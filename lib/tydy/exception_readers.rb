# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # What the project's Ruby and templates may read of the NoMethodError that
  # a call on nil raises. Nil still raises after a rename, but the exception
  # carries the old selector, and a caller can read it even if the callee has
  # no rescue. Every way to hold an exception counts, but for these, which are
  # shown to read no selector:
  # - a `rescue Klass => error` or an `error = assert_raises(Klass)` where no
  #   NoMethodError is a Klass, and the code asks the exception only for what
  #   holds none of another exception;
  # - an `assert_raises` whose value nobody reads;
  # - a computed send with no argument, where no trace event can exist;
  # - the handler of the `bin/bundle` that Bundler wrote (BundlerBinstub);
  # - a handler, or an assertion, whose every read gives the same under both
  #   names (ExceptionUses), and a handler that only reports the exception to a
  #   person (ReportedExceptions), which a rename says as an assumption.
  # It reads the project's text and its RBS, never a library's body, as the
  # rest of tydy does: a library that catches the error itself is not seen.
  class ExceptionReaders
    # @rbs @source: Source
    # @rbs @hierarchy: Hierarchy
    # @rbs @templates: Templates?
    # @rbs @scripts: OwnScripts
    # @rbs @bodies: ReplacedBodies
    # @rbs @places: Hash[String, String?]
    # @rbs @uses: ExceptionUses
    # @rbs @reports: ReportedExceptions
    # @rbs @reported: Hash[String, Array[Integer]]
    # @rbs @tags: Hash[String, Prism::Node?]
    # @rbs @texts: Array[Prism::Node]?
    # @rbs @test_texts: Array[Prism::Node]?
    # @rbs @test_files: Array[Prism::Node]?
    # @rbs @assumed: String?
    # @rbs @facts: Hash[Symbol, bool]
    # @rbs @apart: Hash[[String, String], String?]
    # @rbs @written_constants: Array[String]?
    # @rbs @opened: Array[String]?

    # A trace callback, a walk over every object, and exception assertions can expose the original
    # exception without a rescue clause in the project's own code.
    OBSERVERS = %w[TracePoint ObjectSpace raised_exception assert_raise assert_raises assert_raise_with_message raise_error raise_exception].freeze #: Array[String]
    EXCEPTION_TEXT = Regexp.union(/\brescue\b|\$(?:!|@|ERROR_)/, *OBSERVERS) #: Regexp

    LOOKUPS = %i[method public_method instance_method public_instance_method].freeze #: Array[Symbol]
    SENDS = %i[send public_send __send__ try try!].freeze #: Array[Symbol]
    DISPATCH_TEXT = /\b(?:#{Regexp.union(*(LOOKUPS + SENDS).map(&:to_s))}|alias_method)(?![[:alnum:]_])/ #: Regexp

    # An exception raised while another is handled keeps that one as its
    # cause. Any of these can take the cause from an exception of a class
    # that is no NoMethodError, or take the exception from a local unseen.
    UNWRAPS = %w[cause full_message detailed_message binding local_variable_get eval].freeze #: Array[String]
    # The methods that say what an exception's message is.
    MESSAGE = %w[message to_s exception detailed_message full_message].freeze #: Array[String]
    # Ruby's own classes above a project's error, whose message is what the
    # code that raised it gave.
    PLAIN = %w[::StandardError ::RuntimeError ::ArgumentError ::Exception].freeze #: Array[String]
    # What a library's exception answers with no text of another exception,
    # as its body says: RecordInvalid takes a record and makes its message
    # of the record's validation errors, and ruby-vips hands Vips::Error its
    # own words or the ones of libvips. Read the body before adding a row.
    # Ruby raises the errors of a socket and a file with the words of the
    # system or its own, and a library that puts the text of another one there
    # caught that one itself. OptionParser makes its message of the arguments.
    # Another class may carry one: ActionView::Template::Error gives the
    # message of the exception that the template raised.
    LIBRARY = { "::IOError" => %w[message], "::SystemCallError" => %w[message], "::SocketError" => %w[message], "::OpenSSL::SSL::SSLError" => %w[message], "::OptionParser::ParseError" => %w[message],
                "::ActiveRecord::RecordInvalid" => %w[message record], "::Vips::Error" => %w[message] }.freeze #: Hash[String, Array[String]]

    ASSERTIONS = %i[assert_raises assert_raise].freeze #: Array[Symbol]
    # The assertions of Active Support that give back what their block gave.
    WRAPPERS = %i[assert_difference assert_no_difference assert_changes assert_no_changes assert_nothing_raised].freeze #: Array[Symbol]
    # The methods of Ruby's own that give back what their block gave.
    OPENERS = %w[File.open Tempfile.create Dir.mktmpdir Timeout.timeout].freeze #: Array[String]
    # What has to have the library's or Ruby's own body for the value of an
    # assertion to go nowhere.
    RUNNERS = [*ASSERTIONS, :test, :each, *WRAPPERS].freeze #: Array[Symbol]
    # The calls that take a symbol of such a name and define no method by it.
    ASKS = %i[to_enum enum_for respond_to? group].freeze #: Array[Symbol]
    # The library calls that define a method by a string too.
    MACROS = [*ReplacedBodies::DEFINERS.map(&:to_sym), :attr, :attr_reader, :attr_accessor, :let, :let!, :subject, :scope, :new, :define].freeze #: Array[Symbol]
    # What can give the name of a test that no text spells.
    LISTS = %i[instance_methods public_instance_methods private_instance_methods methods public_methods private_methods singleton_methods
      runnable_methods method_added singleton_method_added run_one_method test_methods].freeze #: Array[Symbol]

    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs templates: Templates?
    def initialize(source, hierarchy, templates) #: void
      @source = source
      @hierarchy = hierarchy
      @templates = templates
      @scripts = OwnScripts.new(source)
      @bodies = ReplacedBodies.new(source, MESSAGE + %w[class ===] + RUNNERS.map(&:to_s), literals: false)
      @places = {}
      @uses = ExceptionUses.new(->(name) { made?(name) }) { texts }
      @reports = ReportedExceptions.new(@uses) { texts }
      @reported = {}
      @tags = {}
      @texts = nil
      @test_texts = nil
      @test_files = nil
      @assumed = nil
      @facts = {}
      @apart = {}
    end

    # The first place that may read the exception of a call in the file, or
    # nil where none can.
    # @rbs path: String
    def first(path) #: String?
      # A template's text is no Ruby tree. A handler or the current exception
      # there is enough to keep the refusal.
      @source.template_paths.each { return _1 if @source.text(_1).match?(EXCEPTION_TEXT) }
      (@source.ruby_paths | @bodies.programs).each do |file|
        next if (file != path && @scripts.include?(file)) || binstub?(file)
        found = place(file)
        return found if found
      end
      # Prefer an actual observer over an unrelated escape in markup. An
      # escaped selector cannot be decoded in a text with no tree, and the
      # Ruby that the template was compiled to has one.
      @source.template_paths.find { compiled(_1) ? place(_1) : (text = @source.text(_1)).match?(DISPATCH_TEXT) || text.include?("\\") }
    end

    # The handlers that only report the exception, as `file:line`, in the files
    # read so far.
    def reported = @reported.flat_map { |file, lines| lines.map { |line| "#{file}:#{line}" } } #: Array[String]

    # The place of a send that the last answer of none takes to run no test,
    # or nil where that answer takes nothing for granted.
    attr_reader :assumed #: String?

    private

    # Whether the file is the one Bundler wrote, whose handler sees only what
    # activating Bundler raises. A `gem` or a `require` of the project's own
    # would run there too.
    # @rbs file: String
    def binstub?(file) #: bool
      BundlerBinstub.written?(@source.text(file)) &&
        !fact(:activation) { texts.any? { _1.is_a?(Prism::DefNode) && %i[gem require].include?(_1.name) } || @bodies.any? || made?("gem") || made?("require") }
    end

    # @rbs file: String
    def place(file) #: String?
      return @places[file] if @places.key?(file)
      tree = compiled(file) || @source.tree(file).value
      text = tree.slice.scrub
      # A quoted selector can spell an observer with escape sequences.
      line = if text.match?(EXCEPTION_TEXT) || text.match?(DISPATCH_TEXT) || text.include?("\\")
        reported = [] #: Array[Integer]
        found = walk(tree, [], reported, file)
        @reported[file] = reported.uniq
        found&.location&.start_line
      end
      @places[file] = line && "#{file}:#{line}"
    end

    # The Ruby that a template was compiled to, where the folder has it and it
    # parses, or else the Ruby of its ERB tags. A Ruby file has none.
    # @rbs file: String
    def compiled(file) #: Prism::Node?
      return unless @source.template_paths.include?(file)
      @templates&.compiled_tree(file) || @tags.fetch(file) { @tags[file] = TemplateText.tree(file, @source.text(file)) }
    end

    # The first node, in the order of the text, that may hold the exception.
    # @rbs node: Prism::Node
    # @rbs parents: Array[Prism::Node]
    # @rbs reported: Array[Integer] -- takes the line of each handler that only reports
    # @rbs file: String
    def walk(node, parents, reported, file) #: Prism::Node?
      if reads?(node, parents)
        use = reported_use(node, parents, file) if node.is_a?(Prism::RescueNode)
        return node unless use
        reported << node.location.start_line if use == :report
      end
      inner = [*parents, node]
      node.compact_child_nodes.each do |child|
        found = walk(child, inner, reported, file)
        return found if found
      end
      nil
    end

    # @rbs node: Prism::Node
    # @rbs parents: Array[Prism::Node]
    def reads?(node, parents) #: bool
      case node
      when Prism::ConstantReadNode, Prism::ConstantPathNode then OBSERVERS.include?(node.name.to_s)
      when Prism::AliasMethodNode
        old = node.old_name
        !old.is_a?(Prism::SymbolNode) || DISPATCH_TEXT.match?(old.unescaped.scrub) || OBSERVERS.include?(old.unescaped)
      when Prism::CallNode
        return !(ASSERTIONS.include?(node.name) && harmless_assertion?(node, parents)) if OBSERVERS.include?(node.name.to_s)
        dispatches?(node)
      when Prism::SymbolNode, Prism::StringNode then OBSERVERS.include?(node.unescaped)
      when Prism::RescueNode
        # Even a handler in another file can pass the exception on.
        # Its class list can include aliases, splats or expressions.
        !node.reference.nil? && !harmless_rescue?(node, parents)
      when Prism::GlobalVariableReadNode then %w[$! $@ $ERROR_INFO $ERROR_POSITION].include?(node.name.to_s)
      else false
      end
    end

    # A computed selector can invoke an assertion with a block, read a trace
    # event without arguments, or fetch a Method.
    # @rbs node: Prism::CallNode
    def dispatches?(node) #: bool
      args = Array(node.arguments&.arguments)
      splat = args.any? { _1.is_a?(Prism::SplatNode) }
      return false unless node.name == :alias_method || LOOKUPS.include?(node.name) ||
        (SENDS.include?(node.name) && (node.block || args.size <= 1 || splat))
      selector = node.name == :alias_method ? args[1] : args.first
      if selector.is_a?(Prism::StringNode) || selector.is_a?(Prism::SymbolNode)
        return OBSERVERS.include?(selector.unescaped) || DISPATCH_TEXT.match?(selector.unescaped.scrub)
      end
      return true if node.block || splat || !SENDS.include?(node.name)
      fact(:trace) { texts.any? { traces?(_1) } }
    end

    # Whether a node may make a TracePoint: its name in any part of a text, or
    # a `new` with a block on a class that the text does not name.
    # @rbs node: Prism::Node
    def traces?(node) #: bool
      case node
      when Prism::ConstantReadNode, Prism::ConstantPathNode then OBSERVERS.include?(node.name.to_s)
      when Prism::SymbolNode, Prism::StringNode then node.unescaped.include?("Trace")
      when Prism::CallNode
        args = Array(node.arguments&.arguments)
        name = SENDS.include?(node.name) && (sent = args.first).is_a?(Prism::SymbolNode) ? sent.unescaped.to_sym : node.name
        receiver = node.receiver
        %i[new trace].include?(name) && !node.block.nil? && !receiver.nil? && !receiver.is_a?(Prism::SelfNode) &&
          !receiver.is_a?(Prism::ConstantReadNode) && !receiver.is_a?(Prism::ConstantPathNode)
      else false
      end
    end

    # @rbs node: Prism::RescueNode
    # @rbs parents: Array[Prism::Node]
    def harmless_rescue?(node, parents) #: bool
      reference = node.reference
      return false unless reference.is_a?(Prism::LocalVariableTargetNode) && !node.exceptions.empty?
      classes = classes_of(node.exceptions, parents) or return false
      asked_safely?(reference.name, parents, classes)
    end

    # What a handler that does nothing with the exception but report it does,
    # or nil for another one. What it raises carries the exception as its
    # cause, so nobody may read one.
    # @rbs node: Prism::RescueNode
    # @rbs parents: Array[Prism::Node]
    # @rbs file: String
    def reported_use(node, parents, file) #: (:report | :nothing)?
      @reports.use(node, parents, file) unless unwrapped?
    end

    # Minitest and test-unit give the exception as the value of the call.
    # Where nobody reads it, the test passes or fails the same: an exception
    # that the assertion lets through ends the test before and after.
    # @rbs node: Prism::CallNode
    # @rbs parents: Array[Prism::Node]
    def harmless_assertion?(node, parents) #: bool
      return false unless node.receiver.nil? && node.block.is_a?(Prism::BlockNode) && !own_runner?
      return true if dropped?(node, parents)
      write = parents.last
      return false unless write.is_a?(Prism::LocalVariableWriteNode) && dropped?(write, parents[0...-1].to_a)
      scope = ExceptionUses.scope(parents)
      return true if scope && !unwrapped? && ExceptionUses.each(scope, write.name) { @uses.same?(_1) }
      given = Array(node.arguments&.arguments)
      return false if given.empty?
      classes = classes_of(given, parents) or return false
      asked_safely?(write.name, parents, classes)
    end

    # Whether the project may give an assertion, `test`, or the `each` of a
    # list a body of its own: by a name that it writes out, in any form, or
    # by one that it makes.
    def own_runner? #: bool
      fact(:own_runner) { @bodies.any? || texts.any? { names_runner?(_1) } }
    end

    # @rbs node: Prism::Node
    def names_runner?(node) #: bool
      case node
      when Prism::DefNode then RUNNERS.include?(node.name)
      when Prism::AliasMethodNode then runner?(node.new_name)
      when Prism::CallNode
        # An attribute is given a value, as `service = :test` is.
        return false if node.attribute_write?
        args = Array(node.arguments&.arguments)
        args.any? { |arg| runner?(arg) && (arg.is_a?(Prism::SymbolNode) ? !ASKS.include?(node.name) : MACROS.include?(node.name)) }
      else false
      end
    end

    # @rbs node: Prism::Node
    def runner?(node) #: bool
      (node.is_a?(Prism::SymbolNode) || node.is_a?(Prism::StringNode)) && RUNNERS.any? { |one| one.to_s == node.unescaped }
    end

    # Whether the value of a node goes nowhere: it is a statement before the
    # last, or the last of a body whose value the runner drops.
    # @rbs node: Prism::Node
    # @rbs parents: Array[Prism::Node]
    def dropped?(node, parents) #: bool
      parent = parents.last
      above = parents[0...-1].to_a
      case parent
      when Prism::StatementsNode then !parent.body.last.equal?(node) || dropped?(parent, above)
      when Prism::ProgramNode then true
      when Prism::IfNode, Prism::UnlessNode then parent.predicate.equal?(node) ? false : dropped?(parent, above)
      when Prism::ElseNode, Prism::BeginNode, Prism::RescueNode, Prism::EnsureNode then dropped?(parent, above)
      when Prism::DefNode then parent.name.start_with?("test_") && parent.receiver.nil? && !test_read?(parent.name.to_s)
      when Prism::BlockNode
        call = above.last
        return false unless call.is_a?(Prism::CallNode)
        # The `each` of a list written there gives the list, and `test "..." do`
        # of Active Support defines a method, whose name it makes of the text.
        return call.receiver.is_a?(Prism::ArrayNode) if call.name == :each
        return dropped?(call, above[0...-1].to_a) if gives_back?(call, above)
        call.name == :test && call.receiver.nil? && !(named = test_named(call)).nil? && !test_read?(named)
      else false
      end
    end

    # Whether the value of the call's block goes nowhere but into the value of
    # the call: an assertion that gives back what its block gave, or a method
    # of the project that only yields.
    # @rbs call: Prism::CallNode
    # @rbs parents: Array[Prism::Node]
    # @rbs owner: String -- the class or module around the call
    def gives_back?(call, parents, owner: owner_in(parents)) #: bool
      receiver = call.receiver
      return !own_runner? if receiver.nil? && WRAPPERS.include?(call.name)
      name = call.name.to_s
      if receiver.nil?
        found = @hierarchy.answered_by(owner, name) or return false
        # An object of a class below may answer with another body.
        return false if defs_of(name).any? { |_, at| @hierarchy.below(owner).include?(at) }
        yields_back?(found, name, singleton: false)
      elsif constant?(receiver)
        return true if OPENERS.include?(receiver.slice.delete_prefix("::") + ".#{name}") && !own_opener?
        named = @hierarchy.classes_named(receiver.slice.delete_prefix("::"), owner)
        !named.nil? && named.one? && yields_back?(named.first.to_s, name, singleton: true)
      else
        false
      end
    end

    # Whether the project opens one of Ruby's classes of OPENERS.
    def own_opener? #: bool
      names = OPENERS.map { _1[/\A\w+/].to_s }
      fact(:own_opener) do
        texts.any? do |node|
          case node
          when Prism::ClassNode, Prism::ModuleNode then names.include?(ExceptionUses.constant(node.constant_path).to_s.split("::").last)
          when Prism::SingletonClassNode then names.include?(ExceptionUses.constant(node.expression))
          when Prism::DefNode then names.include?(ExceptionUses.constant(node.receiver))
          when Prism::CallNode then ExceptionUses.mixes?(node, names)
          else false
          end
        end || !(names & written_constants).empty?
      end
    end

    # Whether the one body of the method does nothing with its block but
    # yield to it, where the value goes nowhere or is what the method gives.
    # @rbs owner: String
    # @rbs name: String
    # @rbs singleton: bool
    def yields_back?(owner, name, singleton:) #: bool
      key = :"yields #{owner} #{name} #{singleton}" #: Symbol
      known = @facts[key]
      return known unless known.nil?
      # A body that calls itself asks again on the way.
      @facts[key] = false
      return false if made?(name)
      bodies = defs_of(name).filter_map { |node, at| node if at == owner }
      body = bodies.first
      return false unless bodies.one? && body && body.receiver.is_a?(Prism::SelfNode) == singleton && body.parameters&.block.nil?
      @facts[key] = only_yields?(body, [], body, owner)
    end

    # Each def of the name, with the class or module it is written in.
    # @rbs name: String
    def defs_of(name) #: Array[[Prism::DefNode, String]]
      found = [] #: Array[[Prism::DefNode, String]]
      @source.ruby_paths.each do |path|
        @source.marks(path).each { |v| (node = v.node).is_a?(Prism::DefNode) && node.name.to_s == name && found << [node, v.owner] }
      end
      found
    end

    # @rbs node: Prism::Node
    # @rbs parents: Array[Prism::Node]
    # @rbs body: Prism::DefNode
    # @rbs owner: String -- the class or module of the def
    def only_yields?(node, parents, body, owner) #: bool
      case node
      when Prism::YieldNode then return false unless passed_on?(node, parents, body, owner)
      when Prism::ForwardingSuperNode, Prism::SuperNode then return false
      when Prism::CallNode then return false if %i[binding eval instance_eval instance_exec].include?(node.name) && node.receiver.nil?
      end
      node.compact_child_nodes.all? { only_yields?(_1, [*parents, node], body, owner) }
    end

    # Whether a value in the def goes nowhere, or is what the def gives.
    # @rbs node: Prism::Node
    # @rbs parents: Array[Prism::Node]
    # @rbs body: Prism::DefNode
    # @rbs owner: String
    def passed_on?(node, parents, body, owner) #: bool
      parent = parents.last
      above = parents[0...-1].to_a
      case parent
      when Prism::StatementsNode then !parent.body.last.equal?(node) || passed_on?(parent, above, body, owner)
      when Prism::BeginNode, Prism::EnsureNode, Prism::RescueNode, Prism::ElseNode then passed_on?(parent, above, body, owner)
      when Prism::DefNode then parent.equal?(body)
      when Prism::BlockNode then (call = above.last).is_a?(Prism::CallNode) && gives_back?(call, above, owner: owner) && passed_on?(call, above[0...-1].to_a, body, owner)
      else false
      end
    end

    # Whether code of the project may read what a test method gives: a text
    # spells its name outside its own def, a second body of the name can take
    # it with `super`, or a file of tests sends a name
    # that the text does not show. Such a send outside the tests is assumed
    # to run no test.
    # @rbs name: String
    def test_read?(name) #: bool
      fact(:"read #{name}") { texts.any? { spells?(_1, name) } || written_again?(name) } ||
        fact(:lists_tests) { texts.any? { lists_tests?(_1) } } ||
        fact(:sends_in_tests) { test_texts.any? { _1.is_a?(Prism::CallNode) && sends_unseen?(_1) && !constant?(_1.receiver) } } ||
        assuming_sends
    end

    # Whether the texts write a test of the name twice, in any two classes or
    # modules, where one of the bodies has a `super`, which may give it the
    # value of the other. A `test` whose name no text shows counts as one.
    # @rbs name: String
    def written_again?(name) #: bool
      found = texts.select do |node|
        case node
        when Prism::DefNode then node.name.to_s == name
        when Prism::CallNode then node.name == :test && node.arguments && node.block && [nil, name].include?(test_named(node))
        else false
        end
      end
      found.size > 1 && found.any? { _1.slice.include?("super") }
    end

    # The method that Active Support makes of `test "a name" do`.
    # @rbs call: Prism::CallNode
    def test_named(call) #: String?
      name = call.arguments&.arguments&.first
      "test_#{name.unescaped.scrub.gsub(/\s+/, "_")}" if name.is_a?(Prism::StringNode)
    end

    # Notes the first send of a name that no text shows. It reads a test only
    # where it gets hold of an object of the test's class, and a list of the
    # ways to one never ended: self, a `dup`, a hook, a class of the library.
    # So a rename says this instead of asking the code.
    def assuming_sends #: bool
      return false if @assumed
      (@source.ruby_paths | @bodies.programs | @source.template_paths).each do |file|
        tree = compiled(file) || (@source.tree(file).value unless @source.template_paths.include?(file)) or next
        nodes = [tree] #: Array[Prism::Node]
        nodes.each { nodes.concat(_1.compact_child_nodes) }
        found = nodes.find { sends_unseen?(_1) } or next
        @assumed = "#{file}:#{found.location.start_line}"
        break
      end
      false
    end

    # Ruby joins literals that stand side by side (`"te" "st_call"`), so they
    # are read as one, also where they stand in a string of code.
    # @rbs node: Prism::Node
    # @rbs name: String
    def spells?(node, name) #: bool
      case node
      when Prism::CallNode then node.name.to_s == name
      when Prism::SymbolNode, Prism::StringNode then spelled?(node.unescaped.scrub, name)
      when Prism::InterpolatedStringNode, Prism::InterpolatedSymbolNode
        spelled?(node.parts.map { _1.is_a?(Prism::StringNode) ? _1.unescaped.scrub : "\0" }.join, name)
      else false
      end
    end

    # @rbs text: String
    # @rbs name: String
    def spelled?(text, name) #: bool
      return true if text.include?(name) || text.gsub(/(["'])(?:\s|\\\n)*["']/, "").include?(name)
      start = text[/\A[^\0]*/].to_s
      start.start_with?("test_") && name.start_with?(start)
    end

    # @rbs node: Prism::Node
    def lists_tests?(node) #: bool
      case node
      when Prism::CallNode, Prism::DefNode then LISTS.include?(node.name)
      when Prism::SymbolNode, Prism::StringNode then LISTS.any? { |one| one.to_s == node.unescaped }
      else false
      end
    end

    # A send of a name that the text does not show. A test takes no argument.
    # @rbs node: Prism::Node
    def sends_unseen?(node) #: bool
      return false unless node.is_a?(Prism::CallNode) && (SENDS + LOOKUPS).include?(node.name)
      args = Array(node.arguments&.arguments)
      return false unless args.one? || args.any? { _1.is_a?(Prism::SplatNode) }
      !args.first.is_a?(Prism::SymbolNode) && !args.first.is_a?(Prism::StringNode)
    end

    # @rbs node: Prism::Node?
    def constant?(node) = node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode) #: bool

    # Every node of the files that hold tests.
    def test_texts #: Array[Prism::Node]
      @test_texts ||= begin
        found = test_files.dup
        found.each { found.concat(_1.compact_child_nodes) }
        found
      end
    end

    # The files that hold tests, by their folder or their text.
    def test_files #: Array[Prism::Node]
      @test_files ||= @source.ruby_paths.select { test_file?(_1) }.map { @source.tree(_1).value }
    end

    # @rbs path: String
    def test_file?(path) #: bool
      path.match?(%r{(?:\A|/)(?:test|spec)/}) || @source.text(path).scrub.match?(/\btest_|\btest[ (]["']/)
    end

    # The full names of the classes that a handler lists, where each is a
    # class that no NoMethodError is one of. nil where one may be.
    # @rbs nodes: Array[Prism::Node]
    # @rbs parents: Array[Prism::Node]
    def classes_of(nodes, parents) #: Array[String]?
      owner = owner_in(parents)
      found = nodes.flat_map do |node|
        if node.is_a?(Prism::SplatNode)
          listed(node.expression) or return
        else
          [apart(node, owner) || return]
        end
      end
      found unless found.empty? || fact(:matcher) { texts.any? { matcher?(_1) } }
    end

    # A class can say with `===` of its own what a handler takes.
    # @rbs node: Prism::Node
    def matcher?(node) #: bool
      case node
      when Prism::DefNode then node.name == :===
      when Prism::SymbolNode, Prism::StringNode then node.unescaped == "==="
      else false
      end
    end

    # The classes of a frozen list that one constant of the project holds.
    # @rbs node: Prism::Node?
    def listed(node) #: Array[String]?
      return unless node.is_a?(Prism::ConstantReadNode)
      name = node.name.to_s
      return if texts.any? { (_1.is_a?(Prism::SymbolNode) || _1.is_a?(Prism::StringNode)) && _1.unescaped == name }
      writes = @source.ruby_paths.flat_map do |path|
        next [] unless @source.text(path).include?(name)
        found = [] #: Array[[Prism::Node, String]]
        @source.each_visit(path) { |v| found << [v.node, v.owner] if writes_constant?(v.node, name) }
        found
      end
      return unless writes.one?
      write, owner = writes.fetch(0)
      return unless write.is_a?(Prism::ConstantWriteNode)
      freeze = write.value
      return unless freeze.is_a?(Prism::CallNode) && freeze.name == :freeze && freeze.arguments.nil?
      list = freeze.receiver
      return unless list.is_a?(Prism::ArrayNode) && !list.elements.empty?
      list.elements.map { apart(_1, owner) || return }
    end

    # @rbs node: Prism::Node
    # @rbs name: String
    def writes_constant?(node, name) #: bool
      case node
      when Prism::ConstantWriteNode, Prism::ConstantOrWriteNode, Prism::ConstantAndWriteNode, Prism::ConstantOperatorWriteNode, Prism::ConstantTargetNode, Prism::ConstantPathTargetNode
        node.name.to_s == name
      when Prism::ConstantPathWriteNode, Prism::ConstantPathOrWriteNode, Prism::ConstantPathAndWriteNode, Prism::ConstantPathOperatorWriteNode
        node.target.name.to_s == name
      else false
      end
    end

    # The class that a constant in the body of `owner` names, where no
    # NoMethodError is one. Every class that the nesting may find has to be
    # apart, and no text may write a constant of the path.
    # @rbs node: Prism::Node
    # @rbs owner: String
    def apart(node, owner) #: String?
      return unless node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)
      path = node.slice
      return unless path.match?(/\A(?:::)?[A-Z]\w*(?:::[A-Z]\w*)*\z/)
      key = [path, path.start_with?("::") ? "" : owner] #: [String, String]
      return @apart[key] if @apart.key?(key)
      found = @hierarchy.classes_named(path.delete_prefix("::"), key.last) || []
      fits = found.any? && found.all? { @hierarchy.under?(_1, "::StandardError") || @hierarchy.under?(_1, "::ScriptError") } &&
        found.none? { @hierarchy.under?("::NoMethodError", _1) || @hierarchy.under?(_1, "::NoMethodError") } &&
        (path.split("::") & written_constants).empty?
      @apart[key] = fits ? found.first : nil
    end

    # Each name that a text writes as a constant, or may by `const_set`.
    def written_constants #: Array[String]
      @written_constants ||= texts.filter_map do |node|
        case node
        when Prism::ConstantWriteNode, Prism::ConstantOrWriteNode, Prism::ConstantAndWriteNode, Prism::ConstantOperatorWriteNode, Prism::ConstantTargetNode, Prism::ConstantPathTargetNode then node.name.to_s
        when Prism::ConstantPathWriteNode, Prism::ConstantPathOrWriteNode, Prism::ConstantPathAndWriteNode, Prism::ConstantPathOperatorWriteNode then node.target.name.to_s
        when Prism::SymbolNode, Prism::StringNode then node.unescaped if node.unescaped.b.match?(/\A[A-Z]\w*\z/n)
        end
      end.uniq
    end

    # Whether the code asks the exception in the local only for what holds
    # nothing of another exception. Any other read hands it on.
    # @rbs name: Symbol
    # @rbs parents: Array[Prism::Node]
    # @rbs classes: Array[String]
    def asked_safely?(name, parents, classes) #: bool
      return false if unwrapped?
      scope = parents.rindex { _1.is_a?(Prism::DefNode) || _1.is_a?(Prism::ClassNode) || _1.is_a?(Prism::ModuleNode) || _1.is_a?(Prism::SingletonClassNode) || _1.is_a?(Prism::ProgramNode) }
      body = scope && parents[scope]
      body ? reads_safe?(body, nil, name, classes) : false
    end

    # @rbs node: Prism::Node
    # @rbs parent: Prism::Node?
    # @rbs name: Symbol
    # @rbs classes: Array[String]
    def reads_safe?(node, parent, name, classes) #: bool
      case node
      when Prism::LocalVariableReadNode
        if node.name == name
          return false unless parent.is_a?(Prism::CallNode) && parent.receiver.equal?(node) && parent.arguments.nil? && parent.block.nil?
          return classes.all? { plain?(_1, parent.name.to_s) }
        end
      when Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode, Prism::LocalVariableOperatorWriteNode
        return false if node.name == name
      end
      node.compact_child_nodes.all? { reads_safe?(_1, node, name, classes) }
    end

    # Whether code that runs may give a method of the name, which a macro of
    # the project or a string of code then writes and no class shows.
    # @rbs method: String
    def made?(method) #: bool
      return false if (MESSAGE + %w[class ===]).include?(method)
      fact(:"made #{method}") { ReplacedBodies.new(@source, [method], literals: false).any? }
    end

    # Whether a method of an exception gives nothing of another exception.
    # @rbs owner: String
    # @rbs method: String
    def plain?(owner, method) #: bool
      return true if method == "class"
      return false if made?(method)
      return LIBRARY.fetch(owner).include?(method) && writers(owner, [method, *MESSAGE]).empty? if LIBRARY.key?(owner)
      above = @hierarchy.ancestors(owner, :instance)
      base = above.find { PLAIN.include?(_1) } or return false
      own = above.take_while { _1 != base }
      # A module or a library's class on the way may answer first.
      return false unless own.all? { @hierarchy.classes?([_1]) && opened.include?(_1) }
      return writers(owner, MESSAGE).empty? && @hierarchy.answered_by(owner, method) == "::Exception" if method == "message"
      written = writers(owner, [method])
      written.any? && written.all? { _1.is_a?(Prism::CallNode) && %i[attr_reader attr_accessor].include?(_1.name) } &&
        own.include?(@hierarchy.answered_by(owner, method))
    end

    # The classes that the project's Ruby opens, by each way to read the name.
    def opened #: Array[String]
      @opened ||= @source.ruby_paths.flat_map do |path|
        found = [] #: Array[String]
        @source.each_visit(path) do |v|
          node = v.node
          found.concat(@hierarchy.classes_named(node.constant_path.slice.delete_prefix("::"), v.owner) || []) if node.is_a?(Prism::ClassNode)
        end
        found
      end.uniq
    end

    # What writes one of the methods where an object of the class may find it:
    # in any class or module whose last name is the one of an ancestor or of
    # a class below it, whose objects the handler takes too, or
    # through a receiver or a name that the text does not show.
    # @rbs owner: String
    # @rbs methods: Array[String]
    def writers(owner, methods) #: Array[Prism::Node]
      lasts = [owner, *@hierarchy.below(owner)].flat_map { @hierarchy.ancestors(_1, :instance) }.uniq.map { _1.split("::").last }
      @source.ruby_paths.flat_map do |path|
        found = [] #: Array[Prism::Node]
        @source.each_visit(path) do |v|
          node = v.node
          at = lasts.include?(v.owner.split("::").last) && v.owner != "::Object"
          case node
          when Prism::DefNode then found << node if at && methods.include?(node.name.to_s)
          when Prism::AliasMethodNode
            name = node.new_name
            found << node if at && !(name.is_a?(Prism::SymbolNode) && !methods.include?(name.unescaped))
          when Prism::CallNode
            args = Array(node.arguments&.arguments)
            case node.name
            when :attr_reader, :attr_accessor, :attr, :delegate, :define_method, :alias_method, :define_singleton_method
              next unless at || !node.receiver.nil?
              named = args.reject { _1.is_a?(Prism::KeywordHashNode) }
              named = named.take(1) unless node.name.start_with?("attr") || node.name == :delegate
              found << node unless named.all? { |one| (one.is_a?(Prism::SymbolNode) || one.is_a?(Prism::StringNode)) && !methods.include?(one.unescaped) }
            when :include, :prepend, :extend, :class_eval, :class_exec, :module_eval, :instance_eval
              found << node if at || (node.receiver.is_a?(Prism::ConstantReadNode) || node.receiver.is_a?(Prism::ConstantPathNode)) && lasts.include?(node.receiver.name.to_s)
            end
          end
        end
        found
      end
    end

    # Whether the project may read an exception through another one. The text
    # of a failed assertion is for a person alone.
    def unwrapped? #: bool
      fact(:unwraps) { @bodies.any? || texts.any? { unwraps?(_1) && !@reports.failure_text?(_1) } }
    end

    # @rbs node: Prism::Node
    def unwraps?(node) #: bool
      case node
      when Prism::CallNode then UNWRAPS.include?(node.name.to_s)
      when Prism::SymbolNode, Prism::StringNode then UNWRAPS.include?(node.unescaped)
      else false
      end
    end

    # The class or module around a node, as Source names an owner.
    # @rbs parents: Array[Prism::Node]
    def owner_in(parents) #: String
      names = parents.filter_map { _1.constant_path.slice if _1.is_a?(Prism::ClassNode) || _1.is_a?(Prism::ModuleNode) }
      "::" + names.join("::")
    end

    # Every node of the project's Ruby and of its compiled templates.
    def texts #: Array[Prism::Node]
      @texts ||= begin
        found = (@source.ruby_paths | @bodies.programs).map { @source.tree(_1).value } + @source.template_paths.filter_map { compiled(_1) } #: Array[Prism::Node]
        found.each { found.concat(_1.compact_child_nodes) }
        found
      end
    end

    # @rbs name: Symbol
    # @rbs &block: () -> bool
    def fact(name, &block) #: bool
      @facts.fetch(name) { @facts[name] = block.call }
    end
  end
end
