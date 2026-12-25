# frozen_string_literal: true
# rbs_inline: enabled

require "prism"

module Tydy
  # Whether one changed file leaves the program what it was: the kind of
  # change that shows it, or the parts a person has to read. It takes texts
  # and knows nothing of git, types, or what a method does: a method whose
  # body changed is a part to read, however small the change is.
  class SameProgram
    # A part to read: its line in the new text (in the old one where it is gone).
    Part = Data.define(:line, :name, :reason)

    TESTS = %r{\A(?:test|spec)/} #: Regexp
    # An app may render a page of prose that stands beside its code.
    PROSE = %r{\A(?!app/|lib/|config/).*\.(?:md|markdown|rdoc|adoc)\z} #: Regexp
    RUBY = /(?:\.(?:rb|rake|ru|gemspec)|(?:\A|\/)(?:Rakefile|Gemfile))\z/ #: Regexp

    # What a test framework calls by itself. One that is new in a class runs
    # around the tests that were there.
    HOOKS = /setup|teardown|\Arun|\Ainitialize\z|\Amethod_missing\z/ #: Regexp

    attr_reader :kind #: String?
    attr_reader :parts #: Array[Part]

    # @rbs @path: String

    # @rbs path: String -- from the top of the project
    # @rbs before: String? -- nil where the file is new
    # @rbs after: String? -- nil where the file is gone
    def initialize(path, before, after) #: void
      @path = path
      @kind = nil #: String?
      @parts = [] #: Array[Part]
      if path.match?(TESTS) then tests(before, after)
      elsif ruby?(before || after.to_s) then ruby(before, after)
      elsif path.end_with?(".rbs") then @kind = "signatures"
      elsif path.match?(PROSE) then @kind = "documentation"
      else whole("tydy does not know what this file changes in the program")
      end
    end

    private

    # @rbs text: String
    def ruby?(text) #: bool
      @path.match?(RUBY) || (File.extname(@path).empty? && text.b.match?(/\A#!.*\bruby\b/))
    end

    # @rbs reason: String
    def whole(reason) #: void
      @parts = [Part.new(line: 1, name: nil, reason: reason)]
    end

    # A test is no part of the program, but one that was weakened no longer
    # guards it. So a new test is shown, and a test that changed is not.
    # @rbs before: String?
    # @rbs after: String?
    def tests(before, after) #: void
      return @kind = "new tests" unless before
      return whole("a file of the tests is gone") unless after
      return whole("a file that the tests read changed") unless ruby?(before)
      old = parse(before)
      new = parse(after)
      return whole("the file does not parse") unless old && new
      return @kind = "comments and layout" if same?(old, new)
      called = names(old.value)
      if old.data_loc&.slice == new.data_loc&.slice && grown?(statements(old.value), statements(new.value), called)
        @kind = "new tests"
      else
        differences(old.value, new.value)
        @parts = parts.reject { _1.reason == "new" }
        whole("a test that was there may run in another way") if parts.empty?
      end
    end

    # @rbs before: String?
    # @rbs after: String?
    def ruby(before, after) #: void
      return whole("a new file of the program") unless before
      return whole("a file of the program is gone") unless after
      old = parse(before)
      new = parse(after)
      return whole("the file does not parse") unless old && new
      return @kind = "comments and layout" if same?(old, new)
      differences(old.value, new.value)
      whole("code between the methods changed place, or __LINE__ or the data after __END__ changed") if parts.empty?
    end

    # @rbs text: String
    def parse(text) #: Prism::ParseResult?
      result = Prism.parse(text, filepath: @path)
      result if result.success?
    end

    # Prism compares two trees by their nodes, values, and flags, which hold
    # what a magic comment such as frozen_string_literal does, and not by
    # their places. `__LINE__` is the one node whose value is its place.
    # @rbs old: Prism::ParseResult
    # @rbs new: Prism::ParseResult
    def same?(old, new) #: bool
      return false unless old.value === new.value && old.data_loc&.slice == new.data_loc&.slice
      lines(old.value) == lines(new.value)
    end

    # @rbs tree: Prism::Node
    def lines(tree) #: Array[Integer]
      each(tree).grep(Prism::SourceLineNode).map { _1.location.start_line }
    end

    # @rbs tree: Prism::Node
    def names(tree) #: Set[Symbol]
      each(tree).filter_map { _1.name if _1.is_a?(Prism::CallNode) || _1.is_a?(Prism::DefNode) }.to_set
    end

    # @rbs tree: Prism::Node
    def each(tree) #: Array[Prism::Node]
      found = [] #: Array[Prism::Node]
      left = [tree] #: Array[Prism::Node]
      while (node = left.pop)
        found << node
        left.concat(node.compact_child_nodes.reverse)
      end
      found
    end

    # @rbs node: Prism::Node?
    def statements(node) #: Array[Prism::Node]
      node = node.statements if node.is_a?(Prism::ProgramNode)
      node.is_a?(Prism::StatementsNode) ? node.body : [node].compact
    end

    # Whether the new statements are the old ones in their order with others
    # between them that no old test reaches: a method of a name the old text
    # neither calls nor defines, and a test of its own.
    # @rbs old: Array[Prism::Node]
    # @rbs new: Array[Prism::Node]
    # @rbs called: Set[Symbol]
    def grown?(old, new, called) #: bool
      left = old.dup
      rest = new.all? do |node|
        first = left.first
        if first && (first === node || opened?(first, node, called)) then left.shift
        else
          case node
          when Prism::DefNode then !called.include?(node.name) && !node.name.match?(HOOKS)
          when Prism::CallNode then node.name == :test && !node.receiver && node.block
          else false
          end
        end
      end
      rest && left.empty?
    end

    # @rbs old: Prism::Node
    # @rbs new: Prism::Node
    # @rbs called: Set[Symbol]
    def opened?(old, new, called) #: bool
      return false unless old.class == new.class && (old.is_a?(Prism::ClassNode) || old.is_a?(Prism::ModuleNode)) &&
        (new.is_a?(Prism::ClassNode) || new.is_a?(Prism::ModuleNode))
      return false unless old.constant_path === new.constant_path
      return false if old.is_a?(Prism::ClassNode) && new.is_a?(Prism::ClassNode) && old.superclass&.slice != new.superclass&.slice
      grown?(statements(old.body), statements(new.body), called)
    end

    # The methods, constants, and other lines of a body that are not in both texts.
    # @rbs old: Prism::Node
    # @rbs new: Prism::Node
    def differences(old, new) #: void
      a = units(old)
      b = units(new)
      (b.keys | a.keys).each do |name|
        was = a.fetch(name, [])
        is = b.fetch(name, [])
        next if was.size == is.size && was.zip(is).all? { |x, y| x === y }
        node = is.find { |y| was.none? { |x| x === y } } || is.first || was.first or next
        reason = was.empty? ? "new" : (is.empty? ? "gone" : "changed")
        parts << Part.new(line: node.location.start_line, name: name, reason: reason)
      end
    end

    # @rbs node: Prism::Node?
    # @rbs nesting: String
    # @rbs found: Hash[String, Array[Prism::Node]]
    def units(node, nesting = "", found = {}) #: Hash[String, Array[Prism::Node]]
      statements(node).each do |s|
        case s
        when Prism::ClassNode, Prism::ModuleNode
          inner = [nesting, s.constant_path.slice].reject(&:empty?).join("::")
          parent = s.is_a?(Prism::ClassNode) ? s.superclass : nil
          (found["#{inner} < "] ||= []) << parent if parent
          (found[inner] ||= []) if s.body.nil?
          units(s.body, inner, found)
        when Prism::DefNode
          (found["#{nesting}#{s.receiver ? "." : "#"}#{s.name}"] ||= []) << s
        when Prism::ConstantWriteNode
          (found[[nesting, s.name.to_s].reject(&:empty?).join("::")] ||= []) << s
        else
          (found["the body of #{nesting.empty? ? "the file" : nesting}"] ||= []) << s
        end
      end
      found
    end
  end
end
