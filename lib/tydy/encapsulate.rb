# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # An instance variable read through a private reader: `def name` goes
  # after the class body's `private`, or under a new one at its end, its RBS goes into
  # the class's signature, and each read of the variable in the class's own
  # instance methods calls the reader. Writes stay as they are, and so do
  # reads in subclasses and in other bodies of the class written elsewhere,
  # which still read the same variable. A reader name the class or a
  # subclass answers already, or a local of that name where a read is,
  # refuses it.
  class Encapsulate
    # @rbs @source: Source
    # @rbs @hierarchy: Hierarchy
    # @rbs @read: Array[String]
    # @rbs @owner: String
    # @rbs @ivar: String
    # @rbs @type: String

    attr_reader :edits #: Array[Rename::Edit]
    attr_reader :blockers #: Array[Rename::Blocker]

    # @rbs calls: Calls
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs owner: String
    # @rbs ivar: String
    def initialize(calls, source, hierarchy, owner:, ivar:) #: void
      @source = source
      @hierarchy = hierarchy
      @read = calls.ruby_paths - calls.untyped_paths
      @owner = owner.start_with?("::") ? owner : "::#{owner}"
      @ivar = ivar.start_with?("@") ? ivar : "@#{ivar}"
      @type = ""
      @edits = []
      @blockers = []
      plan
    end

    def reader #: String
      @ivar.delete_prefix("@")
    end

    def ok? #: bool
      blockers.empty?
    end

    # Check the new source independently of diagnostic visibility. A
    # declaration alone can make every read appear to be a typed call.
    # @rbs after: Calls
    def reader_defined?(after) #: bool
      target = Target.parse("#{@owner}##{reader}")
      hierarchy = Hierarchy.load(after, @source.root)
      return false unless hierarchy.declares_itself?(@owner, target) && hierarchy.private?(target, [@owner])
      path = edits.find { _1.why == "reader" }&.path
      return false unless path && after.ruby_paths.include?(path) && !after.untyped_paths.include?(path)
      source = Source.new(@source.root, after.ruby_paths)
      source.each_visit(path) do |visit|
        node = visit.node
        next unless visit.owner == @owner && !visit.singleton && visit.scopes.empty?
        return true if node.is_a?(Prism::DefNode) && !node.receiver && node.name.to_s == reader
      end
      false
    end

    # Writes the edits, and gives back each file's text before them.
    def write #: Hash[String, String]
      before = {} #: Hash[String, String]
      edits.group_by(&:path).each do |file, list|
        full = File.join(@source.root, file)
        text = File.binread(full)
        before[file] = text
        out = text.dup
        list.sort_by { [-_1.from, -_1.to] }.each { |e| out[e.from...e.to] = e.text }
        File.binwrite(full, out)
      end
      before
    end

    private

    def plan #: void
      return refuse("", 0, "#{@ivar} is not an instance variable name") unless @ivar.match?(/\A@[a-z_][A-Za-z0-9_]*\z/)
      return unless find_type && reader_free?
      if (probe = @source.private_method_probe(reader) { @hierarchy.under?(_1, @owner) })
        return refuse(probe[0], probe[1], probe[2], probe[3] || "keep the instance variable or update the availability check by hand")
      end
      bodies = [] #: Array[[String, Prism::ClassNode]]
      @read.each do |path|
        @source.each_visit(path) do |visit|
          node = visit.node
          case node
          when Prism::ClassNode
            bodies << [path, node] if qualified(visit.owner, node) == @owner
          when Prism::InstanceVariableReadNode
            read_at(path, visit) if node.name.to_s == @ivar && visit.owner == @owner && !visit.singleton
          end
        end
      end
      return unless blockers.empty?
      return refuse("", 0, "#{@owner} has no class body in a file the type checker read") if bodies.empty?
      # Steep validates each body against the whole declaration only
      # when one nonempty RBS declaration owns the implementation.
      entry = @hierarchy.env.class_decls[RBS::TypeName.parse(@owner)]
      if bodies.size > 1 && entry && entry.each_decl.count { _1.respond_to?(:members) && !_1.members.empty? } == 1
        path, node = bodies.fetch(1)
        return refuse(path, node.location.start_line, "#{@owner} has another class body that would lack the reader", "combine the class bodies before adding a private reader")
      end
      return refuse("", 0, "#{@owner} reads #{@ivar} nowhere in its own methods") if edits.empty?
      path, node = bodies.fetch(0)
      add_reader(path, node)
      add_signature
    end

    # The variable's type, from the class's RBS.
    def find_type #: bool?
      entry = @hierarchy.env.class_decls[RBS::TypeName.parse(@owner)] or return refuse("", 0, "#{@owner} is not a class in the RBS")
      types = [] #: Array[String]
      entry.each_decl do |decl|
        next unless decl.respond_to?(:members)
        decl.members.each { types << _1.type.to_s if _1.is_a?(RBS::AST::Members::InstanceVariable) && _1.name.to_s == @ivar }
      end
      return refuse("", 0, "the RBS of #{@owner} does not declare #{@ivar}", "declare `#{@ivar}: Type` in the class") unless types.size == 1
      @type = types.fetch(0)
      true
    end

    # A method of that name on the class, an ancestor, or a subclass would
    # be hidden or would hide the reader.
    def reader_free? #: bool
      return !!refuse("", 0, "#{@owner} answers #{reader} already", "rename that method first") if @hierarchy.answers?(@owner, :instance, reader)
      clash = @hierarchy.below(@owner).find { @hierarchy.declares_itself?(_1, Target.parse("#{_1}##{reader}")) }
      clash ? !!refuse("", 0, "#{clash} declares #{reader}, which would override the reader") : true
    end

    # A read in an instance method becomes a call of the reader, unless a
    # local of that name is in scope or the call would read an argument.
    # @rbs path: String
    # @rbs visit: Source::Visit
    def read_at(path, visit) #: void
      node = visit.node
      scopes = visit.scopes #: Array[Prism::Node]
      return unless scopes.first.is_a?(Prism::DefNode)
      line = node.location.start_line
      if @source.syntax_observed?(path, node)
        return refuse(path, line, "defined? observes #{@ivar} as an instance variable", "keep the instance variable or write the reader by hand")
      end
      locals = scopes.flat_map do |scope|
        case scope
        when Prism::DefNode, Prism::BlockNode, Prism::LambdaNode then scope.locals
        else []
        end
      end
      return refuse(path, line, "a local #{reader} is in scope here", "rename the local first") if locals.include?(reader.to_sym)
      text = @source.text(path)
      if (match = /\G[ \t]+(?:<<(?![ \t=])|\*\*(?![ \t=])|&(?![ \t=&.])|[-+\[:%\/](?![ \t=])|\*(?![ \t=*]))/.match(text, node.location.end_offset))
        return refuse(path, line, "#{reader}#{match[0]} would read as a call with an argument", "put spaces around the operator")
      end
      edit(path, node.location.start_offset, node.location.end_offset, reader, "read")
    end

    # Use an explicit def so the implementation is visible even when
    # the checker does not report missing definitions.
    # @rbs path: String
    # @rbs node: Prism::ClassNode
    def add_reader(path, node) #: void
      text = @source.text(path)
      statements = node.body.is_a?(Prism::StatementsNode) ? node.body.body : [] #: Array[Prism::Node]
      first = statements.first or return
      indent = " " * first.location.start_column
      typed = text.include?("rbs_inline: enabled") ? "#{indent}#: () -> #{@type}\n" : ""
      line = "#{typed}#{indent}def #{reader}\n#{indent}  #{@ivar}\n#{indent}end\n"
      fence = statements.find { _1.is_a?(Prism::CallNode) && _1.receiver.nil? && _1.name == :private && _1.arguments.nil? && _1.block.nil? }
      if fence
        stop = text.index("\n", fence.location.end_offset).to_i + 1
        edit(path, stop, stop, "\n#{line}", "reader")
      else
        stop = line_start(text, node.end_keyword_loc.start_offset)
        edit(path, stop, stop, "\n#{indent}private\n\n#{line}", "reader")
      end
    end

    # The reader goes at the end of the class's declaration in its own
    # signature file, the generated one too, which the checker reads.
    def add_signature #: void
      entry = @hierarchy.env.class_decls[RBS::TypeName.parse(@owner)] or return
      own = @hierarchy.own_files_of(@owner)
      entry.each_decl do |decl|
        loc = decl.location
        next unless loc && decl.respond_to?(:members)
        full = File.expand_path(loc.buffer.name.to_s, @source.root)
        next unless own.include?(full)
        path = full.delete_prefix(File.join(File.expand_path(@source.root), ""))
        ending = loc[:end] or next
        text = @source.text(path)
        stop = @source.offset(path, ending.start_line, 0)
        keyword = @source.offset(path, ending.start_line, ending.start_column)
        unless text.byteslice(stop, keyword - stop).to_s.strip.empty?
          @edits.clear
          return refuse(path, ending.start_line, "the RBS end for #{@owner} shares a line with another declaration",
            "put end on a line of its own")
        end
        # A trailing comment would become reader documentation. Inside
        # the last member a line starting with # can be part of a literal.
        last = decl.members.last&.location&.end_line || loc.start_line
        boundary = @source.offset(path, last + 1, 0)
        while stop > boundary
          above = line_start(text, stop - 1)
          break unless text.byteslice(above, stop - above).to_s.lstrip.start_with?("#")
          stop = above
        end
        indent = decl.members.first&.location&.start_column || loc.start_column + 2
        edit(path, stop, stop, "#{' ' * indent}private def #{reader}: () -> #{@type}\n", "signature")
        return
      end
      refuse("", 0, "#{@owner} has no signature file of the project's own")
    end

    # @rbs owner: String
    # @rbs node: Prism::ClassNode
    def qualified(owner, node) #: String
      name = node.constant_path.slice
      return name if name.start_with?("::")
      owner == "::Object" ? "::#{name}" : "#{owner}::#{name}"
    end

    # @rbs text: String
    # @rbs offset: Integer
    def line_start(text, offset) #: Integer
      (text.byteslice(0, offset).to_s.rindex("\n") || -1) + 1
    end

    # @rbs path: String
    # @rbs from: Integer
    # @rbs to: Integer
    # @rbs text: String
    # @rbs why: String
    def edit(path, from, to, text, why) #: void
      @edits << Rename::Edit.new(path: path, from: from, to: to, text: text, why: why)
    end

    # @rbs path: String
    # @rbs line: Integer
    # @rbs reason: String
    # @rbs fix: String?
    def refuse(path, line, reason, fix = nil) #: nil
      @blockers << Rename::Blocker.new(path: path, line: line, reason: reason, fix: fix)
      nil
    end
  end
end
