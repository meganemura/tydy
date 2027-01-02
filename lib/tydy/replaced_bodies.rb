# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Whether the project may give a method of one of some names another body,
  # on whatever class. It asks how a body gets its name, and never on which
  # class it lands: a def, an alias, a call that defines one by a name it is
  # handed, code in a string, and a method that runs by a name made at run
  # time, since that may be any of these. Each place must show in full what
  # it names. A name that only a parameter holds counts as shown where every
  # call of the method writes a symbol for it.
  #
  # A file of any name may be loaded, so each that Ruby can parse is read,
  # and one that it cannot parse is no program. It takes for granted that no
  # library replaces the method, or calls a method of the project by a name
  # that the project hands it and no text spells: it reads no library's body.
  class ReplacedBodies
    # @rbs @source: Source
    # @rbs @names: Array[String]
    # @rbs @literals: bool
    # @rbs @alone: Regexp?
    # @rbs @words: Regexp
    # @rbs @made: Regexp
    # @rbs @constants: Array[String]
    # @rbs @extended: String?
    # @rbs @trees: Hash[String, Prism::Node]?
    # @rbs @index: Hash[String, Array[Prism::Node]]?
    # @rbs @found: bool?

    # Each takes the name of the method that it makes, or the method that
    # stands in for another, as its arguments.
    DEFINERS = %w[define_method define_singleton_method alias_method redefine_method redefine_singleton_method
      delegate def_delegator def_delegators def_instance_delegator def_instance_delegators instance_delegate
      def_single_delegator def_single_delegators single_delegate stub stubs expects receive].freeze #: Array[String]
    EVALUATORS = %w[eval class_eval module_eval instance_eval].freeze #: Array[String]
    SENDS = %w[send public_send __send__ try try! to_enum enum_for].freeze #: Array[String]
    CAPTURES = %w[method public_method singleton_method instance_method public_instance_method].freeze #: Array[String]
    MIXERS = %w[include extend prepend append_features extend_object prepend_features refine].freeze #: Array[String]
    # What a symbol must not name, since the call that takes it then defines
    # a method, runs a string, or looks another such method up.
    HANDLES = (DEFINERS + EVALUATORS + SENDS + CAPTURES + %w[to_proc inject reduce]).freeze #: Array[String]
    # The names that define a method and are no common words.
    NAMED = (DEFINERS - %w[stub stubs expects receive delegate] + EVALUATORS - %w[eval]).freeze #: Array[String]
    # The actions of Capybara that take the text of a button or a link and do
    # nothing with it but look for it on the page.
    CLICKS = %i[click_on click_button click_link click_link_or_button].freeze #: Array[Symbol]
    # A word that a file with no Ruby name must hold before it is parsed. Each
    # way above spells one of them.
    HINTS = /define|alias|eval|send|deleg|method|stub|expects|receive|try|enum|to_proc|inject|reduce|InstructionSequence|ERB|rescue|Trace|ERROR_|\$!|\bdef\b/n #: Regexp

    # @rbs source: Source
    # @rbs names: Array[String]
    # @rbs literals: bool -- whether a name the project writes out counts, or only one that it makes
    # @rbs constants: Array[String] -- modules whose every use may replace a body
    # @rbs extended: String? -- the one of them that `extend` leaves as it is
    # @rbs alone: bool -- whether a literal counts only where the name is all of it, or where its text
    #   defines something. The name as a word of a sentence or of a path reaches no macro as a name.
    def initialize(source, names, literals: true, constants: [], extended: nil, alone: false) #: void
      @source = source
      @names = names
      @literals = literals
      @constants = constants
      @extended = extended
      @words = words(constants + NAMED)
      @made = words(names + constants + NAMED)
      @alone = /\A(?:#{Regexp.union(*names)})\z|\b(?:def|alias|attr|define|delegate)\w*\b.*#{words(names)}|#{@words}/m if alone
    end

    def any? #: bool
      found = @found
      return found unless found.nil?
      @found = templates? || trees.any? { |path, tree| replaces?(path, tree) }
    end

    # The names of the methods that an evaluated string gives a class, where
    # the project shows each text it can be and each one only writes defs. nil
    # where it does not, where a def there may make another method once it
    # runs, or where code elsewhere may pass a name that no text shows.
    # @rbs path: String
    # @rbs node: Prism::CallNode
    def coded_defs(path, node) #: Array[String]?
      return unless %w[class_eval module_eval].include?(node.name.to_s) && node.block.nil?
      code = node.arguments&.arguments&.first or return
      written = code.is_a?(Prism::StringNode) ? [code.unescaped] : texts(path, code)
      return if written.nil? || any?
      written.flat_map do |text|
        result = Prism.parse(text)
        return unless result.success?
        result.value.statements.body.map do |statement|
          return unless statement.is_a?(Prism::DefNode) && statement.receiver.nil? && statement.body&.breadth_first_search { |inner| changes?(inner) }.nil?
          statement.name.to_s
        end
      end.uniq
    end

    # The names that a send by a parameter can take, where each call of the
    # method writes a symbol there. nil where a call may pass another value.
    # @rbs path: String
    # @rbs read: Prism::LocalVariableReadNode
    def sent_names(path, read) #: Array[String]?
      symbols(path, read) unless any?
    end

    # The files that run with the project's code.
    def programs = trees.keys #: Array[String]

    private

    # Whether a node may give a class a method, or a body, or a module.
    # @rbs node: Prism::Node
    def changes?(node) #: bool
      case node
      when Prism::DefNode, Prism::AliasMethodNode, Prism::ClassNode, Prism::ModuleNode, Prism::SingletonClassNode then true
      when Prism::CallNode
        name = node.name.to_s
        [DEFINERS, EVALUATORS, SENDS, CAPTURES, MIXERS].any? { _1.include?(name) } || name.start_with?("attr")
      else false
      end
    end

    # @rbs found: Array[String]
    def words(found) = /(?<![[:alnum:]_])(?:#{Regexp.union(*found)})(?![[:alnum:]_])/ #: Regexp

    # A template's text is no Ruby tree. A send of one name hands nothing on
    # that could be defined or run, and any other whose name is no literal is
    # taken for one that does.
    def templates? #: bool
      @source.template_paths.any? do |path|
        text = @source.text(path).dup.force_encoding(Encoding::UTF_8).scrub
        # The name of a form's button or field is data for the page.
        text = text.gsub(/\bname: (?:"\w*"|'\w*')/, "") if @alone
        rest = text.gsub(/\b(?:#{Regexp.union(*SENDS)})\((?:"[^",]*"|[[:alnum:]_@.]+)\)(?!\s*(?:do\b|\{))/, "")
        rest.match?(@literals ? @made : @words) || rest.match?(/\beval\b\s*\(/) ||
          rest.match?(/(?:public_send|__send__|\.(?:send|try!?|method)\s*\(|\bsend\s*\()\s*(?![\s:"'])/) ||
          rest.match?(/(?:public_send|send|try!?|method)[\s(]\s*:?"[^"]*\#{/)
      end
    end

    # The project's Ruby, and each other file that `load` would run.
    # What a script in a process of its own replaces reaches no other file.
    def trees #: Hash[String, Prism::Node]
      @trees ||= begin
        scripts = OwnScripts.new(@source)
        found = @source.ruby_paths.reject { scripts.include?(_1) }.to_h { [_1, @source.tree(_1).value] } #: Hash[String, Prism::Node]
        @source.other_paths.each do |path|
          text = @source.text(path)
          next if text.include?("\0") || !(text.match?(HINTS) || text.match?(@made))
          next if signature?(path, text)
          parsed = @source.tree(path)
          found[path] = parsed.value if parsed.success? && !data?(parsed.value)
        end
        found
      end
    end

    # Signatures parse as Ruby where they hold no method. An alias is the one
    # statement there that gives a method a name in Ruby too.
    # @rbs path: String
    # @rbs text: String
    def signature?(path, text) #: bool
      return false unless path.end_with?(".rbs") && !text.match?(/\balias\s+\S*(?:#{Regexp.union(*@names)})/)
      RBS::Parser.parse_signature(text.dup.force_encoding(Encoding::UTF_8))
      true
    rescue RBS::ParsingError
      false
    end

    # A file that is one list or table, as JSON is, parses as Ruby too. Its
    # strings run nothing by themselves, and whoever runs one shows no name.
    # @rbs node: Prism::Node
    def data?(node) #: bool
      return false unless node.is_a?(Prism::ProgramNode)
      body = node.statements.body
      return true if body.empty?
      return false unless body.one? && (body.first.is_a?(Prism::HashNode) || body.first.is_a?(Prism::ArrayNode))
      node.breadth_first_search { |n| n.is_a?(Prism::DefNode) || n.is_a?(Prism::AliasMethodNode) || (n.is_a?(Prism::CallNode) && !Source.bare_send?(n)) }.nil?
    end

    # @rbs path: String
    # @rbs node: Prism::Node
    def replaces?(path, node) #: bool
      found =
        case node
        when Prism::DefNode then (@literals || path.empty?) && @names.include?(node.name.to_s)
        when Prism::AliasMethodNode then [node.new_name, node.old_name].any? { !clear?(path, _1) }
        when Prism::SymbolNode, Prism::StringNode then spelled?(node.unescaped, path)
        when Prism::InterpolatedStringNode, Prism::InterpolatedSymbolNode
          # Ruby joins adjacent literals into one name.
          spelled?(node.parts.map { _1.is_a?(Prism::StringNode) ? _1.unescaped : "\0" }.join, path)
        when Prism::ConstantReadNode, Prism::ConstantPathNode
          @constants.include?(node.name.to_s) || node.name == :InstructionSequence
        when Prism::CallNode then call?(path, node)
        else false
        end
      found || parts(node, path).any? { replaces?(path, _1) }
    end

    # Any use of a module but the named `extend` may open it or hand it on.
    # @rbs node: Prism::Node
    # @rbs path: String
    def parts(node, path) #: Array[Prism::Node]
      return [node.receiver, node.block].compact if @alone && node.is_a?(Prism::CallNode) && (click?(node) || loads?(node, path))
      return node.compact_child_nodes unless node.is_a?(Prism::CallNode) && node.name == :extend
      extended = Array(node.arguments&.arguments).reject { _1.slice.delete_prefix("::") == @extended }
      [node.receiver, *extended, node.block].compact
    end

    # Whether a call is Capybara's click on a text, where no text of the
    # project writes the action again, as a def or under its name.
    # @rbs node: Prism::CallNode
    def click?(node) #: bool
      return false unless CLICKS.include?(node.name)
      args = Array(node.arguments&.arguments)
      args.one? && args.first.is_a?(Prism::StringNode) && index.fetch(node.name.to_s, []).all?(Prism::CallNode)
    end

    # Whether a call names libraries alone, as `require "delegate"` does and
    # `library "delegate"` in a Steepfile, which the project never runs.
    # @rbs node: Prism::CallNode
    # @rbs path: String
    def loads?(node, path) #: bool
      return false unless node.receiver.nil? && Array(node.arguments&.arguments).all?(Prism::StringNode)
      return File.basename(path) == "Steepfile" if node.name == :library
      node.name == :require && index.fetch("require", []).all?(Prism::CallNode)
    end

    # @rbs text: String
    # @rbs path: String -- empty for code that the project makes
    def spelled?(text, path) #: bool
      return text.scrub.match?(@made) if path.empty?
      text.scrub.match?(@alone || (@literals ? @made : @words))
    end

    # @rbs path: String
    # @rbs node: Prism::CallNode
    def call?(path, node) #: bool
      name = node.name.to_s
      args = Array(node.arguments&.arguments)
      return true if node.block.is_a?(Prism::BlockArgumentNode) && !shown_block?(path, node.block)
      # RSpec's `receive` is a call on self, and a test may have its own.
      if DEFINERS.include?(name) then !own_receive?(path, node) && defines?(path, name, args)
      elsif EVALUATORS.include?(name) then !args.empty? && code?(path, args.fetch(0))
      elsif SENDS.include?(name) then sends?(path, node, args)
      elsif CAPTURES.include?(name) then !args.empty? && !clear?(path, args.fetch(0))
      elsif %w[inject reduce].include?(name) then node.block.nil? && !args.empty? && !clear?(path, args.fetch(-1))
      elsif name == "to_proc" then !node.receiver.is_a?(Prism::SymbolNode)
      elsif name == "new" then node.receiver&.slice&.delete_prefix("::") == "ERB"
      elsif %w[render render_to_string].include?(name) then inline?(args)
      else false
      end
    end

    # Each argument may be a name. An object that a name stands for, such as
    # the method in `define_method(:size, other)`, comes after the name.
    # @rbs path: String
    # @rbs name: String
    # @rbs args: Array[Prism::Node]
    def defines?(path, name, args) #: bool
      return args.any? { !clear?(path, _1) } if name.start_with?("def_") || name == "alias_method"
      if name == "delegate"
        *names, options = args
        unless options.is_a?(Prism::KeywordHashNode)
          names = args
          options = nil
        end
        return true if names.any? { !_1.is_a?(Prism::SymbolNode) && !_1.is_a?(Prism::StringNode) }
        given = options ? options.elements : [] #: Array[Prism::Node]
        keys = given.map { |pair| pair.is_a?(Prism::AssocNode) && (key = pair.key).is_a?(Prism::SymbolNode) ? key.unescaped : nil }
        # A prefix goes in front of each name, with an underscore.
        return keys.include?(nil) || (keys.include?("prefix") && names.any? { |n| @names.any? { _1.end_with?("_#{text_of(n)}") } })
      end
      # Without an argument, `stub` and the like are methods of the project.
      return false if args.empty?
      # `stubs(size: 1)` takes each key for a name.
      first = args.fetch(0)
      return !clear?(path, first) unless first.is_a?(Prism::KeywordHashNode) || first.is_a?(Prism::HashNode)
      first.elements.any? { !_1.is_a?(Prism::AssocNode) || !clear?(path, _1.key) }
    end

    # A call with the name alone hands nothing on that could be defined or run.
    # @rbs path: String
    # @rbs node: Prism::CallNode
    # @rbs args: Array[Prism::Node]
    def sends?(path, node, args) #: bool
      return false if args.empty? || clear?(path, args.fetch(0))
      args.size > 1 || !node.block.nil? || args.any? { _1.is_a?(Prism::SplatNode) || _1.is_a?(Prism::ForwardingArgumentsNode) }
    end

    # Whether the text shows the whole name, and it is none that defines or
    # runs another. The words of a literal are asked
    # where the walk meets it.
    # @rbs path: String
    # @rbs node: Prism::Node
    def clear?(path, node) #: bool
      return !HANDLES.include?(node.unescaped) if node.is_a?(Prism::SymbolNode) || node.is_a?(Prism::StringNode)
      found = texts(path, node) or return false
      found.none? { spelled?(_1, "") || HANDLES.include?(_1) }
    end

    # @rbs path: String
    # @rbs node: Prism::Node
    def code?(path, node) #: bool
      found = node.is_a?(Prism::StringNode) ? [node.unescaped] : texts(path, node)
      return true unless found
      found.any? do |text|
        parsed = Prism.parse(text)
        # Text that is no Ruby raises, or is the code of another language.
        # The values of its names cannot be followed, so none may hold one.
        parsed.success? && replaces?("", parsed.value)
      end
    end

    # A page in a string runs the Ruby in it. A literal one is asked for its
    # words where the walk meets the string.
    # @rbs args: Array[Prism::Node]
    def inline?(args) #: bool
      last = args.last
      last.is_a?(Prism::KeywordHashNode) && last.elements.any? do |pair|
        pair.is_a?(Prism::AssocNode) && pair.key.is_a?(Prism::SymbolNode) && pair.key.unescaped == "inline" && !pair.value.is_a?(Prism::StringNode)
      end
    end

    # A symbol, a method by its name, the block that the method was given, and
    # a lambda written there. Any other value may be a name made at run time.
    # @rbs path: String
    # @rbs node: Prism::BlockArgumentNode
    def shown_block?(path, node) #: bool
      value = node.expression
      case value
      when nil, Prism::LambdaNode, Prism::NilNode then true
      when Prism::SymbolNode then clear?(path, value)
      when Prism::CallNode then %w[method lambda proc].include?(value.name.to_s)
      when Prism::LocalVariableReadNode
        visit = visit_of(path, value) or return false
        scope = visit.scopes[-1 - value.depth]
        scope.is_a?(Prism::DefNode) && scope.parameters&.block&.name == value.name && @source.stable_read?(path, value, scope)
      else false
      end
    end

    # @rbs path: String
    # @rbs node: Prism::Node
    def visit_of(path, node) #: Source::Visit?
      return if path.empty?
      @source.visits_at(path, node.location.start_offset).find { _1.node.equal?(node) }
    end

    # Every text that a name or a piece of code can be, or nil where the
    # project does not show it.
    # @rbs path: String
    # @rbs node: Prism::Node
    def texts(path, node) #: Array[String]?
      pieces = case node
      when Prism::LocalVariableReadNode then [node]
      when Prism::InterpolatedStringNode, Prism::InterpolatedSymbolNode then node.parts.map { value_of(_1) }
      else return
      end
      locals = [] #: Array[Prism::LocalVariableReadNode]
      pieces.each { |piece| locals << piece if piece.is_a?(Prism::LocalVariableReadNode) }
      return unless pieces.all? { _1.is_a?(Prism::StringNode) || _1.is_a?(Prism::LocalVariableReadNode) }
      return [pieces.map { text_of(_1) }.join] if locals.empty?
      return if locals.map { _1.name }.uniq.size > 1
      values = locals.map { |local| symbols(path, local) }.uniq
      found = values.first
      return unless found && values.one?
      found.map { |value| pieces.map { _1.is_a?(Prism::StringNode) ? _1.unescaped : value }.join }
    end

    # What one `#{...}` holds, or the part itself.
    # @rbs part: Prism::Node
    def value_of(part) #: Prism::Node
      inside = part.is_a?(Prism::EmbeddedStatementsNode) ? part.statements&.body : nil
      inside && inside.one? ? inside.fetch(0) : part
    end

    # @rbs path: String
    # @rbs node: Prism::CallNode
    def own_receive?(path, node) #: bool
      return false unless node.name == :receive
      !node.receiver.nil? || index.fetch("receive", []).any? { |own| own.is_a?(Prism::DefNode) && trees[path]&.breadth_first_search { |n| n.equal?(own) } }
    end

    # @rbs node: Prism::Node
    def text_of(node) = node.is_a?(Prism::StringNode) || node.is_a?(Prism::SymbolNode) ? node.unescaped : "" #: String

    # The symbols that the calls of a method write for the parameter a read
    # is of. The one def of the name takes every call of it, whatever the
    # receiver. A call by a name made at run time, which could pass another
    # value, is refused wherever it stands, and a literal of the name here.
    # So is a name that Ruby may call from a place that is no call of it.
    # @rbs path: String
    # @rbs read: Prism::LocalVariableReadNode
    def symbols(path, read) #: Array[String]?
      visit = visit_of(path, read) or return
      scope = visit.scopes[-1 - read.depth]
      return unless scope.is_a?(Prism::DefNode) && @source.stable_read?(path, read, scope)
      list = scope.parameters or return
      return unless list.optionals.empty? && list.rest.nil? && list.posts.empty?
      at = list.requireds.index { _1.is_a?(Prism::RequiredParameterNode) && _1.name == read.name } or return
      name = scope.name.to_s
      return if RubyCalls.may_call?(name)
      return if @source.template_paths.any? { calls?(_1, name) }
      found = [] #: Array[String]
      index.fetch(name, []).each do |node|
        next if node.equal?(scope)
        return unless node.is_a?(Prism::CallNode)
        args = Array(node.arguments&.arguments)
        return if args.any? { _1.is_a?(Prism::SplatNode) || _1.is_a?(Prism::ForwardingArgumentsNode) }
        # Ruby raises before the body runs where a required one is missing.
        next if args.size < list.requireds.size
        value = args[at]
        return unless value.is_a?(Prism::SymbolNode)
        found << value.unescaped
      end
      found.uniq unless found.empty?
    end

    # The name as a call or a literal in the Ruby of a template. In the text
    # of a page, or as a part of a longer string, it runs nothing.
    # @rbs path: String
    # @rbs name: String
    def calls?(path, name) #: bool
      text = @source.text(path).dup.force_encoding(Encoding::UTF_8).scrub
      code = path.end_with?(".erb") ? text.scan(/<%(.*?)%>/m).join("\n") : text
      code.match?(/(?:(?<![[:alnum:]_:#"'>-])|(?<=[\s(\[,]:)|(?<=[\s(\[,]["']))#{Regexp.escape(name)}(?![[:alnum:]_])/)
    end

    # Each def, call, and literal by the name it spells, and each call that
    # runs a string under every word of it.
    def index #: Hash[String, Array[Prism::Node]]
      @index ||= begin
        found = {} #: Hash[String, Array[Prism::Node]]
        pending = trees.values
        while (node = pending.pop)
          pending.concat(node.compact_child_nodes)
          case node
          when Prism::DefNode then (found[node.name.to_s] ||= []) << node
          when Prism::SymbolNode, Prism::StringNode then (found[node.unescaped] ||= []) << node
          when Prism::CallNode
            (found[node.name.to_s] ||= []) << node
            next unless EVALUATORS.include?(node.name.to_s)
            code = node.arguments&.arguments&.first or next
            code.slice.scrub.scan(/[[:alpha:]_][[:alnum:]_]*[?!=]?/) { (found[_1.to_s] ||= []) << code }
          end
        end
        found
      end
    end
  end
end
