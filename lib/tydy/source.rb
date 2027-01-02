# frozen_string_literal: true
# rbs_inline: enabled

require "prism"

module Tydy
  # The project's files as text and Prism trees, and the walk that knows
  # which class or module body a node is written in. It knows nothing of
  # types: the calls JSON and the hierarchy give those.
  class Source
    # @rbs @ruby: Array[String]
    # @rbs @templates: Array[String]
    # @rbs @data: Array[String]
    # @rbs @others: Array[String]
    # @rbs @text: Hash[String, String]
    # @rbs @trees: Hash[String, Prism::ParseResult]
    # @rbs @starts: Hash[String, Array[Integer]]
    # @rbs @index: Hash[String, Hash[Integer, Array[Visit]]]
    # @rbs @assigned: Hash[String, Hash[[Integer, Symbol], Array[Prism::Node]]]
    # @rbs @dispatch_inputs: Hash[String, Hash[[Integer, Symbol], Array[Prism::Node]]]
    # @rbs @marks: Hash[String, Array[Visit]]
    # @rbs @return_sites: Hash[String, Array[[String, Prism::DefNode]]]?
    # @rbs @opened: Set[String]?
    # @rbs @given_sites: GivenMethods::Sites?
    # @rbs @ambiguous_constants: Set[String]?
    # @rbs @replaced: Hash[String, bool]
    # @rbs @symbol_proc_override: [String, Prism::Location]?

    # Even a public-only lookup can distinguish a missing method from a
    # private one by the reason for its exception.
    PUBLIC_LOOKUPS = %i[public_send public_method public_instance_method].freeze #: Array[Symbol]
    PRIVATE_PROBES = (PUBLIC_LOOKUPS + %i[send __send__ to_enum enum_for method instance_method respond_to? private_method_defined?]).freeze #: Array[Symbol]

    # Test-double calls whose symbol/string arguments or hash keys name a method.
    STUB_DISPATCH = %i[stub stubs expects unstub receive receive_messages have_received].freeze #: Array[Symbol]

    # Calls that name a method by a literal and reach it at run time.
    DISPATCH = (PRIVATE_PROBES + STUB_DISPATCH + %i[try try! define_method alias_method remove_method undef_method delegate
      method_defined? public_method_defined? protected_method_defined? instance_variable_get private public protected module_function
      private_class_method public_class_method]).freeze #: Array[Symbol]

    TEMPLATES = %w[erb haml slim jbuilder builder].freeze #: Array[String]
    DATA = %w[.yml .yaml .json].freeze #: Array[String]

    # A node with the class or module body it is written in.
    Visit = Data.define(:node, :owner, :singleton, :scopes)

    # The nodes that can define, call, or spell a method, or open a class.
    MARKS = [Prism::DefNode, Prism::DefinedNode, Prism::AliasMethodNode, Prism::CallNode, Prism::HashPatternNode, Prism::SymbolNode,
             Prism::CallTargetNode, Prism::CallOperatorWriteNode, Prism::CallOrWriteNode, Prism::CallAndWriteNode,
             Prism::StringNode, Prism::SingletonClassNode, Prism::ClassNode, Prism::ModuleNode, Prism::ConstantWriteNode].to_set.compare_by_identity.freeze #: Set[Class]

    # A path like factory::Product::NAME runs factory. Classifying only the
    # outer node would allow argument edits to skip, repeat or move that call.
    # @rbs node: Prism::Node
    # @rbs forms: Array[Class]
    def self.simple_node?(node, forms) #: bool
      return false unless forms.any? { node.is_a?(_1) }
      return true unless node.is_a?(Prism::ConstantPathNode)
      path = node
      while (parent = path.parent)
        return parent.is_a?(Prism::ConstantReadNode) unless parent.is_a?(Prism::ConstantPathNode)
        path = parent
      end
      true
    end

    # Equal ASCII contents can still expose a different encoding. Escapes
    # can also force the runtime encoding independently of the source file.
    # @rbs left: Prism::StringNode
    # @rbs right: Prism::StringNode
    def self.same_string?(left, right) #: bool
      left.frozen? == right.frozen? && left.unescaped.b == right.unescaped.b &&
        left.unescaped.encoding == right.unescaped.encoding &&
        left.forced_utf8_encoding? == right.forced_utf8_encoding? &&
        left.forced_binary_encoding? == right.forced_binary_encoding?
    end

    # Check each copied token at its exact destination after all edits.
    # @rbs path: String
    # @rbs text: String
    # @rbs expected: Hash[Integer, Prism::StringNode]
    def self.strings_match?(path, text, expected) #: bool
      missing_copy(path, text, expected).nil?
    end

    # A keyword shorthand such as show(name:) also contains a send without
    # a receiver, but Prism does not set variable_call? on that node.
    # @rbs node: Prism::CallNode
    def self.bare_send?(node) #: bool
      !node.receiver && !node.opening_loc && !node.arguments && !node.block
    end

    # The start of a chained send can coincide with the start of its
    # receiver. Require the whole token and the original operation.
    # @rbs path: String
    # @rbs text: String
    # @rbs expected: Hash[Integer, Prism::Node]
    def self.missing_copy(path, text, expected) #: [Integer, Prism::Node]?
      parsed = Prism.parse(text, filepath: path)
      return expected.first unless parsed.success?
      remaining = expected.dup
      nodes = [parsed.value] #: Array[Prism::Node]
      while (node = nodes.pop)
        nodes.concat(node.compact_child_nodes)
        at = node.location.start_offset
        original = remaining[at] or next
        next unless original.location.length == node.location.length
        case original
        when Prism::StringNode
          next unless node.is_a?(Prism::StringNode) && same_string?(original, node)
        when Prism::CallNode
          next unless node.is_a?(Prism::CallNode) && bare_send?(node) && node.name == original.name
        else
          next
        end
        remaining.delete(at)
      end
      remaining.first
    end

    attr_reader :root #: String

    # @rbs root: String
    # @rbs ruby_paths: Array[String]
    def initialize(root, ruby_paths) #: void
      @root = root
      listed = project_files
      @ruby = (ruby_paths + listed.select { ruby?(_1) }).uniq.select { File.file?(File.join(root, _1)) }.sort
      @templates = listed.select { TEMPLATES.include?(File.extname(_1).delete_prefix(".")) }.sort
      @data = listed.select { DATA.include?(File.extname(_1)) && !_1.start_with?(".") && File.file?(File.join(root, _1)) }.sort
      @others = listed.select { File.file?(File.join(root, _1)) }.sort - @ruby - @templates
      @text = {} #: Hash[String, String]
      @trees = {} #: Hash[String, Prism::ParseResult]
      @starts = {} #: Hash[String, Array[Integer]]
      @index = {} #: Hash[String, Hash[Integer, Array[Visit]]]
      @assigned = {}
      @dispatch_inputs = {}
      @marks = {} #: Hash[String, Array[Visit]]
      @replaced = {} #: Hash[String, bool]
    end

    def ruby_paths #: Array[String]
      @ruby
    end


    # Include the explicitly edited file under the spelling that the
    # plan uses, even when the inventory spells it differently.
    # @rbs path: String
    def ruby_paths_with(path) #: Array[String]
      target = File.expand_path(File.join(root, path))
      @ruby.map { File.expand_path(File.join(root, _1)) == target ? path : _1 } | [path]
    end

    def template_paths #: Array[String]
      @templates
    end

    # The files that are neither Ruby by their name nor a template. `load`
    # takes a file of any name.
    def other_paths #: Array[String]
      @others
    end

    # The files the project's Ruby may read as data. A folder such as
    # `.github` holds the settings of other programs.
    def data_paths #: Array[String]
      @data
    end

    # @rbs path: String
    def text(path) #: String
      @text[path] ||= File.binread(File.join(root, path))
    end

    # @rbs path: String
    def tree(path) #: Prism::ParseResult
      @trees[path] ||= Prism.parse(text(path), filepath: path)
    end

    # rbs-inline groups adjacent comments in one column. A deeper
    # indent after the hash continues a type. Keep each byte offset
    # by replacing only the continuation hash with one space.
    # @rbs path: String
    def comment_groups(path) #: Array[[Prism::Location, String]]
      groups = [] #: Array[[Prism::Location, String]]
      entries = tree(path).comments.grep(Prism::InlineComment)
      index = 0
      while (first = entries[index])
        index += 1
        start = last = first.location
        body = start.slice.dup
        marker = body[/\A#[ \t]*(?=@rbs\b)/]
        if marker || body.start_with?("#:", "#[")
          while (candidate = entries[index])
            loc = candidate.location
            break unless loc.start_column == start.start_column && loc.start_line == last.end_line + 1
            gap = text(path).byteslice(last.end_offset...loc.start_offset).to_s
            break unless gap.strip.empty?
            first_text = loc.slice.index(/\S/, 1)
            break unless first_text ? first_text > (marker&.size || 1) : marker
            body << gap << " " << loc.slice[1..].to_s
            last = loc
            index += 1
          end
        end
        groups << [start, body]
      end
      groups
    end

    # The byte offset of a line and a column that counts characters, as the
    # type checker counts them.
    # @rbs path: String
    # @rbs line: Integer
    # @rbs column: Integer
    def offset(path, line, column) #: Integer
      starts = @starts[path] ||= line_starts(text(path))
      start = starts[line - 1] or return -1
      rest = text(path).byteslice(start, text(path).bytesize - start).to_s.force_encoding(Encoding::UTF_8)
      start + rest.each_char.first(column).join.bytesize
    end

    # Every node of a file, with the class or module it is written in
    # (`::A::B`, `::Object` at the top level), whether it is in a singleton
    # context, and the local scopes (defs, blocks, lambdas) around it.
    # @rbs path: String
    # @rbs &block: (Visit) -> void
    def each_visit(path, &block) #: void
      visit(tree(path).value, [], false, [], &block)
    end

    # The visits of the nodes in MARKS, in the order of #each_visit. They are
    # kept, because a plan reads every file more than once, and `refs --each`
    # plans thousands of methods on one source.
    # @rbs path: String
    def marks(path) #: Array[Visit]
      @marks[path] ||= begin
        found = [] #: Array[Visit]
        each_visit(path) { found << _1 if MARKS.include?(_1.node.class) }
        found
      end
    end

    # Whether a text may give a method of the name another body, as
    # ReplacedBodies follows it. Every name that a run asks about shares it.
    # @rbs name: String
    def replaced?(name) #: bool
      @replaced.fetch(name) { @replaced[name] = ReplacedBodies.new(self, [name], alone: true).any? }
    end

    # Where the texts give a class a method by another way than its body,
    # kept for the same reason as #marks.
    def given_sites = @given_sites ||= GivenMethods.sites(self) #: GivenMethods::Sites

    # A test can bind a constant absent from the signatures. In that
    # case the checked owner alone cannot identify a double's subject.
    def ambiguous_constants #: Set[String]
      cached = @ambiguous_constants
      return cached if cached
      names = Set.new #: Set[String]
      declarations = Set.new #: Set[String]
      ruby_paths.each do |path|
        unless tree(path).success?
          names.add("*")
          next
        end
        each_visit(path) do |visit|
          case node = visit.node
          when Prism::ClassNode, Prism::ModuleNode
            constant = node.constant_path
            unless constant.is_a?(Prism::ConstantReadNode) || constant.is_a?(Prism::ConstantPathNode)
              names.add("*")
              next
            end
            name = constant.name.to_s
            names.add(name) unless declarations.add?(name)
          when Prism::ConstantWriteNode, Prism::ConstantOrWriteNode, Prism::ConstantAndWriteNode, Prism::ConstantOperatorWriteNode, Prism::ConstantTargetNode, Prism::ConstantPathTargetNode
            names.add(node.name.to_s)
          when Prism::ConstantPathWriteNode, Prism::ConstantPathOrWriteNode, Prism::ConstantPathAndWriteNode, Prism::ConstantPathOperatorWriteNode
            names.add(node.target.name.to_s)
          when Prism::CallNode
            names.add("*") if %i[const_set remove_const].include?(node.name)
          when Prism::SymbolNode, Prism::StringNode
            names.add("*") if %w[const_set remove_const].include?(node.unescaped)
          end
        end
      end
      @ambiguous_constants = names
    end

    # The last names of the classes and modules that the project's Ruby opens.
    def opened #: Set[String]
      @opened ||= ruby_paths.flat_map do |path|
        marks(path).filter_map do |v|
          node = v.node
          node.constant_path.slice.split("::").last if node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
        end
      end.to_set
    end

    # The visits of the nodes that start at a byte offset, outermost first.
    # @rbs path: String
    # @rbs offset: Integer
    def visits_at(path, offset) #: Array[Visit]
      index = @index[path] ||= begin
        map = {} #: Hash[Integer, Array[Visit]]
        each_visit(path) { (map[_1.node.location.start_offset] ||= []) << _1 }
        map
      end
      index[offset] || []
    end

    # defined? can inspect an operand without evaluating it. Match only
    # descendants so that a whole probe can still move as one expression.
    # @rbs path: String
    # @rbs operand: Prism::Node
    def syntax_observed?(path, operand) #: bool
      return false unless text(path).include?("defined?")
      found = tree(path).value.breadth_first_search do |node|
        node.is_a?(Prism::DefinedNode) && !node.value.breadth_first_search { |child| child.equal?(operand) }.nil?
      end
      !found.nil?
    end

    # A new private method can be seen by defined? or by reflection,
    # even in a subclass or a file the checker did not visit. Match
    # decoded literal names because an escape may hide the spelling.
    # @rbs name: String
    # @rbs &affected: (String) -> bool
    def private_method_probe(name, &affected) #: [String, Integer, String, String?]?
      ruby_paths.each do |path|
        contents = text(path)
        next unless contents.include?("defined?") || PRIVATE_PROBES.any? { contents.include?(_1.to_s) }
        each_visit(path) do |visit|
          probe = visit.node
          case probe
          when Prism::DefinedNode
            call = probe.value.breadth_first_search do |node|
              node.is_a?(Prism::CallNode) && !node.receiver && node.name.to_s == name
            end
            return [path, call.location.start_line, "defined? observes whether #{name} exists", nil] if call
          when Prism::CallNode
            next unless PRIVATE_PROBES.include?(probe.name)
            args = probe.arguments&.arguments or next
            # The second flag of private_method_defined? controls
            # inheritance, so false still checks the class itself.
            flag = ungroup(args[1])
            next if probe.name == :respond_to? && (!flag || flag.is_a?(Prism::FalseNode) || flag.is_a?(Prism::NilNode))
            key = ungroup(args.first)
            case key
            when Prism::SymbolNode, Prism::StringNode
              next unless key.unescaped == name
            when Prism::LocalVariableReadNode
              # A grouped expression can write the name before reading it.
              names = key.equal?(args.first) ? local_method_names(path, visit, key) : nil
              unless names
                # Only attribute an unknown name to a receiver we can
                # connect to the new method. The key need not equal it.
                next if visit.singleton || !affected.call(visit.owner)
                next unless !probe.receiver || probe.receiver.is_a?(Prism::SelfNode) || probe.receiver.slice == "self.class"
                return [path, probe.location.start_line, "#{probe.name} reads #{key.name}, whose method name is unknown",
                        "use an explicit method name or keep the existing code"]
              end
              next unless names.include?(name)
            else
              next
            end
            if PUBLIC_LOOKUPS.include?(probe.name)
              return [path, probe.location.start_line, "#{probe.name} may report #{name} as private instead of missing", nil]
            end
            return [path, probe.location.start_line, "#{probe.name} may observe the new private method #{name}", nil]
          end
        end
      end
      nil
    end

    # In show(name:) and {name:} the read covers the key and its colon.
    # Insert the value after the key instead of replacing the entire token.
    # @rbs path: String
    # @rbs read: Prism::LocalVariableReadNode
    def substitution_start(path, read) #: Integer
      implicit = visits_at(path, read.location.start_offset).any? do |site|
        node = site.node
        node.is_a?(Prism::ImplicitNode) && node.value.equal?(read)
      end
      implicit ? read.location.end_offset : read.location.start_offset
    end

    # A message's offset distinguishes the inner and outer calls of a chain,
    # even when they start at the same receiver.
    # @rbs path: String
    # @rbs offset: Integer
    def call_at(path, offset) #: Prism::CallNode?
      found = nil #: Prism::CallNode?
      each_visit(path) do |visit|
        node = visit.node
        found = node if node.is_a?(Prism::CallNode) && node.message_loc&.start_offset == offset
      end
      found
    end

    # Only for finding possible dispatch names. Treat each element as a
    # candidate, never as proof of the value or type of a particular slot.
    # @rbs path: String
    # @rbs expression: Prism::Node?
    def dispatch_values(path, expression) #: Array[Prism::Node]
      queue = [expression].compact #: Array[Prism::Node]
      value_calls(path, queue, chain: false, dispatch: true)
      queue
    end

    # @rbs path: String
    def dispatch_inputs(path) #: Hash[[Integer, Symbol], Array[Prism::Node]]
      @dispatch_inputs[path] ||= begin
        map = {} #: Hash[[Integer, Symbol], Array[Prism::Node]]
        each_visit(path) do |entry|
          node = entry.node
          case node
          when Prism::MultiWriteNode
            (node.lefts + node.rights).each do |slot|
              next unless slot.is_a?(Prism::LocalVariableTargetNode)
              key = [entry.scopes[-1 - slot.depth].object_id, slot.name] #: [Integer, Symbol]
              (map[key] ||= []) << node.value
            end
          when Prism::CallNode
            block = node.block
            next unless block.is_a?(Prism::BlockNode) && node.receiver
            params = block.parameters
            if params.is_a?(Prism::NumberedParametersNode)
              (1..params.maximum).each do |index|
                (map[[block.object_id, :"_#{index}"]] ||= []) << node.receiver
              end
              next
            elsif params.is_a?(Prism::ItParametersNode)
              (map[[block.object_id, :it]] ||= []) << node.receiver
              next
            end
            next unless params.is_a?(Prism::BlockParametersNode) && params.parameters
            params.parameters.requireds.each do |param|
              next unless param.is_a?(Prism::RequiredParameterNode)
              (map[[block.object_id, param.name]] ||= []) << node.receiver
            end
          end
        end
        map
      end
    end

    # A local can keep a call's result across a line or a block boundary.
    # Count writes to the same binding, including conditional writes. No
    # order of the writes is assumed, since a closure can run later.
    # @rbs path: String
    # @rbs read: Prism::LocalVariableReadNode
    def assigned_values(path, read) #: Array[Prism::Node]
      site = visits_at(path, read.location.start_offset).find { _1.node.equal?(read) } or return []
      writes = @assigned[path] ||= begin
        map = {} #: Hash[[Integer, Symbol], Array[Prism::Node]]
        each_visit(path) do |entry|
          node = entry.node
          case node
          when Prism::LocalVariableWriteNode, Prism::LocalVariableAndWriteNode, Prism::LocalVariableOrWriteNode
            key = [entry.scopes[-1 - node.depth].object_id, node.name] #: [Integer, Symbol]
            (map[key] ||= []) << node.value
          end
        end
        map
      end
      writes[[site.scopes[-1 - read.depth].object_id, read.name]] || []
    end

    # Parentheses and local assignments can separate a call from one
    # on its result. Follow the receiver, leaving its arguments alone.
    # @rbs path: String
    # @rbs offset: Integer
    # @rbs name: String
    def receiver_calls(path, offset, name) #: Array[Prism::CallNode]
      queue = [] #: Array[Prism::Node]
      visits_at(path, offset).each do |entry|
        node = entry.node
        queue << node.receiver if node.is_a?(Prism::CallNode) && node.name.to_s == name && node.receiver
      end
      value_calls(path, queue, chain: true)
    end

    # Literal arrays have a fixed expansion. A local can be mutated
    # through another reference after its assignment.
    # @rbs splat: Prism::SplatNode
    def splat_values(splat) #: Array[Prism::Node]?
      pending = [splat] #: Array[Prism::Node]
      values = [] #: Array[Prism::Node]
      while (element = pending.pop)
        if element.is_a?(Prism::SplatNode)
          array = element.expression
          return unless array.is_a?(Prism::ArrayNode)
          pending.concat(array.elements.reverse)
        else
          values << element
        end
      end
      values
    end

    # A double splat can supply a keyword even when the call has no
    # explicit label for it. Keep every candidate for duplicate keys.
    # @rbs hash: Prism::KeywordHashNode
    def expanded_keywords(hash) #: Hash[String, Array[Prism::Node]]?
      pending = hash.elements.dup
      values = {} #: Hash[String, Array[Prism::Node]]
      while (pair = pending.pop)
        if pair.is_a?(Prism::AssocSplatNode)
          nested = pair.value
          return unless nested.is_a?(Prism::HashNode)
          pending.concat(nested.elements)
        elsif pair.is_a?(Prism::AssocNode)
          return unless pair.key.is_a?(Prism::SymbolNode)
          (values[pair.key.unescaped.to_s] ||= []) << pair.value
        end
      end
      values
    end

    # @rbs declaration: String
    def return_sites(declaration) #: Array[[String, Prism::DefNode]]
      sites = @return_sites ||= begin
        index = {} #: Hash[String, Array[[String, Prism::DefNode]]]
        ruby_paths.each do |path|
          marks(path).each do |entry|
            node = entry.node
            next unless node.is_a?(Prism::DefNode)
            next if node.receiver && !node.receiver.is_a?(Prism::SelfNode)
            separator = entry.singleton || node.receiver ? "." : "#"
            (index["#{entry.owner}#{separator}#{node.name}"] ||= []) << [path, node]
          end
        end
        index
      end
      sites[declaration] || []
    end

    # Follow the final expression and explicit returns, including returns
    # from ordinary blocks. A nested method or lambda returns to its caller.
    # @rbs declaration: String
    # @rbs positions: Set[Integer | String]
    # @rbs positional: Integer
    # @rbs keywords: Set[String]
    # @rbs forwarded: Hash[Integer, Array[Prism::Node]]
    def returned_calls(declaration, positions, positional, keywords, forwarded) #: Array[[String, Prism::CallNode]]
      result = [] #: Array[[String, Prism::CallNode]]
      return_sites(declaration).each do |path, definition|
        body = definition.body or next
        values = [body] #: Array[Prism::Node]
        nodes = [body] #: Array[Prism::Node]
        nodes.each do |node|
          next if node.is_a?(Prism::DefNode) || node.is_a?(Prism::LambdaNode)
          if node.is_a?(Prism::ReturnNode) && (args = node.arguments) && args.arguments.size == 1
            values.concat(args.arguments)
          end
          nodes.concat(node.compact_child_nodes)
        end
        value_calls(path, values, chain: false, forwarded: forwarded).each { |call| result << [path, call] }
        # The traversal leaves the reads that can supply the result in
        # values. A leading required parameter has a fixed argument index.
        params = definition.parameters or next
        # A default can read another parameter. Follow only defaults that
        # this call can evaluate, at most once even for repeated reads.
        expanded = Set.new #: Set[Symbol]
        values.each do |read|
          next unless read.is_a?(Prism::LocalVariableReadNode)
          site = visits_at(path, read.location.start_offset).find { _1.node.equal?(read) }
          next unless site && site.scopes[-1 - read.depth].equal?(definition)
          next unless expanded.add?(read.name)
          params.requireds.each_with_index do |param, index|
            positions << index if param.is_a?(Prism::RequiredParameterNode) && param.name == read.name
          end
          params.optionals.each_with_index do |optional, index|
            next unless optional.name == read.name
            position = params.requireds.size + index
            positions << position
            if positional <= position + params.posts.size
              omitted = [optional.value] #: Array[Prism::Node]
              value_calls(path, omitted, chain: false, forwarded: forwarded).each { |call| result << [path, call] }
              values.concat(omitted)
            end
          end
          params.keywords.each do |keyword|
            next unless keyword.name == read.name
            positions << keyword.name.to_s
            if keyword.is_a?(Prism::OptionalKeywordParameterNode) && !keywords.include?(keyword.name.to_s)
              fallback = [keyword.value] #: Array[Prism::Node]
              value_calls(path, fallback, chain: false, forwarded: forwarded).each { |call| result << [path, call] }
              values.concat(fallback)
            end
          end
        end
      end
      result
    end

    # @rbs path: String
    # @rbs queue: Array[Prism::Node]
    # @rbs chain: bool
    # @rbs forwarded: Hash[Integer, Array[Prism::Node]]?
    # @rbs dispatch: bool
    def value_calls(path, queue, chain:, forwarded: nil, dispatch: false) #: Array[Prism::CallNode]
      seen = Set.new #: Set[Integer]
      found = [] #: Array[Prism::CallNode]
      queue.each do |node|
        next unless seen.add?(node.object_id)
        case node
        when Prism::CallNode
          found << node
          queue.concat(forwarded[node.object_id] || []) if forwarded
          queue << node.receiver if chain && node.receiver
          if dispatch && %i[[] fetch at first last sample values keys].include?(node.name) && node.receiver
            queue << node.receiver
          end
        when Prism::ArrayNode, Prism::HashNode, Prism::AssocNode, Prism::SplatNode
          queue.concat(node.compact_child_nodes) if dispatch
        when Prism::ItLocalVariableReadNode
          next unless dispatch
          site = visits_at(path, node.location.start_offset).find { _1.node.equal?(node) } or next
          queue.concat(dispatch_inputs(path)[[site.scopes.last.object_id, :it]] || [])
        when Prism::LocalVariableReadNode
          queue.concat(assigned_values(path, node))
          next unless dispatch
          site = visits_at(path, node.location.start_offset).find { _1.node.equal?(node) } or next
          key = [site.scopes[-1 - node.depth].object_id, node.name] #: [Integer, Symbol]
          queue.concat(dispatch_inputs(path)[key] || [])
        when Prism::StatementsNode then queue.concat(node.body.last(1))
        when Prism::IfNode, Prism::UnlessNode then queue.concat(node.compact_child_nodes - [node.predicate])
        when Prism::CaseNode, Prism::CaseMatchNode
          queue.concat(node.conditions)
          queue << node.else_clause if node.else_clause
        when Prism::WhenNode, Prism::InNode
          queue << node.statements if node.statements
        when Prism::BeginNode
          # A successful else replaces the body value. An ensure never does.
          value = node.else_clause || node.statements
          queue << value if value
          queue << node.rescue_clause if node.rescue_clause
        when Prism::RescueNode
          queue << node.statements if node.statements
          queue << node.subsequent if node.subsequent
        when Prism::RescueModifierNode
          queue.concat(node.compact_child_nodes)
        when Prism::ParenthesesNode, Prism::ElseNode, Prism::AndNode, Prism::OrNode, Prism::LocalVariableWriteNode
          queue.concat(node.compact_child_nodes)
        end
      end
      found
    end

    # Can this read cross a computation? The computation can invoke a
    # closure defined elsewhere. Match the binding by Prism's lexical depth
    # so a write to a shadowing block parameter does not count.
    # @rbs path: String
    # @rbs read: Prism::Node
    # @rbs computation: Prism::Node
    # @rbs deferred: bool
    def stable_read?(path, read, computation, deferred: false) #: bool
      return false if read.is_a?(Prism::InstanceVariableReadNode)
      return true unless read.is_a?(Prism::LocalVariableReadNode)
      site = visits_at(path, read.location.start_offset).find { _1.node.equal?(read) } or return false
      scope = site.scopes[-1 - read.depth]
      each_visit(path) do |visit|
        node = visit.node
        case node
        when Prism::LocalVariableWriteNode, Prism::LocalVariableOperatorWriteNode, Prism::LocalVariableOrWriteNode,
             Prism::LocalVariableAndWriteNode, Prism::LocalVariableTargetNode
          next unless node.name == read.name && visit.scopes[-1 - node.depth].equal?(scope)
          return false if node.depth > 0 || computation.breadth_first_search { _1.equal?(node) }
          # A block may escape the call. Require direct assignments made
          # before this read, outside any loop that could revisit them.
          if deferred
            statements = scope ? scope.body : tree(path).value.statements
            return false unless statements.is_a?(Prism::StatementsNode) && statements.body.include?(node) &&
              node.location.end_offset <= read.location.start_offset
          end
        when Prism::CallNode
          next unless %i[binding eval local_variable_set].include?(node.name)
          return false if !scope || visit.scopes.include?(scope)
        end
      end
      true
    end

    def project_files #: Array[String]
      out, status = Open3.capture2("git", "ls-files", "-z", "--cached", "--others", "--exclude-standard", chdir: root, err: File::NULL)
      return out.split("\0") if status.success?
      Dir.glob("**/*", base: root).reject { _1.start_with?("vendor/", "node_modules/", "tmp/") }
    rescue SystemCallError
      []
    end

    # Trace the last assignments in the same method, nearest first.
    # A conditional assignment leaves the previous value reachable. A
    # direct assignment stops the search. Unsupported flow stays unknown.
    # @rbs path: String
    # @rbs visit: Visit
    # @rbs key: Prism::LocalVariableReadNode
    def local_method_names(path, visit, key) #: Array[String]?
      scope = visit.scopes.last
      return unless scope.is_a?(Prism::DefNode) && key.depth.zero?
      body = scope.body
      return unless body.is_a?(Prism::StatementsNode)
      at = body.body.index { _1.location.start_offset == visit.node.location.start_offset } or return
      # An earlier closure can run inside this statement after assignment.
      return unless stable_read?(path, key, body.body.fetch(at))
      wanted = key.name
      names = [] #: Array[String]
      body.body.take(at).reverse_each do |statement|
        guarded = false
        if statement.is_a?(Prism::IfNode) || statement.is_a?(Prism::UnlessNode)
          guarded = true
          return if statement.is_a?(Prism::IfNode) ? statement.subsequent : statement.else_clause
          test = statement.predicate
          return unless test.is_a?(Prism::LocalVariableReadNode) || test.is_a?(Prism::InstanceVariableReadNode)
          branch = statement.statements
          return unless branch && branch.body.one?
          statement = branch.body.fetch(0)
        end
        return unless statement.is_a?(Prism::LocalVariableWriteNode)
        value = statement.value
        if value.is_a?(Prism::LocalVariableReadNode)
          # A copy reads the source at this assignment. Writes to the
          # source after the copy cannot change the saved symbol.
          return if guarded || !value.depth.zero?
          wanted = value.name if statement.name == wanted
          next
        end
        return unless value.is_a?(Prism::SymbolNode) || (value.is_a?(Prism::StringNode) && value.frozen?)
        next unless statement.name == wanted
        names << value.unescaped
        return names unless guarded
      end
      nil
    end

    # Parentheses can hide a literal name, a false flag or a superclass.
    # @rbs node: Prism::Node?
    def ungroup(node) #: Prism::Node?
      while node.is_a?(Prism::ParenthesesNode)
        body = node.body
        break unless body.is_a?(Prism::StatementsNode)
        node = body.body.last
      end
      node
    end

    # The symbol conversion can itself run a project-defined method.
    # Recognize ordinary reopenings of the core class and direct evals.
    def symbol_proc_override #: [String, Prism::Location]?
      return @symbol_proc_override if defined?(@symbol_proc_override)
      @symbol_proc_override = find_symbol_proc_override
    end

    private

    def find_symbol_proc_override #: [String, Prism::Location]?
      core = %w[::Symbol ::Object::Symbol Symbol Object::Symbol]
      ruby_paths.each do |path|
        next unless text(path).match?(/\bSymbol\b/)
        each_visit(path) do |visit|
          node = visit.node
          # The alias may be reopened in another file, outside this walk.
          case node
          when Prism::ConstantWriteNode, Prism::ConstantPathWriteNode, Prism::LocalVariableWriteNode
            return [path, node.location] if core.include?(ungroup(node.value)&.slice)
          when Prism::CallNode
            receiver = ungroup(node.receiver)&.slice
            if node.name == :refine && core.include?(ungroup(node.arguments&.arguments&.first)&.slice)
              return [path, node.location]
            end
            # Even inside a module, an unqualified constant can resolve
            # to the top-level Symbol or Object.
            if core.include?(receiver)
              block = node.block
              if %i[class_eval module_eval class_exec module_exec].include?(node.name)
                return [path, node.location] if node.arguments || !block.is_a?(Prism::BlockNode)
                return [path, node.location] if block.breadth_first_search { changes_symbol_proc?(_1) }
              elsif changes_symbol_proc?(node, explicit: true)
                return [path, node.location]
              end
            end
          end
          next unless %w[::Symbol ::Object::Symbol].include?(visit.owner) && !visit.singleton
          return [path, node.location] if changes_symbol_proc?(node)
        end
      end
      nil
    end

    # @rbs node: Prism::Node
    # @rbs explicit: bool
    def changes_symbol_proc?(node, explicit: false) #: bool
      case node
      when Prism::DefNode
        !node.receiver && node.name == :to_proc
      when Prism::AliasMethodNode
        target = node.new_name
        target.is_a?(Prism::SymbolNode) && target.unescaped == "to_proc"
      when Prism::UndefNode
        node.names.any? { _1.is_a?(Prism::SymbolNode) && _1.unescaped == "to_proc" }
      when Prism::CallNode
        return false if !explicit && node.receiver && !node.receiver.is_a?(Prism::SelfNode)
        return true if %i[include prepend send public_send __send__ method public_method].include?(node.name)
        return false unless %i[define_method alias_method remove_method undef_method].include?(node.name)
        args = node.arguments&.arguments || []
        names = %i[define_method alias_method].include?(node.name) ? args.take(1) : args
        names.any? do |name|
          if name.is_a?(Prism::SymbolNode) || name.is_a?(Prism::StringNode)
            name.unescaped == "to_proc"
          else
            true
          end
        end
      else
        false
      end
    end


    # @rbs node: Prism::Node
    # @rbs nesting: Array[String]
    # @rbs singleton: bool
    # @rbs scopes: Array[Prism::Node]
    # @rbs &block: (Visit) -> void
    def visit(node, nesting, singleton, scopes, &block) #: void
      owner = nesting.empty? ? "::Object" : "::" + nesting.join("::")
      block.call(Visit.new(node: node, owner: owner, singleton: singleton, scopes: scopes))
      case node
      when Prism::ClassNode, Prism::ModuleNode
        path = node.constant_path.slice
        inner = path.start_with?("::") ? [path.delete_prefix("::")] : nesting + [path]
        node.superclass && visit(node.superclass, nesting, singleton, scopes, &block) if node.is_a?(Prism::ClassNode)
        node.body && visit(node.body, inner, false, [], &block)
      when Prism::SingletonClassNode
        # `class << card` opens one object, not the class around it. No
        # class has a name like this, so no owner matches it.
        inner = node.expression.is_a?(Prism::SelfNode) && scopes.empty? ? nesting : nesting + ["(object)"]
        visit(node.expression, nesting, singleton, scopes, &block)
        node.body && visit(node.body, inner, true, [], &block)
      when Prism::DefNode
        node.compact_child_nodes.each { visit(_1, nesting, singleton || !node.receiver.nil?, [node], &block) }
      when Prism::CallNode
        # ActiveSupport::Concern builds a module named ClassMethods from the
        # block of `class_methods`, so a def there is that module's method,
        # not one of the module the block is written in.
        if node.name == :class_methods && node.receiver.nil? && scopes.empty? && !singleton && !nesting.empty? && (given = node.block).is_a?(Prism::BlockNode)
          node.compact_child_nodes.each { _1.equal?(given) || visit(_1, nesting, singleton, scopes, &block) }
          body = given.body
          body && visit(body, nesting + ["ClassMethods"], false, [], &block)
        else
          node.compact_child_nodes.each { visit(_1, nesting, singleton, scopes, &block) }
        end
      when Prism::BlockNode, Prism::LambdaNode
        node.compact_child_nodes.each { visit(_1, nesting, singleton, scopes + [node], &block) }
      else
        node.compact_child_nodes.each { visit(_1, nesting, singleton, scopes, &block) }
      end
    end

    # @rbs path: String
    def ruby?(path) #: bool
      return true if path.end_with?(".rb", ".rake", ".ru", ".gemspec") || %w[Rakefile Gemfile].include?(File.basename(path))
      # A script such as bin/setup has no extension; its first line says Ruby.
      return false unless File.extname(path).empty? && File.file?(File.join(root, path))
      File.open(File.join(root, path), "rb") { _1.gets.to_s }.match?(/\A#!.*\bruby\b/)
    rescue SystemCallError
      false
    end

    # @rbs text: String
    def line_starts(text) #: Array[Integer]
      starts = [0]
      text.each_byte.with_index { |b, i| starts << i + 1 if b == 10 }
      starts
    end
  end
end
