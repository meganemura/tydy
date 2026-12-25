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
    # @rbs @patterns: Array[String]?
    # @rbs @listing: Array[String]?
    # @rbs @computes_names: bool?
    # @rbs @affixes: Array[[String?, bool, String]]?

    # Files whose words no program takes for a name.
    PROSE = %w[.md .txt .rdoc .css .scss .sass .less .svg .png .jpg .jpeg .gif .ico .webp .woff .woff2 .ttf .eot .pdf .mp3 .mp4 .lock .rbs .map].freeze #: Array[String]

    # A template in Ruby whose calls on the builder are names of the output.
    BUILDERS = %w[.jbuilder .builder .ruby .rabl].freeze #: Array[String]

    # Calls that list the names of methods, which code may then pick from by
    # any test and call.
    LISTS = %i[methods public_methods private_methods protected_methods singleton_methods
      instance_methods public_instance_methods private_instance_methods protected_instance_methods].freeze #: Array[Symbol]

    # Calls whose texts are read by people: the titles of tests, and
    # messages.
    TITLES = %i[test it describe context specify scenario feature should xit fit debug info warn error fatal puts print raise abort flunk skip].freeze #: Array[Symbol]

    # The byte offsets where a tree spells a word as nothing that could be a
    # method's name: a local or a parameter, a comment, a text for people.
    # @rbs tree: Prism::ParseResult
    # @rbs name: String
    def self.mere_words(tree, name) #: Array[Integer]
      found = [] #: Array[Integer]
      symbol = name.to_sym
      spans = tree.comments.map(&:location)
      tree.value.breadth_first_search do |node|
        case node
        when Prism::LocalVariableReadNode, Prism::RequiredParameterNode, Prism::LocalVariableTargetNode, Prism::BlockLocalVariableNode
          found << node.location.start_offset if node.name == symbol
        when Prism::LocalVariableWriteNode, Prism::LocalVariableOperatorWriteNode, Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode,
             Prism::OptionalParameterNode, Prism::RequiredKeywordParameterNode, Prism::OptionalKeywordParameterNode
          found << node.name_loc.start_offset if node.name == symbol
        when Prism::BlockParameterNode, Prism::RestParameterNode
          found << node.name_loc&.start_offset.to_i if node.name == symbol
        when Prism::CallNode
          Array(node.arguments&.arguments).each { |a| spans += texts(a) } if TITLES.include?(node.name)
        end
        false
      end
      source = tree.source.source.b
      at = 0
      while (at = source.index(name, at))
        found << at if spans.any? { _1.start_offset <= at && at < _1.end_offset }
        at += name.bytesize
      end
      found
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
      in_ruby(name, own) || in_templates(name, stem) || in_files(name, stem)
    end

    # The first place that makes an object which answers names nobody wrote.
    def answers_all #: String?
      (@answers_all ||= [@source.ruby_paths.filter_map { |path| answering(path) }.first]).first
    end

    # The first file that lists the names of methods and holds a part of this
    # one, as `methods.grep(/\Aready_/)` does: what it picks, it may run.
    # @rbs name: String
    def picked(name) #: String?
      (@listing ||= @source.ruby_paths.select { |path|
        @source.marks(path).any? { |v| (node = v.node).is_a?(Prism::CallNode) && LISTS.include?(node.name) }
      }).each do |path|
        @source.each_visit(path) do |v|
          return "#{path}:#{v.node.location.start_line} may pick #{name} from a list of methods" if part?(v.node, name)
        end
      end
      nil
    end

    # Whether a name put together at run time from words the project spells
    # can be this one: `"#{key}_label"` where `:total` is spelled gives
    # `total_label`.
    # @rbs name: String
    def composed(name) #: String?
      place = affixed(name) and return place
      patterns.each do |pattern|
        return "a name such as #{pattern} may be #{name}" if made?(pattern, name)
      end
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
      found = Spellings.mere_words(@source.tree(path), name)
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
      found
    end

    # Compiled templates give their calls to the plan; what is left are the
    # spellings that are no call.
    # @rbs name: String
    # @rbs stem: String
    def in_templates(name, stem) #: String?
      @source.template_paths.each do |path|
        text = @source.text(path)
        next unless text.include?(stem)
        at = BUILDERS.include?(File.extname(path)) ? text.index(word_of(name)) : text.index(value_of(name))
        at ||= text.index(value_of(stem)) if stem != name
        return "#{path}:#{line(text, at)} spells #{text[at..].to_s[/\A\W*[\w?!]+/]}" if at
      end
      nil
    end

    # @rbs name: String
    # @rbs stem: String
    def in_files(name, stem) #: String?
      @source.other_paths.each do |path|
        next if path.start_with?(".") || PROSE.include?(File.extname(path).downcase)
        text = @source.text(path)
        next if !text.include?(stem) || text.include?("\0")
        at = text.index(word_of(name))
        at ||= text.index(/#{value_of(stem)}|^\s*(?:-\s*)?#{Regexp.escape(stem)}\s*$|:\s+#{Regexp.escape(stem)}\s*$/) if stem != name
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
        end
        @source.other_paths.reject { _1.start_with?(".") }.each do |path|
          found[File.basename(path)[/\A\w+/].to_s] ||= path
          next unless Source::DATA.include?(File.extname(path))
          @source.text(path).scan(/^\s*(?:-\s*)?["']?(\w+)["']?:/) { |word,| found[word.to_s] ||= path }
        end
        found
      end
    end

    # The parts of names the project puts together, each hole as `*`.
    def patterns #: Array[String]
      @patterns ||= (@source.ruby_paths + @source.template_paths).flat_map { Spellings.patterns_in(@source.text(_1)) }.uniq
        .select { _1.match?(/[A-Za-z0-9]/) || computes_names? }
    end

    # Whether the project gives a method a name it computes, or runs one by
    # such a name. Only then can a name with no letter of its own, as
    # `"#{a}_#{b}"`, be a method's.
    def computes_names? #: bool
      @computes_names = @source.ruby_paths.any? do |path|
        @source.marks(path).any? do |v|
          node = v.node
          next node.receiver.is_a?(Prism::InterpolatedStringNode) if node.is_a?(Prism::CallNode) && node.name == :to_sym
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

    # The names in a text that are put together: an interpolated word
    # (`"#{key}_label"`), and a word that begins or ends with `_`, which some
    # code joins to another (`"_label"`).
    # @rbs text: String
    def self.patterns_in(text) #: Array[String]
      found = [] #: Array[String]
      text.scan(/(?:\w|\#\{[^{}\n]*\})*\#\{[^{}\n]*\}(?:\w|\#\{[^{}\n]*\})*[?!]?/) { |word| found << word.to_s.gsub(/\#\{[^{}]*\}/, "*") }
      text.scan(/["':](_\w+[?!]?|[a-z]\w*_)(?=["'\s,)\]])/) { |word,| found << (word.to_s.start_with?("_") ? "*#{word}" : "#{word}*") }
      found.uniq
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
