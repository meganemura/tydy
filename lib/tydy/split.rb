# frozen_string_literal: true
# rbs_inline: enabled

require "fileutils"

module Tydy
  # Members of one class or module body moved to a new file that opens the
  # same class again. The text of each member stays byte for byte, inside the
  # same nesting, so constants, instance variables, `super`, and `self` mean
  # what they meant, and no signature changes.
  #
  # What does change is when the members are defined: after the file's own
  # class body instead of within it. So the plan follows the code that runs
  # while the body loads, through the methods it calls, and refuses when it
  # reaches a member that would not be there yet.
  class Split
    # A run of whole lines that leaves the file, with the visibility its
    # section gave it (nil where a section says nothing about it).
    Piece = Data.define(:from, :to, :line, :visibility)

    # A member of the body: what it defines, and the statement that does it.
    Member = Data.define(:statement, :names, :visibility)

    # Calls that change what the names among their arguments are. One that
    # names only moved members moves with them.
    MARKERS = {
      private: "#", public: "#", protected: "#",
      private_class_method: ".", public_class_method: ".",
      private_constant: "::", public_constant: "::"
    }.freeze #: Hash[Symbol, String]

    SECTIONS = %i[private public protected].freeze #: Array[Symbol]
    ATTRIBUTES = %i[attr_reader attr_writer attr_accessor].freeze #: Array[Symbol]

    # Ruby runs these by itself while classes load, with no call to follow.
    HOOKS = %w[inherited included extended prepended method_added singleton_method_added const_added
      const_missing method_missing respond_to_missing? extend_object append_features prepend_features].freeze #: Array[String]

    # Ruby's own methods call these on an object they are handed.
    IMPLICIT = %w[to_s to_str inspect to_a to_ary to_h to_hash to_proc to_sym to_int each <=> == === eql? hash coerce
      call begin end succ initialize_copy].freeze #: Array[String]

    # What reads its own place, so it means another thing in another file.
    PLACED = %w[__dir__ require_relative caller caller_locations].freeze #: Array[String]

    # Reflection that sees which members there are.
    LISTS = %w[instance_methods public_instance_methods private_instance_methods protected_instance_methods
      singleton_methods methods public_methods private_methods constants].freeze #: Array[String]

    # Reflection on one name, which its first argument gives.
    ASKS = %w[method_defined? public_method_defined? private_method_defined? protected_method_defined? instance_method
      public_instance_method const_defined? const_get const_source_location].freeze #: Array[String]

    # Calls that run a lambda they are given or called on.
    RUNS = %w[call yield === curry >> << to_proc instance_exec class_exec module_exec].freeze #: Array[String]

    # Calls that reach a method through a name in their arguments.
    BY_NAME = %w[send __send__ public_send try try! method public_method alias_method remove_method undef_method
      private public protected module_function private_class_method public_class_method private_constant
      public_constant].freeze #: Array[String]

    # @rbs @calls: Calls
    # @rbs @source: Source
    # @rbs @hierarchy: Hierarchy
    # @rbs @wanted: String
    # @rbs @from: String?
    # @rbs @path: String
    # @rbs @nest: Array[Prism::ClassNode | Prism::ModuleNode]
    # @rbs @members: Array[Member]
    # @rbs @others: Array[Prism::Node]
    # @rbs @moved: Array[Member]
    # @rbs @markers: Array[Prism::CallNode]
    # @rbs @pieces: Array[Piece]
    # @rbs @new_lines: Hash[Integer, Integer]
    # @rbs @added_lines: Array[Integer]
    # @rbs @require_line: Integer
    # @rbs @require_first: Integer
    # @rbs @require_size: Integer
    # @rbs @defs: Hash[String, Array[[String, Prism::DefNode]]]
    # @rbs @by_place: Hash[[String, Integer, String], Array[Calls::Call]]

    attr_reader :owner #: String
    attr_reader :file #: String
    attr_reader :edits #: Array[Rename::Edit]
    attr_reader :blockers #: Array[Rename::Blocker]
    attr_reader :assumptions #: Array[Rename::Assumption]
    attr_reader :created #: Hash[String, String]

    # @rbs calls: Calls
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs owner: String
    # @rbs file: String
    # @rbs members: String
    # @rbs from: String?
    def initialize(calls, source, hierarchy, owner:, file:, members:, from: nil) #: void
      @calls = calls
      @source = source
      @hierarchy = hierarchy
      @owner = "::" + owner.delete_prefix("::")
      @file = file.delete_prefix("./")
      @wanted = members
      @from = from&.delete_prefix("./")
      @path = ""
      @nest = []
      @members = []
      @others = []
      @moved = []
      @markers = []
      @pieces = []
      @new_lines = {}
      @added_lines = []
      @require_line = 0
      @require_first = 0
      @require_size = 0
      @defs = {}
      @by_place = {}
      @edits = []
      @blockers = []
      @assumptions = []
      @created = {}
      plan
      @blockers = @blockers.uniq
    end

    def ok? #: bool
      blockers.empty?
    end

    # The names of the members that move, in the order of the body.
    def moved #: Array[String]
      @moved.flat_map(&:names)
    end

    # Writes the edits and the new file, and gives back each changed file's
    # text before; the new file has none.
    def write #: Hash[String, String?]
      full = File.join(@source.root, @path)
      text = File.binread(full)
      before = { @path => text } #: Hash[String, String?]
      out = text.dup
      edits.sort_by { [-_1.from, -_1.to] }.each { |e| out[e.from...e.to] = e.text.b }
      File.binwrite(full, out)
      created.each do |file, body|
        before[file] = nil
        FileUtils.mkdir_p(File.dirname(File.join(@source.root, file)))
        File.binwrite(File.join(@source.root, file), body)
      end
      before
    end

    # @rbs before: Hash[String, String?]
    def put_back(before) #: void
      before.each do |file, text|
        full = File.join(@source.root, file)
        if text
          File.binwrite(full, text)
        else
          FileUtils.rm_f(full)
          Dir.rmdir(File.dirname(full)) if Dir.empty?(File.dirname(full))
        end
      end
    end

    # Every call and diagnostic after the write against the one before, each
    # at the line its text went to. Only the lines the split wrote itself, the
    # `require_relative`, the openings, and the sections of the new file, may
    # hold new calls.
    # @rbs after: Calls
    def differences(after) #: Array[[String, Integer, Integer]]
      a = counts(@calls) { |path, line| place(path, line) }
      b = counts(after) { |path, line| [path, line] unless path == @file && @added_lines.include?(line) || path == @path && line == @require_line }
      (a.keys | b.keys).filter_map { |k| [k, a[k].to_i, b[k].to_i] unless a[k] == b[k] }
    end

    private

    # @rbs calls: Calls
    # @rbs &place: (String, Integer) -> [String, Integer]?
    def counts(calls, &place) #: Hash[String, Integer]
      list = calls.each_call.filter_map do |c|
        at = place.call(c.path, c.line) or next
        [*at, c.column, c.kind, c.name, c.receiver_type, c.data["return_type"], c.decls.sort].to_s
      end
      list += calls.diagnostics.filter_map do |path, d|
        at = place.call(path, d.dig("start", "line").to_i) or next
        next if path == @path && elsewhere?(d)
        [*at, d["code"], d["message"]].to_s
      end
      list += calls.untyped_paths
      list.map { calls.normalize_type_vars(_1) }.tally
    end

    # Steep asks each body for every method the class's one declaration has, so
    # a body reports the ones another body defines.
    # @rbs diagnostic: Hash[String, untyped]
    def elsewhere?(diagnostic) #: bool
      diagnostic["code"] == "Ruby::MethodDefinitionMissing" && moved.any? { diagnostic["message"].to_s.include?("`#{@owner}#{_1}`") }
    end

    # Where a line of the project is after the write.
    # @rbs path: String
    # @rbs line: Integer
    def place(path, line) #: [String, Integer]
      return [path, line] unless path == @path
      moved = @new_lines[line]
      return [@file, moved] if moved
      gone = @pieces.sum { _1.line.begin < line ? _1.line.size : 0 }
      [path, line - gone + (line - gone >= @require_first ? @require_size : 0)]
    end

    def plan #: void
      return unless destination? && find_body && choose && movable? && loads?
      cut
      build
      require_file
      assume
    end

    def destination? #: bool
      return no("", 0, "#{@file} is not a path of a Ruby file under the project", "name it like lib/shop/item_totals.rb") unless @file.match?(%r{\A[^/~].*\.rb\z}) && !@file.split("/").include?("..")
      return no(@file, 0, "#{@file} already exists", "choose another file") if File.exist?(File.join(@source.root, @file))
      # Zeitwerk loads a file for the constant its path names, and this file
      # names none of its own.
      loaders = @source.ruby_paths.select { autoloads?(_1) }
      loader = loaders.find { |path| !path.include?("/") || path.start_with?("config/") || path.split("/").first == @file.split("/").first }
      if loader || File.exist?(File.join(@source.root, "config", "application.rb"))
        return no(loader.to_s, 0, "an autoloader reads the project's files by the constants they name, and #{@file} would hold none of its own", "extract a module or a class instead")
      end
      # One of another folder, such as a test of autoloading, loads its own.
      loaders.first(1).each do |path|
        @assumptions << Rename::Assumption.new(path: path, line: 0, reason: "a Zeitwerk loader here does not read #{@file}")
      end
      true
    end

    # @rbs path: String
    def autoloads?(path) #: bool
      return false unless @source.text(path).include?("Zeitwerk")
      found = false
      each_node(@source.tree(path).value) { |node| found ||= node.is_a?(Prism::ConstantReadNode) && node.name == :Zeitwerk }
      found
    end

    # The one body of the class that holds every member as its own statement.
    def find_body #: bool
      bodies = [] #: Array[[String, Array[Prism::ClassNode | Prism::ModuleNode]]]
      @source.ruby_paths.each do |path|
        next unless @source.text(path).include?(@owner.split("::").last.to_s) && (@from || path) == path
        nests(path) { |nest| bodies << [path, nest] }
      end
      return no("", 0, "#{@from ? "#{@from} does not open" : "no Ruby file of the project opens"} #{short(@owner)} at its top level") if bodies.empty?
      found = bodies.select do |_, nest|
        read_body(nest)
        pick
      end
      if found.size != 1
        bodies.max_by(1) { |_, nest| nest.last.location.length }.each { |path, nest| @path = path; read_body(nest) }
        missing = @wanted.split(",").reject { select_members(_1) }
        reason = found.empty? ? "no one body of #{short(@owner)} holds #{missing.empty? ? @wanted : missing.join(', ')}" : "#{found.size} bodies of #{short(@owner)} hold #{@wanted}"
        fix = found.empty? ? "name members as name, .name for a class method, Name for a constant, or first..last" : "say which with --in FILE"
        return no(@path, @nest.last&.location&.start_line || 0, reason, fix)
      end
      @path, nest = found.fetch(0)
      read_body(nest)
      return no(@path, 0, "the type checker does not read #{@path}") if !@calls.ruby_paths.include?(@path) || @calls.untyped_paths.include?(@path)
      return no(@path, 0, "#{@path} does not parse") unless @source.tree(@path).success?
      type = @hierarchy.env.class_decls[RBS::TypeName.parse(@owner)]
      return no(@path, 0, "#{short(@owner)} takes type parameters, which each opening must name again", "split by hand") if type && !type.type_params.empty?
      true
    end

    # @rbs path: String
    # @rbs &block: (Array[Prism::ClassNode | Prism::ModuleNode]) -> void
    def nests(path, &block) #: void
      seek = lambda do |statements, nest, name|
        statements.each do |node|
          next unless node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
          written = node.constant_path.slice
          full = written.start_with?("::") ? written : "#{name}::#{written}"
          here = nest + [node]
          block.call(here) if full == @owner
          seek.call(statements_of(node), here, full) if @owner.start_with?("#{full}::")
        end
      end #: ^(Array[Prism::Node], Array[Prism::ClassNode | Prism::ModuleNode], String) -> void
      seek.call(@source.tree(path).value.statements.body, [], "")
    end

    # @rbs node: Prism::ClassNode | Prism::ModuleNode
    def statements_of(node) #: Array[Prism::Node]
      body = node.body
      body.is_a?(Prism::StatementsNode) ? body.body : []
    end

    # The members of a body, with the section each is in.
    # @rbs nest: Array[Prism::ClassNode | Prism::ModuleNode]
    def read_body(nest) #: void
      @nest = nest
      @members = []
      @others = []
      section = :public
      statements_of(nest.fetch(-1)).each do |node|
        if section?(node)
          section = node.is_a?(Prism::CallNode) ? node.name : section
          @others << node
        elsif (names = names_of(node))
          instance = names.any? { _1.start_with?("#") } && !(node.is_a?(Prism::CallNode) && SECTIONS.include?(node.name))
          # Ruby also installs a singleton copy at this point. Both names
          # must participate in collision and load-time checks.
          if section == :module_function && node.is_a?(Prism::DefNode) && node.receiver.nil?
            names = ["##{node.name}", ".#{node.name}"]
          end
          @members << Member.new(statement: node, names: names, visibility: instance ? section : nil)
        else
          @others << node
        end
      end
    end

    # `private` on a line of its own.
    # @rbs node: Prism::Node
    def section?(node) #: bool
      node.is_a?(Prism::CallNode) && node.receiver.nil? && node.arguments.nil? && node.block.nil? &&
        (SECTIONS.include?(node.name) || node.name == :module_function)
    end

    # What a statement defines: `#name`, `.name`, or `::Name`. Nil for one
    # that defines nothing this can move.
    # @rbs node: Prism::Node
    def names_of(node) #: Array[String]?
      case node
      when Prism::DefNode
        return ["##{node.name}"] if node.receiver.nil?
        node.receiver.is_a?(Prism::SelfNode) ? [".#{node.name}"] : nil
      when Prism::ConstantWriteNode then ["::#{node.name}"]
      when Prism::ClassNode, Prism::ModuleNode
        node.constant_path.is_a?(Prism::ConstantReadNode) ? ["::#{node.constant_path.slice}"] : nil
      when Prism::CallNode
        return unless node.receiver.nil? && node.block.nil?
        given = node.arguments&.arguments || []
        if ATTRIBUTES.include?(node.name)
          names = literals(given) or return
          return names.flat_map { |n| node.name == :attr_reader ? ["##{n}"] : node.name == :attr_writer ? ["##{n}="] : ["##{n}", "##{n}="] }
        end
        inner = given.first
        names_of(inner) if given.size == 1 && inner.is_a?(Prism::DefNode) && MARKERS.key?(node.name)
      end
    end

    # @rbs nodes: Array[Prism::Node]
    def literals(nodes) #: Array[String]?
      return if nodes.empty?
      flat = nodes.flat_map { _1.is_a?(Prism::ArrayNode) ? _1.elements : [_1] }
      names = flat.map { |n| n.is_a?(Prism::SymbolNode) || n.is_a?(Prism::StringNode) ? n.unescaped : (return) }
      names.empty? ? nil : names
    end

    # @rbs name: String
    def select_members(name) #: Array[Member]?
      if (range = name.match(/\A(.+?)\.\.(.+)\z/))
        first = member(range[1].to_s)
        last = member(range[2].to_s)
        return unless first && last
        from = @members.index(first) || 0
        to = @members.index(last) || 0
        from <= to ? @members[from..to] : nil
      else
        found = member(name)
        if found && (opening = data_opening(found))
          return [found, opening]
        end
        found && [found]
      end
    end

    # Only pair consecutive statements. Moving a class body that runs code
    # could reorder that code with the rest of the enclosing module.
    # @rbs member: Member
    def data_opening(member) #: Member?
      write = member.statement
      return unless write.is_a?(Prism::ConstantWriteNode)
      call = write.value
      return unless call.is_a?(Prism::CallNode) && call.name == :define && !call.block &&
        %w[Data ::Data].include?(call.receiver&.slice) &&
        call.arguments&.arguments&.all? { _1.is_a?(Prism::SymbolNode) }
      body = statements_of(@nest.fetch(-1))
      index = body.index(write) or return
      node = body[index + 1]
      return unless node.is_a?(Prism::ClassNode) && !node.superclass &&
        node.constant_path.is_a?(Prism::ConstantReadNode) && node.constant_path.name == write.name
      return if node.body && !node.body.is_a?(Prism::StatementsNode)
      return unless statements_of(node).all? { _1.is_a?(Prism::DefNode) && _1.receiver.nil? }
      @members.find { _1.statement.equal?(node) }
    end

    # @rbs name: String
    def member(name) #: Member?
      full = case name
             when /\A[#.]/ then [name]
             when /\Aself\./ then [name.delete_prefix("self")]
             when /\A[A-Z]\w*\z/ then ["::#{name}", "##{name}"]
             else ["##{name}", ".#{name}"]
             end
      full.each { |n| (found = @members.find { _1.names.include?(n) }) && (return found) }
      nil
    end

    def pick #: Array[Member]?
      chosen = @wanted.split(",").map { select_members(_1.strip) || (return) }.flatten(1)
      chosen.empty? ? nil : @members.select { chosen.include?(_1) }
    end

    # The members and the markers that go with them.
    def choose #: bool
      @moved = pick || []
      first = @moved.first&.statement&.location&.start_offset.to_i
      last = @moved.last&.statement&.location&.end_offset.to_i
      ranged = @wanted.include?("..")
      @others.each do |node|
        next if section?(node)
        kind = node.is_a?(Prism::CallNode) && node.receiver.nil? ? MARKERS[node.name] : nil
        if kind && node.is_a?(Prism::CallNode)
          names = literals(node.arguments&.arguments || [])&.map { "#{kind}#{_1}" }
          next unless names && names.intersect?(moved)
          left = names - moved
          return no(@path, node.location.start_line, "#{node.slice.lines.first.to_s.strip} names #{left.join(', ')} too, which stays", "write one #{node.name} for each side, or move them together") unless left.empty?
          @markers << node
        elsif ranged && node.location.start_offset.between?(first, last) && @wanted.split(",").one?
          return no(@path, node.location.start_line, "the range holds `#{node.slice.lines.first.to_s.strip}`, which only runs while the class loads", "name the members on each side of it")
        end
      end
      true
    end

    # A parallel assignment has a target for each name, not a write node.
    # Conditional assignments can also depend on which definition ran first.
    # @rbs node: Prism::Node
    def written_constant(node) #: Symbol?
      case node
      when Prism::ConstantWriteNode, Prism::ConstantAndWriteNode, Prism::ConstantOrWriteNode,
           Prism::ConstantOperatorWriteNode, Prism::ConstantTargetNode, Prism::ConstantPathTargetNode
        node.name
      when Prism::ConstantPathWriteNode, Prism::ConstantPathAndWriteNode, Prism::ConstantPathOrWriteNode,
           Prism::ConstantPathOperatorWriteNode
        node.target.name
      end
    end

    # Whether each moved member means the same in the new file.
    def movable? #: bool
      top = @source.tree(@path).value.statements.body
      using = top.find { _1.is_a?(Prism::CallNode) && _1.name == :using }
      return no(@path, using.location.start_line, "`using` holds for this file alone", "split by hand") if using
      shared = @source.tree(@path).magic_comments.find { _1.key == "shareable_constant_value" }
      return no(@path, shared.key_loc.start_line, "shareable_constant_value holds for a part of this file", "split by hand") if shared
      counted = definitions
      if (section = @others.find { _1.is_a?(Prism::CallNode) && _1.name == :module_function && _1.arguments.nil? })
        # A second call to a project override could repeat arbitrary work.
        custom = %w[module_function public protected private method_added singleton_method_added].any? do |name|
          counted.key?(".#{name}") || counted.key?("##{name}")
        end
        plain = !custom && @nest.last.is_a?(Prism::ModuleNode) && @others.all? { section?(_1) } &&
          @members.all? do |member|
            node = member.statement
            node.is_a?(Prism::DefNode) && node.receiver.nil?
          end
        return no(@path, section.location.start_line, "module_function on its own line changes the defs below it", "name the methods: module_function :a, :b") unless plain
      end
      # A later Data = Struct would change the receiver when the new
      # file loads, even if the signature still says ::Data.
      @moved.each do |member|
        write = member.statement
        next unless write.is_a?(Prism::ConstantWriteNode) && @moved.any? { |other| other.statement.is_a?(Prism::ClassNode) && other.names == member.names }
        opening = data_opening(member)
        unless opening && @moved.include?(opening) && counted.fetch("::#{write.name}", []).size == 2
          return no(@path, write.location.start_line, "#{write.name} has definitions that cannot move as a pair", "keep them together here")
        end
        each_node(@nest.fetch(0)) do |node|
          if written_constant(node) == :Data ||
              ((node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)) && node.constant_path.slice.split("::").last == "Data") ||
              (node.is_a?(Prism::CallNode) && %i[const_set remove_const autoload].include?(node.name))
            return no(@path, node.location.start_line, "Data may name a different constant after the split", "keep #{write.name} here")
          end
        end
      end
      locals = @nest.last&.locals.to_a
      statements = @moved.map(&:statement) + @markers
      statements.each do |statement|
        line = statement.location.start_line
        name = (@moved.find { _1.statement.equal?(statement) }&.names || []).first.to_s
        each_node(statement) do |node|
          at = node.location.start_line
          case node
          when Prism::SourceFileNode, Prism::SourceLineNode
            return no(@path, at, "#{node.slice} in #{shown(name)} would name another place", "keep it in this file")
          when Prism::CallNode
            return no(@path, at, "#{node.name} in #{shown(name)} reads its own place", "keep it in this file") if node.receiver.nil? && PLACED.include?(node.name.to_s)
          when Prism::ConstantReadNode
            return no(@path, at, "DATA in #{shown(name)} is the end of this file", "keep it in this file") if node.name == :DATA && @source.tree(@path).data_loc
          when Prism::LocalVariableReadNode
            return no(@path, at, "#{shown(name)} reads #{node.name}, a local of the class body", "keep them together") if !statement.is_a?(Prism::DefNode) && locals.include?(node.name)
          end
        end
        return no(@path, line, "#{shown(name)} shares a line with other code", "put it on lines of its own") unless alone?(statement)
      end
      moved.each do |name|
        line = @moved.find { _1.names.include?(name) }&.statement&.location&.start_line || 0
        return no(@path, line, "Ruby calls #{shown(name)} by itself while classes load", "keep it in this file") if HOOKS.include?(name.sub(/\A(#|\.|::)/, ""))
        places = counted[name] || []
        # A class opened again is one class, not a second definition.
        next if @moved.any? { |m| m.names.include?(name) && (m.statement.is_a?(Prism::ClassNode) || m.statement.is_a?(Prism::ModuleNode)) }
        # The last definition wins, so a second one could win or lose now.
        return no(@path, line, "#{short(@owner)} defines #{shown(name)} #{places.size} times (#{places.map { |p, l| "#{p}:#{l}" }.join(', ')}), and the split changes their order", "leave one definition") if places.size > 1
      end
      true
    end

    # Where the project defines each name in the class, wherever it opens it.
    def definitions #: Hash[String, Array[[String, Integer]]]
      found = Hash.new { |h, k| h[k] = [] } #: Hash[String, Array[[String, Integer]]]
      simple = @owner.split("::").last.to_s
      @source.ruby_paths.each do |path|
        next unless @source.text(path).include?(simple)
        @source.each_visit(path) do |visit|
          node = visit.node
          names = case node
                  when Prism::ConstantPathWriteNode
                    node.target.parent&.slice.to_s.end_with?(simple) ? ["::#{node.target.name}"] : nil
                  when Prism::AliasMethodNode
                    node.new_name.is_a?(Prism::SymbolNode) ? ["##{node.new_name.unescaped}"] : nil
                  when Prism::CallNode
                    if node.name == :alias_method || node.name == :define_method
                      first = literals((node.arguments&.arguments || []).take(1))
                      first && ["##{first.first}"]
                    elsif ATTRIBUTES.include?(node.name)
                      names_of(node)
                    end
                  else names_of(node)
                  end
          next unless names
          if node.is_a?(Prism::ConstantPathWriteNode)
            names.each { found[_1] << [path, node.location.start_line] }
            next
          end
          next unless visit.owner == @owner && visit.scopes.empty?
          names = names.map { _1.sub(/\A#/, ".") } if visit.singleton
          names.each { found[_1] << [path, node.location.start_line] }
        end
      end
      found
    end

    # Follows the code that runs before the new file is read: the statements
    # of the outermost class or module that stay, and every method they
    # reach. The type checker says what each call reaches; a call it cannot
    # say that of reaches any method of the name.
    def loads? #: bool
      index_code
      gone = moved
      constants = gone.filter_map { _1.delete_prefix("::") if _1.start_with?("::") }
      targets = gone.filter_map { _1.start_with?("::") ? nil : "#{@owner}#{_1}" }
      methods = gone.filter_map { _1.start_with?("::") ? nil : _1.sub(/\A[#.]/, "") }
      skip = {} #: Hash[Prism::Node, bool]
      skip.compare_by_identity
      (@moved.map(&:statement) + @markers).each { skip[_1] = true }
      work = [[@path, @nest.fetch(0), nil]] #: Array[[String, Prism::Node, String?]]
      seen = {} #: Hash[String, bool]
      by_name = @defs.keys.group_by { _1[/[^#.]+\z/].to_s }
      until work.empty?
        path, root, through = work.shift || break
        nodes = [] #: Array[Prism::Node]
        lambdas = [] #: Array[Prism::Node]
        read_now(root, skip, nodes, lambdas)
        nodes.concat(lambdas) if nodes.any? { runs_lambda?(_1) }
        nodes.each do |node|
          at = node.location.start_line
          why = through ? "#{through}, which runs while the class loads," : "code that runs while the class loads"
          if !constants.empty? && (assigned = written_constant(node)) && constants.include?(assigned.to_s)
            return no(path, at, "#{why} assigns #{assigned}", "keep the assignments in their original order")
          end
          case node
          when Prism::SuperNode, Prism::ForwardingSuperNode
            next unless root.is_a?(Prism::DefNode)
            said = decls_at(path, node, root.name.to_s)
            hit = said ? said.any? { targets.include?(_1) } : methods.include?(root.name.to_s)
            return no(path, at, "#{why} calls #{root.name} through super", "keep #{root.name} here") if hit
            (said || by_name[root.name.to_s].to_a).each { |key| reach(key, node, path, seen, work, exact: !said.nil?) }
          when Prism::ConstantReadNode, Prism::ConstantPathNode
            if constants.include?(node.name.to_s)
              return no(path, at, "#{why} reads #{node.slice}", "move what reads it too, or keep #{node.slice} here")
            end
          when Prism::ClassNode, Prism::ModuleNode
            if constants.include?(node.constant_path.slice.split("::").last)
              return no(path, at, "#{why} opens #{node.constant_path.slice} again", "move that too, or keep #{node.constant_path.slice} here")
            end
          when Prism::AliasMethodNode
            name = node.old_name
            return no(path, at, "`#{node.slice}` runs while the class loads and needs #{name.slice}", "keep them together") if name.is_a?(Prism::SymbolNode) && methods.include?(name.unescaped)
          when Prism::BlockArgumentNode
            name = node.expression
            return no(path, at, "#{why} calls #{name.unescaped} through #{node.slice}", "keep #{name.unescaped} here") if name.is_a?(Prism::SymbolNode) && methods.include?(name.unescaped)
          when Prism::CallNode
            name = node.name.to_s
            if name.match?(/\A(require|require_relative|load|autoload)\z/) && node.receiver.nil?
              return no(path, at, "#{why} loads a file, which may need what moves", "load it at the top of the file")
            end
            decls = decls_at(path, node, name)
            if BY_NAME.include?(name) || ASKS.include?(name)
              given = node.arguments&.arguments || []
              first = SECTIONS.include?(node.name) || name.match?(/_class_method|_constant|module_function/) ? given : (name == "alias_method" ? given.last(1) : given.first(1))
              # `private def total` and `private attr_reader :total` hold what they name.
              first = first.reject { _1.is_a?(Prism::DefNode) || (_1.is_a?(Prism::CallNode) && ATTRIBUTES.include?(_1.name)) }
              names = literals(first)
              return no(path, at, "#{why} calls #{name} with a name the text does not say", "write the name out") if names.nil? && !first.empty?
              hit = names&.find { methods.include?(_1) || constants.include?(_1) }
              return no(path, at, "#{why} names #{hit} in #{name}", "keep #{hit} here") if hit
            elsif LISTS.include?(name) && (decls.nil? || decls.any? { _1.match?(/\A::(Module|Object|Kernel|Class)[#.]/) })
              return no(path, at, "#{why} asks which members there are, with #{name}", "keep the members here")
            end
            if decls
              hit = decls.flat_map { |decl| reach(decl, node, path, seen, work) }.find { targets.include?(_1) }
              return no(path, at, "#{why} calls #{shown(hit.delete_prefix(@owner))}", "keep it here, or move what calls it") if hit
            else
              return no(path, at, "#{why} calls #{name}, and the type checker does not say on what", "give the receiver a type, or keep it here") if methods.include?(name == "new" ? "initialize" : name) || methods.include?(name)
              names = name == "new" ? by_name["new"].to_a + by_name["initialize"].to_a : by_name[name].to_a
              names.each { |key| reach(key, node, path, seen, work) }
            end
          end
        end
      end
      # An object made while the class loads may be asked these by Ruby's own
      # methods, such as a sort or an interpolation, with no call to read.
      if (own = methods.find { IMPLICIT.include?(_1) }) && seen["=#{@owner}#initialize"]
        return no(@path, 0, "an object of #{short(@owner)} is made while the class loads, and Ruby may call its #{own} by itself", "keep #{own} here")
      end
      true
    end

    # The methods a call may run: the declaration's, and those of the classes
    # that override it.
    # @rbs decl: String
    # @rbs node: Prism::Node
    # @rbs path: String
    # @rbs seen: Hash[String, bool]
    # @rbs work: Array[[String, Prism::Node, String?]]
    # @rbs exact: bool
    def reach(decl, node, path, seen, work, exact: false) #: Array[String]
      names = [decl]
      if node.is_a?(Prism::CallNode) && node.name == :new
        built = @by_place[[path, node.location.start_line, "new"]].to_a.filter_map { _1.receiver_type.to_s[/\Asingleton\((::[\w:]+)\)\z/, 1] }
        names.concat(built.map { "#{_1}#initialize" })
        names << decl.sub(/\.new\z/, "#initialize")
        # `Order.new` makes an Order, and no object of a class below it.
        exact ||= node.receiver.is_a?(Prism::ConstantReadNode) || node.receiver.is_a?(Prism::ConstantPathNode)
      end
      names.flat_map do |name|
        next [name] if seen[name]
        seen[name] = true unless exact
        next [name] unless name.match?(/\A::[\w:]+[#.]/)
        target = Target.parse(name)
        # A library's method, such as Object#initialize, is overridden all
        # over a project; the type checker named the declaration it reaches.
        family = @defs.key?(name) && !exact ? family_of(target) : [name]
        family.each do |each|
          next if seen["=#{each}"]
          seen["=#{each}"] = true
          @defs[each]&.each { |file, definition| work << [file, definition, each.delete_prefix("::")] }
        end
      end
    end

    # @rbs target: Target
    def family_of(target) #: Array[String]
      @hierarchy.family(target)
    rescue RBS::BaseError, StandardError
      [target.to_s]
    end

    # The defs that may be there while the class loads. A test or a script of
    # another folder loads the library and not the other way round, so what
    # one patches into Object is no part of this.
    def index_code #: void
      @defs = {}
      folder = @path[%r{\A[^/]+/}].to_s
      @source.ruby_paths.each do |path|
        next unless path.start_with?(folder)
        @source.each_visit(path) do |visit|
          node = visit.node
          next unless node.is_a?(Prism::DefNode)
          (@defs["#{visit.owner}#{node.receiver || visit.singleton ? '.' : '#'}#{node.name}"] ||= []) << [path, node]
        end
      end
      @by_place = @calls.each_call.group_by { [_1.path, _1.line, _1.name] }
    end

    # The declarations the type checker gives a call, or nil where it gives
    # none for one of the calls of the name on the line.
    # @rbs path: String
    # @rbs node: Prism::Node
    # @rbs name: String
    def decls_at(path, node, name) #: Array[String]?
      found = @by_place[[path, node.location.start_line, name]] or return
      return if found.any? { _1.kind != "typed" || _1.decls.empty? }
      found.flat_map(&:decls).uniq
    end

    # The nodes that run when `root` does. A def in it runs only when called,
    # and a lambda only when something runs it.
    # @rbs root: Prism::Node
    # @rbs skip: Hash[Prism::Node, bool]
    # @rbs nodes: Array[Prism::Node]
    # @rbs lambdas: Array[Prism::Node]
    def read_now(root, skip, nodes, lambdas) #: void
      stack = root.compact_child_nodes.reverse.map { [_1, false] } #: Array[[Prism::Node, bool]]
      until stack.empty?
        node, later = stack.pop || break
        next if skip.key?(node) || node.is_a?(Prism::DefNode)
        (later ? lambdas : nodes) << node
        # The name a class or a module is opened by is written, not read.
        children = node.compact_child_nodes
        children = children.reject { _1.equal?(node.constant_path) } if node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
        later ||= node.is_a?(Prism::LambdaNode) || (node.is_a?(Prism::CallNode) && node.receiver.nil? && %i[lambda proc].include?(node.name) && !node.block.nil?)
        children.reverse_each { stack << [_1, later] }
      end
    end

    # @rbs node: Prism::Node
    def runs_lambda?(node) #: bool
      case node
      when Prism::BlockArgumentNode then !node.expression.nil? && !node.expression.is_a?(Prism::SymbolNode)
      when Prism::YieldNode then false
      when Prism::CallNode then RUNS.include?(node.name.to_s) && !(node.name == :<< && !node.receiver.is_a?(Prism::LambdaNode))
      else false
      end
    end

    # @rbs node: Prism::Node
    # @rbs &block: (Prism::Node) -> void
    def each_node(node, &block) #: void
      stack = [node] #: Array[Prism::Node]
      while (n = stack.pop)
        block.call(n)
        stack.concat(n.compact_child_nodes)
      end
    end

    # The byte after a statement, with the bodies of its heredocs, which lie
    # below the statement's own last line.
    # @rbs node: Prism::Node
    def end_of(node) #: Integer
      stop = node.location.end_offset
      each_node(node) do |n|
        next unless n.is_a?(Prism::StringNode) || n.is_a?(Prism::InterpolatedStringNode) || n.is_a?(Prism::XStringNode) || n.is_a?(Prism::InterpolatedXStringNode)
        closing = n.closing_loc
        # The closing of a heredoc holds its newline.
        stop = [stop, closing.end_offset - (closing.slice.end_with?("\n") ? 1 : 0)].max if closing && n.opening_loc&.slice&.start_with?("<<")
      end
      stop
    end

    # Whether a statement has its lines for itself, but for a comment.
    # @rbs node: Prism::Node
    def alone?(node) #: bool
      from = line_start(node.location.start_offset)
      stop = end_of(node)
      text.byteslice(from, node.location.start_offset - from).to_s.strip.empty? &&
        text.byteslice(stop, line_end(stop) - stop).to_s.match?(/\A\s*(#.*)?\s*\z/n)
    end

    # The whole lines of each member, with the comments right above it.
    def cut #: void
      statements = @moved.map { [_1.statement, _1.visibility] } + @markers.map { [_1, nil] } #: Array[[Prism::Node, Symbol?]]
      @pieces = statements.sort_by { _1[0].location.start_offset }.map do |node, visibility|
        from = line_start(node.location.start_offset)
        from = line_start(from - 1) while from.positive? && text.byteslice(line_start(from - 1), from - line_start(from - 1)).to_s.strip.start_with?("#")
        to = line_end(end_of(node))
        first = text.byteslice(0, from).to_s.count("\n") + 1
        Piece.new(from: from, to: to, line: first...(first + text.byteslice(from, to - from).to_s.count("\n")), visibility: visibility)
      end
    end

    # The new file: the magic comments, the nesting, and the pieces under
    # the sections they were in.
    def build #: void
      out = magic.dup
      out << "\n" unless out.empty?
      out << "# Additional definitions for #{short(@owner)}.\n".b
      @nest.each do |node|
        out << indent(node) << (node.is_a?(Prism::ClassNode) ? "class " : "module ") << node.constant_path.slice.b << "\n"
      end
      line = out.count("\n")
      @added_lines = (1..line).to_a
      section = :public
      last = nil #: Piece?
      @pieces.each do |piece|
        wanted = piece.visibility
        if wanted && wanted != section
          pad = " " * (text.byteslice(piece.from, piece.to - piece.from).to_s[/\A */].to_s.size)
          lines = "#{"\n" if last}#{pad}#{wanted}\n\n"
          out << lines
          @added_lines << (last ? line + 2 : line + 1)
          line += lines.count("\n")
          section = wanted
        elsif last && last.to != piece.from
          out << "\n"
          line += 1
        end
        piece.line.each_with_index { |at, i| @new_lines[at] = line + i + 1 }
        out << text.byteslice(piece.from, piece.to - piece.from).to_s
        line += piece.line.size
        last = piece
      end
      @nest.reverse_each { out << indent(_1) << "end\n" }
      @created[@file] = out
      cut_edits
    end

    # Takes the pieces out. Pieces with nothing but blank lines between them
    # leave as one, and one blank line stays where there were two.
    def cut_edits #: void
      runs = [] #: Array[Piece]
      @pieces.each do |piece|
        last = runs.last
        if last && text.byteslice(last.to, piece.from - last.to).to_s.strip.empty?
          runs[-1] = last.with(to: piece.to, line: last.line.begin...piece.line.end)
        else
          runs << piece
        end
      end
      opening = @nest.fetch(-1).constant_path.location.start_line
      @pieces = runs.map do |run|
        blank = run.from >= 2 && text.byteslice(run.from - 2, 2) == "\n\n"
        after = line_end(run.to)
        following = text.byteslice(run.to, after - run.to).to_s
        if following == "\n" && (blank || run.line.begin == opening + 1)
          run.with(to: after, line: run.line.begin...(run.line.end + 1))
        elsif blank && following.strip == "end"
          run.with(from: run.from - 1, line: (run.line.begin - 1)...run.line.end)
        else
          run
        end
      end
      @pieces.each { |p| @edits << Rename::Edit.new(path: @path, from: p.from, to: p.to, text: "", why: "member") }
    end

    # The original file loads the new one right after its class is complete.
    def require_file #: void
      from = File.dirname(@path).split("/") - ["."]
      to = @file.delete_suffix(".rb").split("/")
      while from.first && from.first == to.first && to.size > 1
        from.shift
        to.shift
      end
      name = (from.map { ".." } + to).join("/")
      outer = @nest.fetch(0)
      at = line_end(end_of(outer))
      following = text.byteslice(at, line_end(at) - at).to_s
      # A previous split left a separator before the first require.
      # Insert inside that group, keeping the newest file first.
      if !following.empty? && following.strip.empty? && text.byteslice(at + following.bytesize, "require_relative ".bytesize) == "require_relative "
        at += following.bytesize
        following = text.byteslice(at, line_end(at) - at).to_s
      end
      ending = text.byteslice(at - 1, 1) == "\n" ? "" : "\n"
      gap = following.start_with?("require_relative ") ? "" : "\n"
      gap_after = following.empty? || following.strip.empty? || following.start_with?("require_relative ") ? "" : "\n"
      line = text.byteslice(0, at).to_s.count("\n") + ending.size - @pieces.sum { _1.line.size }
      @require_line = line + gap.size + 1
      @require_first = line + 1
      @require_size = gap.size + 1 + gap_after.size
      @edits << Rename::Edit.new(path: @path, from: at, to: at, text: "#{ending}#{gap}require_relative #{name.inspect}\n#{gap_after}", why: "require")
    end

    def assume #: void
      found = nil #: [String, Integer]?
      @source.ruby_paths.each do |path|
        next unless @source.text(path).match?(/\b(require|require_relative|load)\b/)
        @source.each_visit(path) do |visit|
          node = visit.node
          next unless node.is_a?(Prism::CallNode) && %i[require require_relative load].include?(node.name)
          given = node.arguments&.arguments&.first
          found ||= [path, node.location.start_line] if given && !given.is_a?(Prism::StringNode)
        end
      end
      return unless found
      @assumptions << Rename::Assumption.new(path: found[0], line: found[1], reason: "a file is loaded here by a computed name; #{@file} must not be loaded before #{@path}")
    end

    def magic #: String
      lines = text.lines.take_while { _1.start_with?("#") }
      lines.grep(/\A#\s*(-\*-.*-\*-|(frozen[_-]string[_-]literal|rbs_inline|(en)?coding|warn_indent|typed)\s*:.*)$/n).join
    end

    # @rbs node: Prism::Node
    def indent(node) #: String
      " " * node.location.start_column
    end

    def text #: String
      @source.text(@path)
    end

    # @rbs offset: Integer
    def line_start(offset) #: Integer
      offset.zero? ? 0 : (text.byterindex("\n", offset - 1) || -1) + 1
    end

    # @rbs offset: Integer
    def line_end(offset) #: Integer
      newline = text.byteindex("\n", offset)
      newline ? newline + 1 : text.bytesize
    end

    # @rbs name: String
    def shown(name) #: String
      name.start_with?("::") ? name.delete_prefix("::") : name.delete_prefix("#")
    end

    # @rbs name: String
    def short(name) #: String
      name.delete_prefix("::")
    end

    # @rbs path: String
    # @rbs line: Integer
    # @rbs reason: String
    # @rbs fix: String?
    def no(path, line, reason, fix = nil) #: false
      @blockers << Rename::Blocker.new(path: path, line: line, reason: reason, fix: fix)
      false
    end
  end
end
