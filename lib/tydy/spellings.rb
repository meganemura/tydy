# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Where the project's files spell a word in any other way than as a call
  # or a local variable: each such place may give an object a method of that
  # name. It reads Ruby from its trees, and every other file as text. It
  # knows nothing of types or of the libraries.
  class Spellings
    # @rbs @source: Source
    # @rbs @literals: Hash[String, String]?
    # @rbs @answers_all: [String?]?
    # @rbs @patterns: Hash[String, String]?
    # @rbs @reads_parameters: bool?
    # @rbs @quoted: Hash[String, Array[Prism::Location]]
    # @rbs @joins_words: bool?
    # @rbs @defined_names: Set[Symbol]?
    # @rbs @listing: Array[String]?
    # @rbs @computes_names: bool?
    # @rbs @affixes: Array[[String?, bool, String]]?

    # Files whose words no program takes for a name.
    PROSE = %w[.md .rdoc .css .scss .sass .less .svg .png .jpg .jpeg .gif .ico .webp .woff .woff2 .ttf .eot .pdf .mp3 .mp4 .lock .rbs .map].freeze #: Array[String]

    # A template in Ruby whose calls on the builder are names of the output.
    BUILDERS = %w[.jbuilder .builder .ruby .rabl].freeze #: Array[String]

    # Calls that list the names of methods, which code may then pick from by
    # any test and call.
    LISTS = %i[methods public_methods private_methods protected_methods singleton_methods
      instance_methods public_instance_methods private_instance_methods protected_instance_methods].freeze #: Array[Symbol]

    # Folders of tools that no program of the project reads.
    TOOLS = %w[.git .github .sigfactory .bundle .claude .agents .cursor .vscode .idea .ruby-lsp .devcontainer].freeze #: Array[String]

    # Calls whose texts are the titles of tests, in a file of tests.
    TITLES = %i[test it describe context specify scenario feature should xit fit].freeze #: Array[Symbol]

    # Calls whose texts are messages for people.
    MESSAGES = %i[debug info warn error fatal puts print raise abort flunk skip].freeze #: Array[Symbol]

    # Calls that ask how a method is written, so the name of a parameter or a
    # local may become the name of a method.
    PARAMETERS = %i[parameters local_variables].freeze #: Array[Symbol]

    # Calls that test a text for a part.
    TESTS = %i[start_with? end_with? include? match? match grep grep_v =~].freeze #: Array[Symbol]

    # The byte offsets where a tree spells a word as nothing that could be a
    # method's name: a local or a parameter, a comment, a text for people.
    # @rbs tree: Prism::ParseResult
    # @rbs name: String
    # @rbs words: Regexp? -- the word in other letters, for the texts
    # @rbs locals: bool -- whether locals and parameters are no names
    # @rbs tests: bool -- whether the file is one of tests
    # @rbs taken: Set[Symbol] -- the methods the project defines, whose texts are its own
    def self.mere_words(tree, name, words: nil, locals: true, tests: false, taken: Set.new) #: Array[Integer]
      found = [] #: Array[Integer]
      symbol = name.to_sym
      spans = tree.comments.map(&:location)
      tree.value.breadth_first_search do |node|
        case node
        when Prism::LocalVariableReadNode, Prism::RequiredParameterNode, Prism::LocalVariableTargetNode, Prism::BlockLocalVariableNode
          found << node.location.start_offset if locals && node.name == symbol
        when Prism::LocalVariableWriteNode, Prism::LocalVariableOperatorWriteNode, Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode,
             Prism::OptionalParameterNode, Prism::RequiredKeywordParameterNode, Prism::OptionalKeywordParameterNode
          found << node.name_loc.start_offset if locals && node.name == symbol
        when Prism::BlockParameterNode, Prism::RestParameterNode
          found << node.name_loc&.start_offset.to_i if locals && node.name == symbol
        when Prism::CallNode
          Array(node.arguments&.arguments).each { |a| spans += texts(a) } if for_people?(node, tests) && !taken.include?(node.name)
        end
        false
      end
      source = tree.source.source.b
      (words ? [name, words] : [name]).each do |word|
        at = 0
        while (at = source.index(word, at))
          found << at if spans.any? { _1.start_offset <= at && at < _1.end_offset }
          at += 1
        end
      end
      found - short_keys(tree, name)
    end

    # `{ total: }` reads a local or a call and spells a key with one word.
    # @rbs tree: Prism::ParseResult
    # @rbs name: String
    def self.short_keys(tree, name) #: Array[Integer]
      found = [] #: Array[Integer]
      return found unless tree.source.source.b.include?("#{name}:")
      tree.value.breadth_first_search do |node|
        found << node.location.start_offset if node.is_a?(Prism::ImplicitNode)
        false
      end
      found
    end

    # @rbs tree: Prism::ParseResult
    def self.parameters(tree) #: Array[String]
      found = [] #: Array[String]
      tree.value.breadth_first_search do |node|
        case node
        when Prism::RequiredParameterNode, Prism::OptionalParameterNode, Prism::RequiredKeywordParameterNode, Prism::OptionalKeywordParameterNode,
             Prism::RestParameterNode, Prism::KeywordRestParameterNode, Prism::BlockParameterNode, Prism::LocalVariableWriteNode, Prism::LocalVariableTargetNode
          found << node.name.to_s if node.name
        end
        false
      end
      found
    end

    # A title or a message. `code.puts "def total"` writes a program.
    # @rbs node: Prism::CallNode
    # @rbs tests: bool
    def self.for_people?(node, tests) #: bool
      return true if node.receiver.nil? && tests && TITLES.include?(node.name)
      return false unless MESSAGES.include?(node.name)
      receiver = node.receiver
      receiver.nil? || (receiver.is_a?(Prism::CallNode) && receiver.name == :logger)
    end

    # The parts of a text that are no code.
    # @rbs node: Prism::Node
    def self.texts(node) #: Array[Prism::Location]
      case node
      when Prism::StringNode then [node.location]
      when Prism::InterpolatedStringNode then node.parts.grep(Prism::StringNode).map(&:location)
      else []
      end
    end

    # @rbs source: Source
    def initialize(source) #: void
      @source = source
      @quoted = {}
    end

    # The first place that spells the name, or its stem as a value: Active
    # Record answers `paid?` for a column `paid`, and an enum for its value.
    # @rbs name: String
    # @rbs own: (^(Source::Visit, bool) -> bool)?
    def spelled(name, own) #: String?
      stem = name.sub(/[?!=]\z/, "")
      if stem != name
        place = literals[stem] and return "#{place} spells #{stem}, which may give an object #{name}"
        place = matcher(name, stem) and return place
      end
      in_ruby(name, own) || other_letters(name, stem) || in_templates(name, stem) || in_files(name, stem) || named_file(stem) || longer(stem)
    end

    # The first value that holds the name between other words, or its other
    # number: `delete_prefix`, `singularize`, or a pattern makes the name of
    # `:show_total` and `"totals"`.
    # @rbs stem: String
    def longer(stem) #: String?
      word = /(?:\A|_)#{Regexp.escape(stem.delete_suffix("s"))}(?:s|es)?(?:_|\z)/
      found = literals.find { |value, _| value != stem && value.match?(word) } or return
      "#{found.last} spells #{found.first}, which holds #{stem}"
    end

    # The first place that makes an object which answers names nobody wrote.
    def answers_all #: String?
      (@answers_all ||= [@source.ruby_paths.filter_map { |path| answering(path) }.first]).first
    end

    # The first place that may pick this name from a list of methods, as
    # `methods.grep(/\Aready_/)` does: what it picks, it may run. The list and
    # the test may stand in two files.
    # @rbs name: String
    def picked(name) #: String?
      listing = @listing ||= @source.ruby_paths.select { |path| calls_one_of?(path, LISTS) }
      # What a file of tests lists stays in it.
      away = listing.any? { !_1.match?(/_(?:test|spec)\.rb\z/) }
      (away ? @source.ruby_paths : listing).each do |path|
        here = listing.include?(path)
        @source.each_visit(path) do |v|
          node = v.node
          parts = here ? [node] : tested(node)
          return "#{path}:#{node.location.start_line} may pick #{name} from a list of methods" if parts.any? { part?(_1, name) }
        end
      end
      nil
    end

    # Whether a name put together at run time can be this one. What fills a
    # hole of the project's `"#{key}_label"` may come from anywhere, so it
    # stands for every name that ends in `_label`. A library's hole is filled
    # with a name of the project, such as an attribute's.
    # @rbs name: String
    def composed(name) #: String?
      place = affixed(name) and return place
      patterns.each do |pattern, at|
        next unless pattern.match?(/[A-Za-z0-9]/)
        return "#{at} puts a name together, #{pattern}, which may be #{name}" if stands_for?(pattern, name)
      end
      place = joined(name) and return place
      Libraries.patterns.each do |pattern|
        next unless pattern.match?(/[A-Za-z0-9]/)
        return "a library's name such as #{pattern} may be #{name}" if made?(pattern, name)
      end
      nil
    end

    private

    # Whether a pattern matches the name, though not any word, or a text is
    # the start or the end of it.
    # @rbs node: Prism::Node
    # @rbs name: String
    def part?(node, name) #: bool
      case node
      when Prism::RegularExpressionNode
        pattern = Regexp.new(node.unescaped)
        name.match?(pattern) && !"zqx".match?(pattern)
      when Prism::InterpolatedRegularExpressionNode then true
      when Prism::StringNode then node.unescaped.size > 1 && (name.start_with?(node.unescaped) || name.end_with?(node.unescaped))
      else false
      end
    rescue RegexpError
      true
    end

    # @rbs path: String
    def answering(path) #: String?
      text = @source.text(path)
      at = 0
      while (at = text.index(SoleName::ANSWER_ALL, at))
        word = text[at..].to_s[SoleName::ANSWER_ALL].to_s
        return "#{path}:#{line(text, at)} may make an object that answers any name (#{word})" unless comment?(path, at) || written_out?(path, at)
        at += word.bytesize
      end
      nil
    end

    # `OpenStruct.new(total: 1)`: each member is a literal of the project.
    # @rbs path: String
    # @rbs at: Integer
    def written_out?(path, at) #: bool
      node = @source.visits_at(path, at).map(&:node).find { _1.is_a?(Prism::CallNode) && _1.name == :new && _1.receiver&.slice == "OpenStruct" }
      return false unless node.is_a?(Prism::CallNode)
      args = Array(node.arguments&.arguments)
      hash = args.first
      return false unless args.size == 1 && (hash.is_a?(Prism::KeywordHashNode) || hash.is_a?(Prism::HashNode))
      hash.elements.all? { |e| e.is_a?(Prism::AssocNode) && (e.key.is_a?(Prism::SymbolNode) || e.key.is_a?(Prism::StringNode)) }
    end

    # RSpec calls `paid?` for `be_paid`, and `has_note?` for `have_note`.
    # @rbs name: String
    # @rbs stem: String
    def matcher(name, stem) #: String?
      return unless name.end_with?("?")
      word = /\b(?:be_(?:an?_)?#{Regexp.escape(stem)}#{"|have_#{Regexp.escape(stem.delete_prefix("has_"))}" if stem.start_with?("has_")})\b/
      @source.ruby_paths.each do |path|
        text = @source.text(path)
        at = text.index(word) or next
        return "#{path}:#{line(text, at)} calls #{name} by #{text[word]}"
      end
      nil
    end

    # @rbs name: String
    # @rbs own: (^(Source::Visit, bool) -> bool)?
    def in_ruby(name, own) #: String?
      word = word_of(name)
      @source.ruby_paths.each do |path|
        text = @source.text(path)
        next unless text.include?(name)
        found = [] #: Array[Integer]
        at = 0
        while (at = text.index(word, at))
          found << at
          at += name.size
        end
        next if found.empty?
        left = found - harmless(path, name, own)
        next if left.empty?
        return "#{path}:#{text.byteslice(0, left.fetch(0)).to_s.count("\n") + 1} spells #{name}"
      end
      nil
    end

    # The byte offsets of the calls and of the family's own defs. With no
    # family, a call counts as a place that has the name.
    # @rbs path: String
    # @rbs name: String
    # @rbs own: (^(Source::Visit, bool) -> bool)?
    def harmless(path, name, own) #: Array[Integer]
      found = mere(path, name)
      return found unless own
      symbol = name.to_sym
      @source.marks(path).each do |v|
        node = v.node
        case node
        when Prism::CallNode
          found << node.message_loc&.start_offset.to_i if node.name == symbol
          if node.receiver.nil? && SoleName::OWN_MACROS.include?(node.name) && own.call(v, v.singleton || node.name.to_s.end_with?("class_method"))
            Array(node.arguments&.arguments).each { |a| found << a.value_loc&.start_offset.to_i if a.is_a?(Prism::SymbolNode) && a.unescaped == name }
          end
        when Prism::DefNode
          found << node.name_loc.start_offset if node.name == symbol && (node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)) && own.call(v, v.singleton || !node.receiver.nil?)
        end
      end
      found - Spellings.short_keys(@source.tree(path), name)
    end

    # @rbs path: String
    # @rbs name: String
    # @rbs words: Regexp?
    def mere(path, name, words: nil) #: Array[Integer]
      Spellings.mere_words(@source.tree(path), name, words: words, locals: !reads_parameters?, tests: path.match?(%r{(?:\A|/)(?:test|spec|features)/}), taken: defined_names)
    end

    # Whether the project asks how a method is written.
    def reads_parameters? #: bool
      @reads_parameters = @source.ruby_paths.any? { calls_one_of?(_1, PARAMETERS) } if @reads_parameters.nil?
      @reads_parameters == true
    end

    # The methods the project's Ruby defines, whatever the class.
    def defined_names #: Set[Symbol]
      @defined_names ||= @source.ruby_paths.flat_map { |path| @source.marks(path).filter_map { |v| (node = v.node).is_a?(Prism::DefNode) ? node.name : nil } }.to_set
    end

    # @rbs path: String
    # @rbs names: Array[Symbol]
    def calls_one_of?(path, names) #: bool
      @source.marks(path).any? { |v| (node = v.node).is_a?(Prism::CallNode) && names.include?(node.name) }
    end

    # The parts that a call tests a text for, and any pattern.
    # @rbs node: Prism::Node
    def tested(node) #: Array[Prism::Node]
      case node
      when Prism::RegularExpressionNode, Prism::InterpolatedRegularExpressionNode then [node]
      when Prism::CallNode then TESTS.include?(node.name) ? Array(node.arguments&.arguments).grep(Prism::StringNode) : []
      else []
      end
    end

    # The first place that spells the name with other letters between and in
    # its words: `weight-label`, `weightLabel`, `WEIGHT_LABEL`, `WeightLabel`,
    # "Weight label". `tr`, `underscore`, or `downcase` makes the name of it.
    # @rbs name: String
    # @rbs stem: String
    def other_letters(name, stem) #: String?
      return unless stem.include?("_")
      words = other_letters_of(stem)
      @source.ruby_paths.each do |path|
        text = @source.text(path)
        next unless text.match?(words)
        mere = mere(path, name, words: words)
        at = 0
        while (at = text.index(words, at))
          word = text[at..].to_s[words].to_s
          byte = text[0, at].to_s.bytesize
          return "#{path}:#{line(text, at)} spells #{name} as #{word}" unless word == stem || mere.include?(byte) || (word.match?(/[.:\/]/) && !quoted?(path, byte))
          at += word.size
        end
      end
      nil
    end

    # Whether a byte of a file is in a string or a symbol. `logo.variant` is
    # a call in Ruby and a name only there.
    # @rbs path: String
    # @rbs byte: Integer
    def quoted?(path, byte) #: bool
      spans = @quoted[path] ||= @source.marks(path).map(&:node).select { _1.is_a?(Prism::StringNode) || _1.is_a?(Prism::SymbolNode) }.map(&:location)
      spans.any? { _1.start_offset <= byte && byte < _1.end_offset }
    end

    # The words of a name with other letters. With a space between them it
    # counts only as a whole value, as a heading is, since two words of a
    # sentence name nothing.
    # @rbs stem: String
    def other_letters_of(stem) #: Regexp
      parts = stem.split("_").reject(&:empty?).map { Regexp.escape(_1) }
      close = parts.join('(?:[_\-.\/]|::)?')
      /(?<![A-Za-z0-9_])(?i:#{close})(?![A-Za-z0-9_])|(?<=["',;|\t:>\n])(?i:#{parts.join(" ")})(?=\s*(?:["',;|\t<\n]|\z))/
    end

    # A file of any kind, or its folder, has the name: code that lists the
    # files may make names of theirs.
    # @rbs stem: String
    def named_file(stem) #: String?
      word = /\A_?#{stem.split("_").reject(&:empty?).map { Regexp.escape(_1) }.join('[_\- ]?')}\z/i
      (@source.template_paths + @source.other_paths).each do |path|
        next if aside?(path) || !path.include?(stem[0, 1].to_s)
        return "#{path} is a file of the name #{stem}" if path.split("/").any? { word.match?(_1.split(".").reject(&:empty?).first.to_s) }
      end
      nil
    end

    # @rbs path: String
    def aside?(path) #: bool
      TOOLS.include?(path.split("/").first)
    end

    # Compiled templates give their calls to the plan; what is left are the
    # spellings that are no call, as in `?sort=total` and `order[total]`.
    # @rbs name: String
    # @rbs stem: String
    def in_templates(name, stem) #: String?
      field = /(?<=[=\[&?\/])#{Regexp.escape(stem)}(?![\w?!(.])/
      @source.template_paths.each do |path|
        text = @source.text(path)
        next unless text.include?(stem)
        at = BUILDERS.include?(File.extname(path)) ? text.index(word_of(name)) : text.index(value_of(name))
        at ||= text.index(value_of(stem)) if stem != name
        at ||= text.index(field)
        return "#{path}:#{line(text, at)} spells #{text[at..].to_s[/\A\W*[\w?!]+/]}" if at
      end
      nil
    end

    # @rbs name: String
    # @rbs stem: String
    def in_files(name, stem) #: String?
      words = stem.include?("_") ? other_letters_of(stem) : nil
      @source.other_paths.each do |path|
        next if aside?(path) || PROSE.include?(File.extname(path).downcase)
        text = @source.text(path)
        next if text.include?("\0")
        at = words ? text.index(words) : nil
        if text.include?(stem)
          at ||= text.index(word_of(name))
          at ||= text.index(/#{value_of(stem)}|^\s*(?:-\s*)?#{Regexp.escape(stem)}\s*$|:\s+#{Regexp.escape(stem)}\s*$/) if stem != name
        end
        return "#{path}:#{line(text, at)} spells #{stem}" if at
      end
      nil
    end

    # @rbs name: String
    def word_of(name) #: Regexp
      /(?<![A-Za-z0-9_@$])#{Regexp.escape(name)}(?![A-Za-z0-9_#{"?!" unless name.match?(/[?!]\z/)}])/
    end

    # The word as a symbol, a quoted value, or a key.
    # @rbs word: String
    def value_of(word) #: Regexp
      w = Regexp.escape(word)
      /(?<!:):#{w}(?![\w?!])|["'`]#{w}["'`]|(?<![\w@$.])#{w}:(?!:)/
    end

    # Every word that the project's Ruby spells as a value, with a place.
    def literals #: Hash[String, String]
      @literals ||= begin
        found = {} #: Hash[String, String]
        @source.ruby_paths.each do |path|
          found[File.basename(path, ".rb")] ||= path
          @source.marks(path).each do |v|
            node = v.node
            word = case node
                   when Prism::SymbolNode, Prism::StringNode then node.unescaped
                   when Prism::ClassNode, Prism::ModuleNode then node.constant_path.slice.split("::").last.to_s.gsub(/(?<=[a-z0-9])(?=[A-Z])/, "_").downcase
                   end
            found[word] ||= "#{path}:#{node.location.start_line}" if word && word.b.match?(/\A\w+\z/)
          end
          Spellings.parameters(@source.tree(path)).each { |word| found[word] ||= path } if reads_parameters?
        end
        @source.other_paths.reject { aside?(_1) }.each do |path|
          found[File.basename(path)[/\A\w+/].to_s] ||= path
          next unless Source::DATA.include?(File.extname(path))
          @source.text(path).scan(/^\s*(?:-\s*)?["']?(\w+)["']?:/) { |word,| found[word.to_s] ||= path }
        end
        found
      end
    end

    # The names the project puts together from a hole and some letters, each
    # hole as `*`, with the first place of each.
    def patterns #: Hash[String, String]
      @patterns ||= begin
        found = {} #: Hash[String, String]
        @source.ruby_paths.each do |path|
          (Spellings.patterns_of(@source.tree(path)) + Spellings.ends_in(@source.text(path))).each { found[_1] ||= path }
        end
        @source.template_paths.each { |path| Spellings.patterns_in(@source.text(path)).each { found[_1] ||= path } }
        found
      end
    end

    # A name put together from words alone, as `[kind, "label"].join("_")`
    # and `"#{kind}_#{part}"` do. Nothing in such a place says which name it
    # makes, so it counts for a name whose every word the project spells as
    # a value.
    # @rbs name: String
    def joined(name) #: String?
      return unless computes_names? && joins_words?
      parts = name.sub(/[?!=]\z/, "").split("_").reject(&:empty?)
      return unless parts.size > 1 && parts.all? { literals.key?(_1) }
      "the project puts names of methods together, and spells each word of #{name}, as at #{literals.fetch(parts.fetch(0))}"
    end

    # Whether the project puts words together with `_` alone, whatever they
    # are.
    def joins_words? #: bool
      return @joins_words == true unless @joins_words.nil?
      @joins_words = patterns.keys.any? { !_1.match?(/[A-Za-z0-9]/) && _1.include?("*_*") } || @source.ruby_paths.any? do |path|
        @source.marks(path).any? do |v|
          node = v.node
          next false unless node.is_a?(Prism::CallNode) && node.name == :join && !node.receiver.is_a?(Prism::ArrayNode)
          with = Array(node.arguments&.arguments).first
          with && !(with.is_a?(Prism::StringNode) && with.unescaped != "_")
        end
      end
    end

    # Whether a pattern of the project may be the name, with anything or
    # nothing in its holes. One or two letters, as in `"#{word}s"`, are in
    # most names, so there the hole has to be a word that the project spells.
    # @rbs pattern: String
    # @rbs name: String
    def stands_for?(pattern, name) #: bool
      return made?(pattern, name) if pattern.count("A-Za-z0-9") < 3 && !pattern.include?("_")
      [name, name.sub(/[?!=]\z/, "")].any? { /\A#{pattern.split("*", -1).map { |part| Regexp.escape(part) }.join(".*")}\z/.match?(_1) }
    end

    # Whether the project gives a method a name it computes, or runs one by
    # such a name. Only then can a name with no letter of its own, as
    # `"#{a}_#{b}"`, be a method's.
    def computes_names? #: bool
      @computes_names = @source.ruby_paths.any? do |path|
        @source.marks(path).any? do |v|
          node = v.node
          next !node.receiver.is_a?(Prism::StringNode) if node.is_a?(Prism::CallNode) && %i[to_sym intern].include?(node.name)
          first = node.is_a?(Prism::CallNode) && NAMERS.include?(node.name) ? Array(node.arguments&.arguments).first : nil
          first && !first.is_a?(Prism::SymbolNode) && !first.is_a?(Prism::StringNode)
        end
      end if @computes_names.nil?
      @computes_names == true
    end

    # A macro that puts a prefix or a suffix to names: `delegate :name, to:
    # :owner, prefix: true` makes `owner_name`, and an enum
    # `status_paid?`. The words at the call are all it can add.
    # @rbs name: String
    def affixed(name) #: String?
      stem = name.sub(/[?!=]\z/, "")
      affixes.each do |word, before, place|
        return "#{place} may make #{name} with the #{before ? "prefix" : "suffix"} #{word}" if word.nil? || (before ? stem.start_with?("#{word}_") : stem.end_with?("_#{word}"))
      end
      nil
    end

    # Each word a macro may add, with whether it goes before the name. No
    # word means one the text does not say.
    def affixes #: Array[[String?, bool, String]]
      @affixes ||= @source.ruby_paths.flat_map { |path| @source.marks(path).flat_map { affixes_at(path, _1.node) } }
    end

    # @rbs path: String
    # @rbs node: Prism::Node
    def affixes_at(path, node) #: Array[[String?, bool, String]]
      found = [] #: Array[[String?, bool, String]]
      return found unless node.is_a?(Prism::CallNode) && node.receiver.nil?
      arguments = Array(node.arguments&.arguments)
      keywords = arguments.last
      return found unless keywords.is_a?(Prism::KeywordHashNode)
      pairs = keywords.elements.grep(Prism::AssocNode) #: Array[Prism::AssocNode]
      words = (arguments + pairs.map(&:value)).filter_map { word_in(_1) }
      pairs.each do |pair|
        key = pair.key
        next unless key.is_a?(Prism::SymbolNode) && %w[prefix suffix].include?(key.unescaped) && !pair.value.is_a?(Prism::FalseNode)
        before = key.unescaped == "prefix"
        place = "#{path}:#{node.location.start_line}"
        settled = pair.value.is_a?(Prism::TrueNode) || word_in(pair.value)
        settled ? words.each { found << [_1, before, place] } : found << [nil, before, place]
      end
      found
    end

    # @rbs node: Prism::Node?
    def word_in(node) #: String?
      node.unescaped if node.is_a?(Prism::SymbolNode) || node.is_a?(Prism::StringNode)
    end

    # Calls that make a method by the name they are given, or run one by it.
    NAMERS = %i[define_method define_singleton_method alias_method attr_reader attr_accessor send public_send __send__ method
      class_eval module_eval instance_eval eval].freeze #: Array[Symbol]

    # What an interpolation fills in, and what `format` does.
    HOLE = /\#\{(?<in>(?>[^{}]+|\{\g<in>\})*)\}/ #: Regexp
    FORMAT = /%(?:<\w+>[-+0-9.]*[a-z]|\{\w+\}|[-+0-9.]*[a-z](?![a-z]))/ #: Regexp

    # The names in a text that are put together: an interpolated word
    # (`"#{key}_label"`), and a word that begins or ends with `_`, which some
    # code joins to another (`"_label"`).
    # @rbs text: String
    def self.patterns_in(text) #: Array[String]
      found = [] #: Array[String]
      text.gsub(HOLE, "\0").scan(/[\w\0]*\0[\w\0]*[?!]?/) { found << Regexp.last_match.to_s.gsub("\0", "*") } if text.include?('#{')
      (found + ends_in(text)).uniq
    end

    # The words of a text that begin or end with `_`.
    # @rbs text: String
    def self.ends_in(text) #: Array[String]
      found = [] #: Array[String]
      text.scan(/["':](_\w+[?!]?|[a-z]\w*_)(?=["'\s,)\]])/) { |word,| found << (word.to_s.start_with?("_") ? "*#{word}" : "#{word}*") }
      found.uniq
    end

    # The same from the tree of a Ruby file, which also knows what an
    # interpolation with quotes and braces of its own holds, a text for
    # `format`, and the list a `join` puts together.
    # @rbs tree: Prism::ParseResult
    def self.patterns_of(tree) #: Array[String]
      texts = [] #: Array[String]
      joins = [] #: Array[String]
      tree.value.breadth_first_search do |node|
        case node
        when Prism::InterpolatedStringNode, Prism::InterpolatedSymbolNode, Prism::InterpolatedXStringNode
          texts << with_holes(node)
        when Prism::StringNode
          texts << node.unescaped.b.gsub(FORMAT, "\0") if node.unescaped.include?("%")
        when Prism::CallNode
          list = node.receiver
          joins << list.elements.map { |part| (part.is_a?(Prism::StringNode) || part.is_a?(Prism::SymbolNode)) ? part.unescaped.b : "\0" }.join("_") if node.name == :join && list.is_a?(Prism::ArrayNode)
        end
        false
      end
      found = texts.flat_map { |text| text.b.scan(/[\w\0-]*\0[\w\0-]*[?!]?/n).map(&:to_s) } + joins.grep(/\A[\w\0-]+[?!]?\z/n)
      found.flat_map { |word| in_letters(word.gsub("\0", "*")) }.uniq
    end

    # An interpolation as a text with a `\0` for each hole.
    # @rbs node: Prism::InterpolatedStringNode | Prism::InterpolatedSymbolNode | Prism::InterpolatedXStringNode
    def self.with_holes(node) #: String
      node.parts.map do |part|
        case part
        when Prism::StringNode then part.unescaped.b.gsub(FORMAT, "\0")
        when Prism::InterpolatedStringNode then with_holes(part)
        else "\0"
        end
      end.join
    end

    # A pattern, and the one that `underscore` or `tr` makes of it.
    # @rbs pattern: String
    def self.in_letters(pattern) #: Array[String]
      [pattern, pattern.gsub(/(?<=[a-z0-9*])(?=[A-Z])/, "_").tr("-", "_").downcase].uniq
    end

    # @rbs pattern: String
    # @rbs name: String
    def made?(pattern, name) #: bool
      return false if pattern == "*"
      parts = pattern.split(/(\*)/).reject(&:empty?)
      fixed = parts.reject { _1.start_with?("*") }.join
      return false if fixed.size >= name.size || parts.any? { !_1.start_with?("*") && !name.include?(_1) }
      fits?(parts, name)
    end

    # @rbs parts: Array[String]
    # @rbs rest: String
    def fits?(parts, rest) #: bool
      first, *others = parts
      return rest.empty? if first.nil?
      return rest.start_with?(first) && fits?(others, rest.delete_prefix(first)) unless first.start_with?("*")
      (1..rest.size).any? { |n| word?(rest[0, n].to_s) && fits?(others, rest[n..].to_s) }
    end

    # Whether the project spells the word, or its other number.
    # @rbs word: String
    def word?(word) #: bool
      return true if literals.key?(word)
      return false if word.size < 2
      [word + "s", word + "es", word.sub(/y\z/, "ies"), word.sub(/s\z/, ""), word.sub(/es\z/, ""), word.sub(/ies\z/, "y"), word + "_id"].any? { literals.key?(_1) }
    end

    # @rbs path: String
    # @rbs at: Integer
    def comment?(path, at) #: bool
      @source.tree(path).comments.any? { _1.location.start_offset <= at && at < _1.location.end_offset }
    end

    # @rbs text: String
    # @rbs at: Integer
    def line(text, at) #: Integer
      text[0, at].to_s.count("\n") + 1
    end
  end
end
