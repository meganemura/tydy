# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Whether Active Model's method_missing may answer a name on an object that
  # has no method of it. Its body hands a name on with `super` unless the
  # object holds an attribute of it, bare or between a prefix and a suffix of
  # Rails (`title_was`, `restore_title!`). An object holds the columns of its
  # table, what `attribute` declares, and what a query gives it (`SELECT 7 AS
  # size`), so a name that no text of the project writes as data is none of
  # them.
  #
  # A name that a query makes at run time is not seen, and neither is a column
  # that the database adds by itself (PREMISE), which each rename that stands
  # on the answer says. Where the project or a gem changes what the
  # method_missing takes for an attribute, every name may be one.
  class RecordAttributes
    # @rbs @source: Source
    # @rbs @templates: Templates?
    # @rbs @read: [Set[String], Array[Regexp]]?
    # @rbs @changed: bool?
    # @rbs @affixes: Array[String]?
    # @rbs @titles: bool?
    # @rbs @only_reads: bool?
    # @rbs @keys: Set[Prism::Node]?

    OWNER = "::ActiveModel::AttributeMethods" #: String
    PREMISE = "no query is taken to give it an attribute of either name: no literal of the project's Ruby and no file with a query writes one, and a name that the project makes at run time, or that the database or a gem adds, is not seen" #: String

    # What Active Record 8.1 puts before and after the name of an attribute.
    AFFIXES = %w[restore_ clear_ saved_change_to_ will_save_change_to_ ! = ? _change _changed? _previously_changed? _will_change! _was _previous_change
      _previously_was _before_type_cast _for_database _came_from_user? _before_last_save _change_to_be_saved _in_database].freeze #: Array[String]

    # What decides which names are attributes, in any spelling of a text.
    DECIDES = /attribute_(?:missing|method\?|method_\w+)|AttributeMethod|matched_attribute/ #: Regexp
    # The same in a gem. Rails' own two define them.
    GEM_DECIDES = /\bdef\s+(?:self\.)?(?:attribute_missing|attribute_method\?|matched_attribute_method)|(?:define_method|alias_method)\W+(?:attribute_missing|attribute_method\?|matched_attribute_method)/ #: Regexp
    GEM_AFFIX = /\battribute_method_(?:prefix|suffix|affix)\b(.*)/ #: Regexp
    # The calls whose text names what a query gives.
    QUERIES = %i[select reselect select_all select_one exec_query find_by_sql from with with_recursive as attribute sql add_column column rename_column].freeze #: Array[Symbol]
    SQL = /\b(?:select|as)\b/i #: Regexp
    # A file with a query in it, whatever it is otherwise.
    QUERY = /\bselect\b/i #: Regexp
    # What a browser or a person reads, where the word is of every day.
    ELSEWHERE = /\.(?:rbs|md|m?js|ts|s?css|html|svg|map)\z/i #: Regexp

    # Minitest's own, and Rails' beside them, that compare a value and keep none.
    COMPARES = %w[assert refute assert_equal refute_equal assert_not_equal assert_nil refute_nil assert_not_nil assert_empty refute_empty assert_not_empty].to_set.freeze #: Set[String]
    # A name alone, which is no query.
    BARE = /\A[[:alpha:]_]\w*\z/ #: Regexp

    # @rbs source: Source
    # @rbs templates: Templates?
    def initialize(source, templates) #: void
      @source = source
      @templates = templates
      @read = nil
      @changed = nil
      @affixes = nil
      @titles = nil
      @keys = nil
      @only_reads = nil
    end

    # Whether an object may answer one of the names with an attribute.
    # @rbs names: Array[String]
    def answers?(names) #: bool
      @changed = changes? if @changed.nil?
      return true if @changed
      names.flat_map { bases(_1) }.uniq.any? do |base|
        # Each record answers its key as `id`, whatever the column's name is.
        base == "id" || words.include?(base.downcase) || made.any? { _1.match?(base) }
      end
    end

    private

    # Whether the project's text, or a gem beside Rails, says what counts as
    # an attribute.
    def changes? #: bool
      # A signature or a note names the module and changes nothing.
      others = @source.other_paths.reject { _1.end_with?(".rbs", ".md", ".txt") }
      (@source.ruby_paths + @source.template_paths + others).any? { @source.text(_1).scrub.match?(DECIDES) } ||
        Libraries.texts.any? { |file, text| text.match?(GEM_DECIDES) && !Libraries.gem_of(file).match?(/\Aactive(?:model|record)(?:-|\z)/) }
    end

    # The names of the attributes that the name could be asked of.
    # @rbs name: String
    def bases(name) #: Array[String]
      found = [name]
      found.each do |one|
        affixes.each do |affix|
          [one.delete_prefix(affix), one.delete_suffix(affix)].each { |rest| found << rest unless rest.empty? || found.include?(rest) }
        end
      end
      found
    end

    # A gem may add some of its own, as literals of its text.
    def affixes #: Array[String]
      @affixes ||= (AFFIXES + Libraries.texts.each_value.flat_map { |text| text.scan(GEM_AFFIX).flat_map { |(rest)| rest.to_s.scan(/["']([^"']+)["']/).flatten } }).uniq
    end

    # Each word of a literal of the project, in lower case as a database may
    # give it: a column of the schema, an alias in SQL, a key of a hash.
    def words = read.first #: Set[String]

    # What the names that a query's text makes of parts can be.
    def made = read.last #: Array[Regexp]

    def read #: [Set[String], Array[Regexp]]
      @read ||= read_texts
    end

    def read_texts #: [Set[String], Array[Regexp]]
      words = Set.new #: Set[String]
      made = [] #: Array[Regexp]
      trees = [] #: Array[Prism::Node]
      @source.ruby_paths.each { trees << @source.tree(_1).value }
      @source.template_paths.each do |path|
        tree = @templates&.compiled_tree(path) || TemplateText.tree(path, @source.text(path))
        tree ? trees << tree : add(words, @source.text(path))
      end
      # The schema of a database as SQL, and a script of its own.
      (@source.other_paths + @source.template_paths).each do |path|
        text = @source.text(path)
        add(words, text) if path.match?(/\.sql(?:\.erb)?\z/i) || (!path.match?(ELSEWHERE) && @source.other_paths.include?(path) && text.scrub.match?(QUERY))
      end
      # What stands behind `__END__` is data of the file.
      @source.ruby_paths.each { |path| @source.tree(path).data_loc&.then { |data| add(words, data.slice) } }
      trees.each { walk(_1, false, words, made) }
      [words, made.uniq]
    end

    # @rbs words: Set[String]
    # @rbs text: String
    def add(words, text) #: void
      text.scrub.scan(/[[:alpha:]_][[:alnum:]_]*[?!=]?/) { |word| words << word.to_s.downcase << word.to_s.downcase.delete_suffix("=").delete_suffix("?").delete_suffix("!") }
    end

    # @rbs node: Prism::Node
    # @rbs query: bool -- whether the node is given to a call that names what a query gives
    # @rbs words: Set[String]
    # @rbs made: Array[Regexp]
    def walk(node, query, words, made) #: void
      case node
      when Prism::SymbolNode, Prism::StringNode, Prism::XStringNode then add(words, node.unescaped) unless @keys&.include?(node)
      when Prism::InterpolatedStringNode, Prism::InterpolatedSymbolNode, Prism::InterpolatedXStringNode
        text = node.parts.map { |part| part.is_a?(Prism::StringNode) ? part.unescaped.scrub : "\0" }.join
        if !text.include?("\0") then add(words, text)
        elsif query || text.match?(SQL) then made.concat(shapes(text))
        end
      when Prism::CallNode
        read_keys(node)
        query = true if QUERIES.include?(node.name)
        left = named(node)
        unless left.empty?
          [*(Array(node.arguments&.arguments) - left), node.block].compact.each { walk(_1, query, words, made) }
          return
        end
      end
      node.compact_child_nodes.each { walk(_1, query, words, made) }
    end

    # The arguments of a call that name methods and reach no query: the
    # symbols of a line of Active Support's `delegate`, and the title that
    # its `test "..." do` makes a method of.
    # @rbs node: Prism::CallNode
    def named(node) #: Array[Prism::Node]
      return [] unless node.receiver.nil? && %i[delegate test].include?(node.name)
      args = Array(node.arguments&.arguments)
      if node.name == :test
        return args if node.block.is_a?(Prism::BlockNode) && args.one? && args.all?(Prism::StringNode) && titles?
      else
        *names, options = args
        return names if options.is_a?(Prism::KeywordHashNode) && names.all?(Prism::SymbolNode) && !@source.replaced?("delegate")
      end
      []
    end

    # Keeps the keys that a comparison of a test reads, as in
    # `assert_equal 6, page["word_count"]`: the value goes into the
    # comparison, so the key names what an answer holds and gives no query a
    # name.
    # @rbs node: Prism::CallNode
    def read_keys(node) #: void
      return unless node.receiver.nil? && COMPARES.include?(node.name.to_s) && node.block.nil?
      Array(node.arguments&.arguments).each do |value|
        while value.is_a?(Prism::CallNode) && value.name == :[] && value.block.nil?
          key, *others = Array(value.arguments&.arguments)
          break unless others.empty? && (key.is_a?(Prism::StringNode) || key.is_a?(Prism::SymbolNode)) && key.unescaped.scrub.match?(BARE)
          break unless only_reads?
          (@keys ||= Set.new.compare_by_identity) << key
          value = value.receiver
        end
      end
    end

    # Whether no text of the project takes the key of a read for anything
    # else: with a `[]` or a comparison of its own, or with a block that a
    # hash runs for a key it lacks.
    def only_reads? #: bool
      known = @only_reads
      return known unless known.nil?
      taken = @source.ruby_paths.any? do |path|
        @source.marks(path).any? do |visit|
          case node = visit.node
          when Prism::DefNode then node.name == :[] || node.name == :default || COMPARES.include?(node.name.to_s)
          when Prism::SymbolNode, Prism::StringNode then ["[]", "default_proc", "default_proc="].include?(node.unescaped)
          when Prism::CallNode then node.name.start_with?("default_proc") || (node.name == :new && !node.block.nil? && node.receiver&.slice.to_s.end_with?("Hash"))
          end
        end
      end
      @only_reads = !taken && !ReplacedBodies.new(@source, ["[]", *COMPARES], literals: false).any?
    end

    # Whether `test` is Active Support's in every text. Its name is common as
    # data, as in `group :test`, so a literal alone says nothing.
    def titles? #: bool
      known = @titles
      return known unless known.nil?
      written = @source.ruby_paths.any? do |path|
        @source.marks(path).any? do |visit|
          case node = visit.node
          when Prism::DefNode then node.name == :test
          when Prism::AliasMethodNode then node.new_name.slice == "test" || node.new_name.slice == ":test"
          when Prism::CallNode
            ReplacedBodies::DEFINERS.include?(node.name.to_s) &&
              Array(node.arguments&.arguments).any? { (_1.is_a?(Prism::SymbolNode) || _1.is_a?(Prism::StringNode)) && _1.unescaped == "test" }
          end
        end
      end
      @titles = !written && !ReplacedBodies.new(@source, ["test"], literals: false).any?
    end

    # The words of a text that hold a value, each as a pattern. A word that is
    # all value says nothing, which the premise covers.
    # @rbs text: String -- with a NUL in place of each value
    def shapes(text) #: Array[Regexp]
      text.scan(/[[:alnum:]_\0]+/).filter_map do |word|
        word = word.to_s
        /\A#{word.split("\0", -1).map { Regexp.escape(_1) }.join("\\w*")}\z/i if word.include?("\0") && word.match?(/[[:alnum:]_]/)
      end
    end
  end
end
