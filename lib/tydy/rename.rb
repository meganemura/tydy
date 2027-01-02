# frozen_string_literal: true
# rbs_inline: enabled

require "digest"

module Tydy
  # A rename of one method, planned from types: every place the name occurs
  # is an edit, a place that names another method, or a blocker with its
  # reason. It writes only when there is no blocker (docs/decisions/0001).
  class Rename
    # @rbs @hierarchy: Hierarchy
    # @rbs @source: Source
    # @rbs @strict: bool
    # @rbs @members: bool
    # @rbs @owners: Array[String]
    # @rbs @receivers: Array[String]
    # @rbs @member_symbols: Hash[String, Array[Integer]]
    # @rbs @reader_lines: Hash[String, Hash[Integer, Integer]]
    # @rbs @names_variable: bool?
    # @rbs @object_methods: ObjectMethods?
    # @rbs @singleton_defs: Array[String]
    # @rbs @member: bool
    # @rbs @names: Array[String]?
    # @rbs @unread: Unread?
    # @rbs @dispatch: Hash[String, Hash[Integer, Symbol]]
    # @rbs @module_functions: Hash[String, Array[Integer]]
    # @rbs @class_body: Hash[String, Hash[Integer, [String, Symbol]]]
    # @rbs @private: bool?
    # @rbs @ordinary_try_cache: Hash[String, bool]
    # @rbs @run_time_names: RunTimeName?
    # @rbs @nil_texts: NilTexts?
    # @rbs @assumed_sends: bool?
    # @rbs @assumed_reports: Array[String]
    # @rbs @exception_readers: ExceptionReaders?
    # @rbs @record_attributes: RecordAttributes?
    # @rbs @evaluated: ReplacedBodies?
    # @rbs @loops: Hash[String, Set[Prism::Node]]
    # @rbs @ruby_modules: Set[String]?
    # @rbs @concern_blocks: ConcernBlocks?
    # @rbs @rewritten_locals: Hash[String, RewrittenLocals?]
    # @rbs @templates: Templates?
    # @rbs @apart_calls: bool
    # @rbs @compiles: bool
    # @rbs @fixture_sets: Array[String]?
    # @rbs @own_fixtures: bool?
    # @rbs @mounted: Array[String?]?
    # @rbs @lacking: Array[String]?
    # @rbs @written_in: Hash[String, Array[String]]
    # @rbs @computed_writer: String?
    # @rbs @assigned_constants: Set[String?]?
    # @rbs @forwarding_hosts: Set[String]
    # @rbs @forwarders: Array[String]
    # @rbs @delegates: Array[Delegations::Line]
    # @rbs @mailer_actions: bool
    # @rbs @twins: Hash[String, Hierarchy::MailerAction]
    # @rbs @interface: String?
    # @rbs @by_class: bool -- whether the caller named a class, and only the family fits the interface
    # @rbs @interface_members: Array[String]

    Edit = Data.define(:path, :from, :to, :text, :why)
    Blocker = Data.define(:path, :line, :reason, :fix)
    Assumption = Data.define(:path, :line, :reason)

    # Data and Struct members: the calls that take them as keywords.
    MEMBER_CALLS = %w[new [] with].freeze #: Array[String]

    attr_reader :calls #: Calls

    # The assumptions about a literal that spells the method's name: a
    # rename leaves the literal, but a delete would leave it naming nothing.
    attr_reader :spelled #: Array[Assumption]

    attr_reader :target #: Target
    attr_reader :new_name #: String
    attr_reader :family #: Array[String]
    attr_reader :edits #: Array[Edit]
    attr_reader :blockers #: Array[Blocker]
    attr_reader :assumptions #: Array[Assumption]
    attr_reader :left #: Integer
    # The calls refused on a receiver that may be nil, by file, line, and name,
    # with whether the rename rewrites them. The checker names no
    # declaration for them, so the sameness check reads the rename from here.
    attr_reader :past_nil_calls #: Hash[[String, Integer, String], bool]
    # The calls with no type that are renamed, by path, line, column, and name.
    attr_reader :untyped_calls #: Set[[String, Integer, Integer, String]]

    # @rbs target: Target
    # @rbs new_name: String
    # @rbs calls: Calls
    # @rbs hierarchy: Hierarchy
    # @rbs source: Source
    # @rbs strict: bool
    # @rbs members: bool
    # @rbs templates: Templates?
    # @rbs compiles: bool -- whether templates are compiled again after a write
    # @rbs mailer_actions: bool -- whether a mailer action's class-level twin and views are renamed with it
    # @rbs delegates: bool -- whether a method that `delegate` makes of the target is renamed with it, and the member of an interface that the family alone fits: only a rename by itself may, as a plan on top of one moves or hides a method
    def initialize(target, new_name, calls:, hierarchy:, source:, strict: false, members: false, templates: nil, compiles: false, mailer_actions: false, delegates: false) #: void
      @mailer_actions = mailer_actions
      @members = members
      @templates = templates
      @compiles = compiles
      @interface = nil
      @by_class = false
      @apart_calls = false
      @interface_members = [] #: Array[String]
      @target = target
      @new_name = new_name
      @calls = calls
      @hierarchy = hierarchy
      @source = source
      @strict = strict
      @blockers = []
      @written_in = {} #: Hash[String, Array[String]]
      @delegates = [] #: Array[Delegations::Line]
      seeds = hierarchy.interface?(target.owner) ? behind_interface : [target]
      @family = seeds.flat_map { hierarchy.family(_1) }.uniq
      join_delegates if delegates && !@interface && target.kind == :instance
      @owners = @family.map { _1.delete_suffix(target.separator + target.name) }
      @receivers = @owners | @owners.flat_map { @hierarchy.below(_1) }.sort
      @edits = []
      @assumptions = []
      @spelled = []
      @left = 0
      @past_nil_calls = {}
      @untyped_calls = Set.new
      @assumed_sends = nil
      @assumed_reports = []
      @rewritten_locals = {}
      @member_symbols = {} #: Hash[String, Array[Integer]]
      @reader_lines = {} #: Hash[String, Hash[Integer, Integer]]
      @singleton_defs = [] #: Array[String]
      @forwarding_hosts = Set.new #: Set[String]
      @forwarders = [] #: Array[String]
      @twins = {}
      @moves = []
      if delegates && !@interface && target.kind == :instance
        @interface = sole_interface
        @by_class = !@interface.nil?
        if @by_class
          given_methods.hidden_sends.each { |path, line| assume(path, line, "the text shows neither the method that this runs nor what it hands it, and it is taken to give no class a method #{target.name}") }
        end
      end
      return if seeds.empty?
      # A failed signature load can leave a def visible without its RBS
      # declaration. Even a method with no callers would then be half renamed.
      if @calls.untyped_paths.any? && (problem = @calls.signature_diagnostics.first)
        path, diagnostic = problem
        refuse(path, diagnostic.dig("start", "line").to_i, "the checker reported a signature problem and left Ruby files unchecked", "fix the signature problem and check the project again")
        return
      end
      check_name
      check_delegates
      check_forwarders
      plan_mailer_actions
      plan_calls
      plan_ruby
      check_given_methods
      check_computed_forwarders
      plan_written_declarations
      plan_signatures
      plan_forwarder_signatures
      plan_interfaces
      plan_templates
      plan_noted
      plan_routes
      plan_libraries
      plan_mailer_views
      check_unknown_writers
      check_definition_hooks
      @edits = @edits.uniq { [_1.path, _1.from] }.sort_by { [_1.path, _1.from] }
      @blockers = @blockers.uniq
      @assumptions = @assumptions.uniq if @interface
    end

    # The line of the renamed file that a line of the file before is on. A
    # reader that becomes a def can take a line more.
    # @rbs path: String
    # @rbs line: Integer?
    def line_after(path, line) #: Integer?
      return line unless line && @reader_lines.key?(path)
      start = @source.offset(path, line, 0)
      line + @edits.sum do |e|
        next 0 unless e.path == path && e.from <= start
        e.text.count("\n") - @source.text(path).byteslice(e.from, e.to - e.from).to_s.count("\n")
      end
    end

    # Whether the plan stands on an interface with no list, so the classes
    # behind it come from the RBS and not from the calls.
    def by_interface? = !@interface.nil? #: bool

    # Whether a call with no type was left on a generator's word (Apart).
    def apart_calls? = @apart_calls #: bool

    # The method the caller named, which is not the target when it is an
    # interface's.
    def asked #: String
      @interface && !@by_class ? "#{@interface}##{target.name}" : target.to_s
    end

    # Whether an attribute becomes a def.
    def reader? #: bool
      !@reader_lines.empty?
    end

    # The lines of the attribute calls that become a def, before the
    # write or after it, with every line the def takes.
    # @rbs path: String
    # @rbs after: bool
    def reader_lines(path, after:) #: Array[Integer]
      lines = @reader_lines[path] or return []
      return lines.keys unless after
      lines.flat_map do |line, more|
        last = line_after(path, line) || line
        (last - more..last).to_a
      end
    end

    def renamable? #: bool
      blockers.empty?
    end

    # Only rename needs an edit. The same plan lets refs report an empty
    # search and lets other refactorings collect their own edits.
    def require_edits #: void
      check_name_reads
      return unless edits.empty? && blockers.empty?
      if @hierarchy.answers?(target.owner, target.kind, target.name)
        refuse("", 0, "#{target} has no editable occurrence in the project",
          "choose a method defined in the project")
      else
        require_found
      end
    end

    # refs of a method that nothing declares and nothing reaches would read
    # as a complete answer with no reference, so a caller that asks refs
    # before a rename would take a misspelled name as safe to rename.
    def require_found #: void
      return unless edits.empty? && blockers.empty?
      return if @hierarchy.answers?(target.owner, target.kind, target.name)
      refuse("", 0, "could not find #{target} in the project",
        "check the owner, the method name and whether to use # or .")
    end

    def new_bare #: String
      new_name.delete_suffix("=")
    end

    # Whether the rename changes the name of a declaration: one of the
    # family, or the member of an interface that lists the classes of the
    # family as the only ones behind it.
    # @rbs decl: String
    def renames?(decl) #: bool
      one_method.include?(decl) || @interface_members.include?(decl) || @twins.key?(decl)
    end

    # The decl a call reached before the rename, as it reads after it.
    # @rbs decl: String
    def renamed(decl) #: String
      renames?(decl) ? decl.delete_suffix(target.name) + new_name : decl
    end

    # The class-level twins of the family's actions that the rename
    # changes with it (`::Mailer.name`).
    def twins #: Array[String]
      @twins.keys
    end

    # The files the rename moves, from and to, relative to the root: the
    # views Rails finds by a mailer action's name.
    attr_reader :moves #: Array[[String, String]]

    # Where a file of the project is after the rename.
    # @rbs path: String
    def moved(path) #: String
      @moves.to_h.fetch(path, path)
    end

    # Writes the edits and the moves, and returns the paths and their texts
    # before, as put_back takes them.
    def write #: Hash[String, String]
      before = {} #: Hash[String, String]
      edits.group_by(&:path).each do |path, list|
        full = File.join(@source.root, path)
        text = File.binread(full)
        before[path] = text
        out = text.dup
        list.sort_by { -_1.from }.each { |e| out[e.from...e.to] = e.text.b }
        File.binwrite(full, out)
      end
      @moves.each { |from, to| File.rename(File.join(@source.root, from), File.join(@source.root, to)) }
      before
    end

    # Undoes a write: the moved files go back, then the texts.
    # @rbs before: Hash[String, String]
    def put_back(before) #: void
      @moves.each do |from, to|
        moved = File.join(@source.root, to)
        File.rename(moved, File.join(@source.root, from)) if File.exist?(moved)
      end
      before.each { |path, text| File.binwrite(File.join(@source.root, path), text) }
    end

    def digest #: String
      Digest::SHA256.hexdigest(edits.map(&:path).uniq.sort.map { "#{_1}\0#{@source.text(_1)}" }.join("\0"))
    end

    private

    DEFINITION_HOOKS = %w[method_added singleton_method_added].freeze #: Array[String]

    # @rbs visit: Source::Visit
    def definition_hook(visit) #: String?
      node = visit.node
      owner = visit.owner
      case node
      when Prism::DefNode
        return node.name.to_s if DEFINITION_HOOKS.include?(node.name.to_s)
      when Prism::AliasMethodNode
        name = node.new_name
        return name.unescaped if name.is_a?(Prism::SymbolNode) && DEFINITION_HOOKS.include?(name.unescaped)
      when Prism::CallNode
        return unless %i[define_method define_singleton_method alias_method attr attr_accessor attr_reader delegate send public_send __send__].include?(node.name)
        args = node.arguments or return
        if @owners.include?(owner) && %i[define_method define_singleton_method alias_method].include?(node.name)
          # A bare define_method in an ordinary class body changes instances,
          # not the class object that receives method_added. ObjectMethods
          # still checks whether the generated name collides with the rename.
          if node.name == :define_method && !node.receiver && !visit.singleton && visit.scopes.empty? &&
              @hierarchy.classes?([owner]) && !@hierarchy.under?("::Class", owner)
            return nil
          end
          first = @source.ungroup(args.arguments.first)
          unless first.is_a?(Prism::SymbolNode) || first.is_a?(Prism::StringNode)
            return "a computed method_added or singleton_method_added"
          end
        end
        named = args.breadth_first_search do |part|
          (part.is_a?(Prism::SymbolNode) || part.is_a?(Prism::StringNode)) && DEFINITION_HOOKS.include?(part.unescaped)
        end
        return named.unescaped if named.is_a?(Prism::SymbolNode) || named.is_a?(Prism::StringNode)
      end
      nil
    end

    # Ruby passes each new name to a hook, even for an unused method.
    # A hook can be inherited or mixed into the singleton class without
    # appearing in the RBS. Check the project, including unchecked files.
    def check_definition_hooks #: void
      return unless edits.any? { %w[def attr alias].include?(_1.why) }
      if DEFINITION_HOOKS.include?(new_name)
        refuse("", 0, "#{new_name} is a Ruby definition hook", "choose another name")
      end
      @source.ruby_paths.each do |path|
        @source.marks(path).each do |visit|
          node = visit.node
          name = definition_hook(visit) or next
          refuse(path, node.location.start_line, "#{name} may observe the name of #{target} when Ruby defines it",
            "check which names the hook sees and rename by hand")
        end
      end
    end

    # Resolving to the same body is insufficient when the body observes
    # its own name. Only check definitions this rename would actually edit.
    def check_name_reads #: void
      edits.select { _1.why == "def" }.group_by(&:path).each do |path, definitions|
        offsets = definitions.map(&:from)
        @source.each_visit(path) do |v|
          call = v.node
          next unless call.is_a?(Prism::CallNode) && %i[__method__ __callee__].include?(call.name)
          next unless call.receiver.nil? || call.receiver.is_a?(Prism::SelfNode)
          scope = v.scopes.first
          next unless scope.is_a?(Prism::DefNode) && offsets.include?(scope.name_loc.start_offset)
          refuse(path, call.location.start_line, "#{call.name} observes the method name",
            "decide which name the method should see and rename it by hand")
        end
      end
    end

    # @rbs path: String
    # @rbs line: Integer
    # @rbs reason: String
    # @rbs fix: String?
    def refuse(path, line, reason, fix = nil) #: void
      @blockers << Blocker.new(path: path, line: line, reason: reason, fix: fix)
    end

    # @rbs path: String
    # @rbs line: Integer
    # @rbs reason: String
    def assume_literal(path, line, reason) #: void
      spelled << Assumption.new(path: path, line: line, reason: reason)
      assume(path, line, reason)
    end

    # @rbs path: String
    # @rbs line: Integer
    # @rbs reason: String
    def assume(path, line, reason) #: void
      if @strict
        refuse(path, line, reason, "--strict blocks a literal; leave out --strict to take it as data")
      else
        @assumptions << Assumption.new(path: path, line: line, reason: reason)
      end
    end

    # @rbs path: String
    # @rbs loc: Prism::Location
    # @rbs text: String
    # @rbs why: String
    def edit(path, loc, text, why) #: void
      to = loc.end_offset
      # `{ title: }` is a key and a call in one word, and only the call has
      # the new name.
      text, to = "#{loc.slice}: #{text}", to + 1 if why == "call" && shorthands(path).include?(loc.start_offset)
      @edits << Edit.new(path: path, from: loc.start_offset, to: to, text: text, why: why)
    end

    # Where the calls stand that a key with no value makes.
    # @rbs path: String
    def shorthands(path) #: Set[Integer]
      @shorthands ||= {} #: Hash[String, Set[Integer]]
      @shorthands[path] ||= begin
        found = Set.new #: Set[Integer]
        if @source.ruby_paths.include?(path)
          @source.each_visit(path) { |v| found << v.node.location.start_offset if v.node.is_a?(Prism::ImplicitNode) && v.node.value.is_a?(Prism::CallNode) }
        end
        found
      end
    end

    def names #: Array[String]
      @names ||= [target.name, target.bare, "#{target.bare}="].uniq
    end

    def check_name #: void
      unless new_name.match?(/\A[a-z_][A-Za-z0-9_]*[?!=]?\z/)
        refuse("", 0, "#{new_name} is not a method name tydy writes")
      end
      if target.name.end_with?("=") != new_name.end_with?("=")
        refuse("", 0, "a writer is renamed to a writer, and a reader to a reader")
      end
      if target.kind == :instance && target.name == "initialize"
        refuse("", 0, "#{target} is a constructor called through .new, which tydy does not change",
          "change initialize and its .new calls by hand")
      end
      @hierarchy.hidden(target).each do |decl|
        assume("", 0, "#{target} hides #{decl}; library code that runs with #{target.owner} as self and calls #{target.name} without a receiver reaches #{decl} after the rename")
      end
      @hierarchy.outside(target, family).each do |decl|
        refuse("", 0, "#{decl} is declared by a library, which tydy does not change", "rename only methods the project declares")
      end
      # A call typed as the parent can run on a child that inherits the
      # old name but already answers the new one. Checking the same call
      # after the edit still sees only the parent.
      @receivers.each do |owner|
        next unless @hierarchy.answers?(owner, target.kind, new_name)
        next unless @owners.include?(owner) || @hierarchy.answers?(owner, target.kind, target.name)
        refuse("", 0, "#{target.in(owner).delete_suffix(target.name)}#{new_name} already exists", "choose another name")
      end
    end

    # A method that `delegate` makes runs the method of the same name on its
    # target. Where that may be one of the family's, the two are one method,
    # with what overrides the delegated one, and so on for a line that
    # delegates to that one.
    def join_delegates #: void
      lines = Delegations.new(@source, @hierarchy, @templates&.apart).of(target.name)
      loop do
        found, lines = lines.partition { |line| reached_through(behind_delegate(line), target.name).intersect?(@family) }
        break if found.empty?
        @delegates.concat(found)
        @family |= found.flat_map { @hierarchy.family(target.class.new(_1.owner, target.name, :instance)) }
      end
    end

    # @rbs line: Delegations::Line
    def behind_delegate(line) #: Hierarchy::Implementers
      classes = line.classes.flat_map { [_1, *@hierarchy.below(_1)] }.uniq.sort
      Hierarchy::Implementers.new(interface: "", classes: classes, file: "", line: 0, problem: nil)
    end

    # Each object that a delegated method runs on must answer with the
    # family's method, as each object of a call must. Nil raises there by
    # the name, before the rename and after it.
    def check_delegates #: void
      @delegates.each do |line|
        verdict, reason, fix = implementers_verdict(behind_delegate(line), target.name)
        next refuse(line.path, line.line, reason || "#{line.to} gives an object whose #{target.name} is another method", fix || "rename by hand") unless verdict == :reaches
        if line.nullable
          names = [target.name, new_name]
          if (name = names.find { @hierarchy.nil_answers?(_1) || nil_texts.answers(_1, line.path) })
            next refuse(line.path, line.line, "#{line.to} may be nil, and nil may answer #{name}", "choose a name nil does not answer")
          elsif (reader = exception_reader(line.path))
            next refuse(line.path, line.line, "#{reader} may observe the name of #{target.name} in the exception raised on nil", "check how the exception is used")
          end
        end
        next unless (assumes = line.assumes)
        reason = "#{assumes}, so the line delegates to the family's #{target.name}"
        next refuse(line.path, line.line, reason, "give #{line.to} a type, or leave out --strict") if @strict
        @apart_calls = true
        assume(line.path, line.line, reason)
      end
    end

    # A method of an interface is one method with that of every class that
    # may stand behind the interface: the ones it lists, or else the classes
    # of the RBS that have all its methods. The first stands for the target.
    # Empty, with the reason refused, when the RBS does not say which.
    def behind_interface #: Array[Target]
      @interface = target.owner
      asked = target
      decls = [] #: Array[String]
      unless asked.kind == :instance && @hierarchy.interface_answers?(asked.owner, asked.name)
        refuse("", 0, "the interface #{asked.owner} has no method #{asked.name}", "check the interface and the method name")
        return []
      end
      if (listed = @hierarchy.implementers(asked.owner))
        refuse(relative(listed.file), listed.line, listed.problem, "correct the annotation") if listed.problem
        decls = reached_through(listed, asked.name)
      elsif (found = fitting(asked.owner))
        decls = reached_through(found, asked.name)
      else
        refuse("", 0, "every object has the methods of #{asked.owner}, so it does not say which classes stand behind it", "rename the method of one class")
      end
      itself = decls.find { _1.include?(".") }
      refuse("", 0, "#{itself} fits #{asked.owner} as well, and tydy renames the methods of objects or of classes, not both", "rename by hand, or change what #{asked.owner} asks for") if itself
      refuse("", 0, "no class of the RBS has every method of #{asked.owner}, #{asked.name} included", "check the interface and the method name") if decls.empty? && @blockers.empty?
      return [] if @blockers.any?
      seeds = decls.map { Target.parse(_1) }
      @target = seeds.fetch(0)
      seeds
    end

    # The first interface with no list that a call of the name goes through
    # and that no class outside the family fits. The rename of its method is
    # then the rename that was asked for, class by class, so the plan goes on
    # as if the caller had named the interface. Where more classes fit, the
    # caller has to name it, since that changes classes nobody asked about.
    # Untyped code may pass an object that lacks another method of the
    # interface, and the call then runs where the body never asks for that
    # one. So no other class of the project may answer the name, by a method
    # or a method_missing in whatever way its text gives it one.
    def sole_interface #: String?
      others = @hierarchy.own_declarers(target.name) | written_in(target.name) | written_in("method_missing")
      return if (others - @receivers).any? { |owner| suffixes(owner).none? { @receivers.include?(_1) } }
      # The class itself may be passed as well as an object of it.
      return if @receivers.any? { @hierarchy.answers?(_1, :singleton, target.name) }
      named = [@calls, @templates&.calls].compact.flat_map { _1.named(target.name) }
      found = named.flat_map { |c| c.decls.map { |d| d.split("#").first.to_s } + c.receiver_type.to_s.split(/[^\w:]+/) }.uniq.sort
      sole = found.find do |name|
        next unless name.split("::").last.to_s.start_with?("_") && @hierarchy.interface?(name) && @hierarchy.interface_answers?(name, target.name)
        next if @hierarchy.implementers(name)
        reached = reached_through(fitting(name) || next, target.name)
        reached.any? && (reached - @family).empty?
      end
      sole unless sole && given_methods.elsewhere?(@receivers)
    end

    # What the RBS says stands behind an interface with no list.
    # @rbs interface: String
    def fitting(interface) #: Hierarchy::Implementers?
      classes = @hierarchy.fitting(interface) or return
      Hierarchy::Implementers.new(interface: interface, classes: classes, file: "", line: 0, problem: nil)
    end

    # The family and the declarations marked as forwarding to one of its
    # methods: a call that reaches either runs the family's def.
    def one_method #: Array[String]
      @family | @forwarders
    end

    # A declaration marked `%a{forwards_to: ...}` with a source in the
    # family joins it: the mark says it runs the source and nothing else, so
    # a call that reaches it is renamed with the source, and so is its
    # declaration. tydy trusts the mark as it trusts any RBS, but refuses
    # one it can show is wrong, and one whose forwarder something else
    # could answer for: an override above or below it, or a def of the
    # name that the project's Ruby writes in its class.
    def check_forwarders #: void
      definitions = {} #: Hash[[Symbol, String], Array[String]]
      chains = Set.new #: Set[String]
      all = @hierarchy.forwarders
      if (own = all.find { _1.decl == target.to_s })
        return refuse(relative(own.file), own.line, "#{target} is marked as forwarding to #{own.source}, which runs in its place",
          "rename #{own.source}, and #{target} is renamed with it")
      end
      all.each do |f|
        next unless @family.include?(f.source)
        next refuse(relative(f.file), f.line, f.problem.to_s, "correct the annotation") if f.problem
        forwarder = Target.parse(f.decl)
        # Two marked forwarders of one source may override each other: either runs the source.
        twins = all.select { _1.source == f.source && _1.problem.nil? }.map(&:decl)
        others = @hierarchy.family(forwarder) - [f.decl] - twins
        if others.any?
          next refuse(relative(f.file), f.line, "#{f.decl} is marked as forwarding to #{f.source}, and #{others.join(", ")} is one method with it as well",
            "remove the mark, or rename by hand")
        end
        # A script can reopen a forwarding class or its subclass without
        # changing the signature or the checker's view of the call.
        hosts = [forwarder.owner, *@hierarchy.below(forwarder.owner)]
        @forwarding_hosts.merge(hosts)
        hosts.each do |owner|
          chain = @hierarchy.lookup_chain(owner, forwarder.kind)
          unless chain
            next refuse("", 0, "cannot trace method lookup for #{owner}", "check the forwarding class before renaming by hand")
          end
          chains.merge(chain.map(&:first))
          # Check both names on the actual lookup path. An extended module
          # contributes instance methods even for a singleton forwarder.
          chain.each do |ancestor, kind|
            original = definitions[[kind, forwarder.name]] ||= forwarding_writers(Target.new(ancestor, forwarder.name, kind))
            if original.include?(ancestor)
              refuse(relative(f.file), f.line, "#{f.decl} is marked as forwarding to #{f.source}, and the project's Ruby writes #{forwarder.name} in #{ancestor}",
                "remove the mark, or rename by hand")
              break
            end
          end
          destination = Target.new(owner, new_name, forwarder.kind)
          if @hierarchy.answers?(owner, forwarder.kind, new_name)
            next refuse("", 0, "#{destination} already exists", "choose another name")
          end
          chain.each do |ancestor, kind|
            written = definitions[[kind, new_name]] ||= forwarding_writers(Target.new(ancestor, new_name, kind))
            next unless written.include?(ancestor)
            refuse("", 0, "#{destination} already exists in Ruby", "choose another name")
            break
          end
        end
        @forwarders << f.decl
      end
      check_mixers([target.name, new_name], chains) unless chains.empty?
      definitions.each do |(kind, name), owners|
        owners.each do |owner|
          next if @forwarding_hosts.include?(owner) || !possible_forwarding_alias?(owner)
          sep = kind == :singleton ? "." : "#"
          refuse("", 0, "#{owner}#{sep}#{name} may be defined on a forwarding class", "check the constant assignment before renaming by hand")
        end
      end
    end

    CONSTANT_WRITERS = %i[const_set send __send__ public_send method public_method singleton_method instance_method public_instance_method alias_method].freeze #: Array[Symbol]

    # A script can assign an existing class or namespace to a constant and
    # reopen it there. Its RBS need not mention the second spelling at all.
    # @rbs owner: String
    def possible_forwarding_alias?(owner) #: bool
      assigned = @assigned_constants ||= begin
        names = Set.new #: Set[String?]
        @source.ruby_paths.each do |path|
          @source.each_visit(path) do |visit|
            node = visit.node
            case node
            when Prism::CallNode
              assigned_by_call(path, node, names)
              if names.include?(nil)
                loc = node.message_loc || node.location
                @computed_writer ||= "#{node.name} at #{path}:#{loc.start_line}"
              end
            when Prism::AliasMethodNode
              old = node.old_name
              unless old.is_a?(Prism::SymbolNode) && !CONSTANT_WRITERS.include?(old.unescaped.to_sym)
                names << nil
                @computed_writer ||= "alias at #{path}:#{node.location.start_line}"
              end
            when Prism::ConstantWriteNode, Prism::ConstantOrWriteNode, Prism::ConstantAndWriteNode, Prism::ConstantOperatorWriteNode, Prism::ConstantTargetNode
              names << node.name.to_s
            when Prism::ConstantPathWriteNode, Prism::ConstantPathOrWriteNode, Prism::ConstantPathAndWriteNode, Prism::ConstantPathOperatorWriteNode
              names << node.target.name.to_s
            when Prism::ConstantPathTargetNode
              names << node.name.to_s
            end
          end
        end
        names
      end
      owner.split("::").any? { assigned.include?(_1) }
    end

    # A computed constant might name any class. Count every matching
    # definition except the exact source def already being renamed.
    def check_computed_forwarders #: void
      return if @forwarders.empty? || !@assigned_constants&.include?(nil)
      fix = "check the constant assignment before renaming by hand"
      if (writer = @computed_writer)
        fix = "check whether #{writer} can set a constant or capture a constant writer before renaming by hand"
      end
      @forwarders.map { Target.parse(_1).kind }.uniq.each do |kind|
        [target.name, new_name].each do |name|
          method = Target.new("::Object", name, kind)
          writers(method).each do |path, visit|
            node = visit.node
            if name == target.name && kind == target.kind && @owners.include?(visit.owner) &&
                node.is_a?(Prism::DefNode) && node.receiver.nil?
              loc = node.name_loc
              next if @edits.any? { _1.path == path && _1.from == loc.start_offset && _1.to == loc.end_offset && _1.text == new_name && _1.why == "def" }
            end
            refuse(path, node.location.start_line, "#{method.in(visit.owner)} may be defined on a forwarding class", fix)
          end
        end
      end
    end

    # A computed constant can have any spelling. Keep that uncertainty
    # separate from the literal names a script assigns to unrelated classes.
    # @rbs path: String
    # @rbs node: Prism::CallNode
    # @rbs names: Set[String?]
    def assigned_by_call(path, node, names) #: void
      op = node.name
      return unless CONSTANT_WRITERS.include?(op)
      args = Array(node.arguments&.arguments)
      index = 0
      while %i[send __send__ public_send].include?(op)
        called = @source.ungroup(args[index])
        index += 1
        unless called.is_a?(Prism::SymbolNode) || called.is_a?(Prism::StringNode)
          # A parameter stands for the symbols that its callers write.
          sent = evaluated.sent_names(path, called) if called.is_a?(Prism::LocalVariableReadNode)
          return if sent&.none? { CONSTANT_WRITERS.include?(_1.to_sym) || EVALUATORS.include?(_1) || EXECUTORS.include?(_1) }
          # Even one argument can retrieve method(:const_set).
          names << nil if args.size > index || args.any? { _1.is_a?(Prism::SplatNode) || _1.is_a?(Prism::ForwardingArgumentsNode) }
          return
        end
        op = called.unescaped.to_sym
      end
      # An empty splat before the new name shifts the old name left.
      if op == :alias_method && args[index].is_a?(Prism::SplatNode)
        names << nil
        return
      end
      key = @source.ungroup(args[op == :alias_method ? index + 1 : index])
      value = key.unescaped if key.is_a?(Prism::SymbolNode) || key.is_a?(Prism::StringNode)
      case op
      when :const_set
        names << value
      when :method, :public_method, :singleton_method, :instance_method, :public_instance_method, :alias_method
        # The constant name is supplied later, when the method is called.
        names << nil if value.nil? || CONSTANT_WRITERS.include?(value.to_sym)
      end
      nil
    end

    # The forwarders' own declarations, named with the family.
    def plan_forwarder_signatures #: void
      @hierarchy.forwarders.each do |f|
        next unless @forwarders.include?(f.decl)
        path = relative(f.file)
        text, = @hierarchy.signature(f.file)
        # The next rename reads the mark again. Change only the method
        # name inside the validated annotation, preserving its spelling
        # of the owner, delimiters and whitespace.
        mark = f.member.annotations.find { _1.string.start_with?("forwards_to:") }&.location
        loc = f.member.location&.[](:name)
        offset = mark&.source&.index(/(?<=[.#])#{Regexp.escape(target.name)}\s*.\z/m)
        unless loc && mark && offset
          next refuse(path, f.line, "cannot locate the forwarding declaration and its source for #{f.decl}", "check the forwards_to annotation")
        end
        start = byte(text, mark.start_pos + offset)
        @edits << Edit.new(path: path, from: start, to: start + target.name.bytesize, text: new_name, why: "forwarding source")
        @edits << Edit.new(path: path, from: byte(text, loc.start_pos), to: byte(text, loc.end_pos), text: new_name, why: "signature")
      end
    end

    # Calls the type checker saw.
    def plan_calls #: void
      typed_paths = @calls.ruby_paths - @calls.untyped_paths
      names.each do |name|
        @calls.named(name).each do |call|
          next unless typed_paths.include?(call.path)
          verdict, reason, fix = verdict(call)
          case verdict
          when :left then @left += 1
          when :refused then refuse(call.path, call.line, reason.to_s, fix)
          when :reaches
            next if both_halves?(call) || %w[super zsuper].include?(call.node) || call.built?
            rewrite_call(call)
          end
        end
      end
    end

    # `item.price += 1` calls the reader and the writer by one name, so it
    # cannot give one of them another. scarp marks the writer's call as built.
    # @rbs call: Calls::Call
    def both_halves?(call) #: bool
      found = @source.visits_at(call.path, @source.offset(call.path, call.line, call.column)).map(&:node).find do |n|
        case n
        when Prism::CallOperatorWriteNode, Prism::CallOrWriteNode, Prism::CallAndWriteNode then n.read_name.to_s == target.bare
        else false
        end
      end or return false
      refuse(call.path, call.line, "#{found.slice.lines.first.to_s.strip} calls #{target.bare} and #{target.bare}= by one name",
        "write the read and the write out first, as in `item.#{target.bare} = item.#{target.bare} + 1`")
      true
    end

    # What a call does with the target: reaches it, leaves it (another
    # method of the name), or is refused with a reason and a fix. Calls in
    # the project's Ruby and in compiled templates take the same rule.
    # @rbs call: Calls::Call
    # @rbs source: bool -- whether the call's file is one of the project's, where a lost type can be traced
    # @rbs decls: Array[String] -- what the call reaches, when that is not what the checker says
    def verdict(call, source: true, decls: call.decls) #: [Symbol, String?, String?]
      verdict = typed_verdict(call, source: source, decls: decls)
      return verdict if verdict.first == :refused || !%w[typed no_method].include?(call.kind)
      found = rewritten_locals(call, source ? @calls : @templates&.calls, source: source)&.first(call) or return verdict
      # Nil raises before and after the rename, unless it answers the new name.
      return verdict if found.only_nil && !@hierarchy.nil_answers?(call.name) && !@hierarchy.nil_answers?(new_name) &&
        !nil_texts.answers(call.name, call.path) && !nil_texts.answers(new_name, call.path) && !exception_reader(call.path)
      [:refused, "the type checker may not follow the write of #{found.name} at line #{found.line}, so the call may run on an object of another class than #{call.receiver_type}",
       "give the later value a local of its own, or the same type"]
    end

    # The locals of a file, by what the checker says of the calls in it.
    # @rbs call: Calls::Call
    # @rbs calls: Calls?
    # @rbs source: bool
    def rewritten_locals(call, calls, source:) #: RewrittenLocals?
      path = call.path
      @rewritten_locals.fetch(path) do
        tree = source ? @source.tree(path).value : @templates&.ruby(path)
        @rewritten_locals[path] = tree && calls && RewrittenLocals.new(tree, calls.in_file(path), @hierarchy)
      end
    end

    # The verdict of the types alone.
    # @rbs call: Calls::Call
    # @rbs source: bool
    # @rbs decls: Array[String]
    def typed_verdict(call, source:, decls:) #: [Symbol, String?, String?]
      nil_place = nil #: String?
      if %w[typed no_method].include?(call.kind) && (choice = uncertain_result(call, source ? @calls : @templates&.calls))
        return [:refused, "an untyped argument may select another result of #{choice} before #{call.name}",
          "give the argument a type that selects one overload"]
      end
      if call.past_nil? && (name, place = nil_that_answers(call, source ? @calls : @templates&.calls))
        return [:refused, "the call is read as if nil raised on #{name}, and #{place} may make nil answer it", "write the templates folder again, or give the receiver a type without nil"]
      end
      if call.kind == "typed" && decls.any?
        verdict = reached_verdict(decls)
        if verdict.first == :reaches && (producer = implicit_nil_source(call, source ? @calls : @templates&.calls))
          if @hierarchy.nil_answers?(call.name) || @hierarchy.nil_answers?(new_name) ||
              nil_texts.answers(call.name, call.path) || nil_texts.answers(new_name, call.path) ||
              exception_reader(call.path)
            if producer == :splat
              return [:refused, "an expanded argument can supply nil before #{call.name}",
                "pass the arguments explicitly and check for implicitly-returns-nil lookups before renaming"]
            end
            return [:refused, "#{producer} can return nil before #{call.name} despite its return type",
              "check the implicitly-returns-nil annotation and rule out nil at this call"]
          end
        end
        return past_nil_verdict(call, decls, source: source) if call.raises_on_nil?
        if verdict.first == :reaches && (lacking = lacking_behind(decls)) && (reader = exception_reader(call.path))
          return [:refused, "#{lacking} may stand behind the interface and has no method #{call.name}, and #{reader} may observe the name in the exception that the call raises on it",
            "give the receiver a class type, or check how the exception is used"]
        end
        verdict
      elsif call.kind == "typed"
        [:left, nil, nil]
      elsif apart?(call)
        [:left, nil, nil]
      elsif (found = within(call, source))
        found
      elsif call.kind == "no_method" && (reached = past_nil(call) { |place| nil_place = place })
        past_nil_verdict(call, reached, source: source)
      elsif call.kind == "no_method" || call.kind == "error"
        hint = unresolved_hint(call) if source
        if nil_place
          detail = "#{nil_place} may make nil answer #{call.name}: check what it defines or mixes in before narrowing the receiver"
          others = nil_texts.places(call.name, call.path) - [nil_place]
          detail += ". Also check #{others.take(3).join(", ")}" unless others.empty?
          detail += " and #{others.size - 3} more" if others.size > 3
          hint = [hint, detail].compact.join(". ")
        end
        hint ||= "fix the type error first"
        # A fresh check of the plain file cannot replace a noted call.
        if @templates&.usable(@source.root)&.any? { _1.path == call.path }
          hint = "#{hint}. This call comes from a noted file: regenerate the --templates folder after changing types or notes"
        end
        [:refused, "the type checker could not resolve the call (#{call.kind}) on #{call.receiver_type}", hint]
      else
        if (apart = @templates&.apart) && apart.assumes(call, apart_owners) && (path = apart.unread(@source))
          return [:refused, "the receiver is untyped, so the call may reach #{target}", "write the templates folder again: #{path} is not as its generator read it"]
        end
        [:refused, "the receiver is untyped, so the call may reach #{target}", source ? lost_hint(call) : "give the receiver a type"]
      end
    end

    # What a call on a value that may be nil does with the target, where nil
    # raises and the call reaches these declarations on the other values. Nil
    # has to raise on the new name as well, and no code may read the name
    # that the exception holds.
    # @rbs call: Calls::Call
    # @rbs reached: Array[String]
    # @rbs source: bool
    def past_nil_verdict(call, reached, source:) #: [Symbol, String?, String?]
      verdict = reached_verdict(reached)
      @past_nil_calls[[call.path, call.line, call.name]] = verdict.first == :reaches
      if verdict.first == :reaches && (reader = exception_reader(call.path))
        hint = nullable_receiver_hint(call) if source
        [:refused, "#{reader} may observe the name of #{call.name} in the exception raised on nil",
         hint || "rule out nil at the call or check how the exception is used"]
      elsif verdict.first == :reaches && @hierarchy.nil_answers?(new_name)
        [:refused, "the call runs on #{call.receiver_type}, and nil answers #{new_name}, so after the rename a nil receiver would not raise",
         "choose a name nil does not answer"]
      elsif verdict.first == :reaches && (place = nil_texts.answers(new_name, call.path))
        [:refused, "the call runs on #{call.receiver_type}, and #{place} may make nil answer #{new_name}, so after the rename a nil receiver may not raise",
         "choose a name nil does not answer"]
      else
        verdict
      end
    end

    # A name that the generator took nil to raise on in the call's file, with
    # the place that may make nil answer it, or nil where there is none. The
    # type of a call may stand on any of them, through a local or a chain.
    # @rbs call: Calls::Call
    # @rbs calls: Calls?
    def nil_that_answers(call, calls) #: [String, String]?
      return unless calls
      calls.raising_on_nil(call.path).each do |name|
        return [name, "a signature"] if @hierarchy.nil_answers?(name)
        place = nil_texts.answers(name, call.path)
        return [name, place] if place
      end
      nil
    end

    # @rbs call: Calls::Call
    # @rbs calls: Calls
    def receiver_inputs(call, calls) #: Array[Calls::Call]
      inputs = calls.prefix_calls(call)
      if calls.equal?(@calls)
        offset = @source.offset(call.path, call.line, call.column)
        @source.receiver_calls(call.path, offset, call.name).each do |node|
          add_input(inputs, calls, call.path, node)
        end
      end
      inputs
    end

    # @rbs inputs: Array[Calls::Call]
    # @rbs calls: Calls
    # @rbs path: String
    # @rbs node: Prism::CallNode
    def add_input(inputs, calls, path, node) #: void
      loc = node.location
      calls.starting_at(path, loc.start_line, loc.start_character_column).each do |entry|
        next unless entry.name == node.name.to_s
        finish = entry.data["end"]
        next if finish && (finish["line"] != loc.end_line || finish["column"] != loc.end_character_column)
        inputs << entry unless inputs.include?(entry)
      end
    end

    # @rbs call: Calls::Call
    # @rbs calls: Calls?
    def implicit_nil_source(call, calls) #: (String | :splat)?
      return unless calls
      return if call.node == "csend"
      inputs = receiver_inputs(call, calls)
      # A callee can return an argument of its caller. Revisit the callers
      # when a new argument reaches a result. There are only finitely many
      # call sites and argument nodes, including in recursive definitions.
      forwarded = {} #: Hash[Integer, Array[Prism::Node]]
      loop do
        before = forwarded.values.sum(&:size)
        result = trace_nil_inputs(inputs, forwarded)
        return result if result || forwarded.values.sum(&:size) == before
      end
    end

    # @rbs inputs: Array[Calls::Call]
    # @rbs forwarded: Hash[Integer, Array[Prism::Node]]
    def trace_nil_inputs(inputs, forwarded) #: (String | :splat)?
      inputs.each do |input|
        # A failed splat can lose the selected declaration even though
        # the outer receiver still has a type. Any element may be returned.
        if input.kind == "error" && @source.ruby_paths.include?(input.path)
          failed_offset = @source.offset(input.path, input.line, input.column)
          @source.visits_at(input.path, failed_offset).each do |entry|
            node = entry.node
            next unless node.is_a?(Prism::CallNode) && node.name.to_s == input.name
            node.arguments&.arguments&.each do |arg|
              if arg.is_a?(Prism::SplatNode)
                expanded = @source.splat_values(arg) or return :splat
              elsif arg.is_a?(Prism::KeywordHashNode) && arg.elements.any?(Prism::AssocSplatNode)
                pairs = @source.expanded_keywords(arg) or return :splat
                expanded = pairs.values.flatten
              else
                next
              end
              @source.value_calls(input.path, expanded, chain: false).each do |producer|
                add_input(inputs, @calls, input.path, producer)
              end
            end
          end
        end
        next unless input.kind == "typed"
        count = nil #: Integer?
        if (input.data["keywords"] || {}).empty? && Array(input.data["keyword_splats"]).empty? &&
            input.arguments.none? { %w[splat kwargs block_pass].include?(_1["node"]) }
          count = input.arguments.size
        end
        source = input.decls.find { @hierarchy.implicit_nil?(_1, count) }
        return source if source
        input.decls.each do |declaration|
          next if @source.return_sites(declaration).empty?
          sites = [] #: Array[Prism::CallNode]
          if @source.ruby_paths.include?(input.path)
            offset = @source.offset(input.path, input.line, input.column)
            @source.visits_at(input.path, offset).each do |entry|
              node = entry.node
              sites << node if node.is_a?(Prism::CallNode) && node.name.to_s == input.name
            end
          end
          if sites.empty?
            @source.returned_calls(declaration, Set.new, 0, Set.new, forwarded).each do |path, node|
              add_input(inputs, @calls, path, node)
            end
          end
          sites.each do |node|
            arguments = [] #: Array[Prism::Node]
            unknown_keywords = false
            keywords = {} #: Hash[String, Array[Prism::Node]]
            (node.arguments&.arguments || []).each do |arg|
              if arg.is_a?(Prism::KeywordHashNode)
                if (known = @source.expanded_keywords(arg))
                  keywords = known
                else
                  unknown_keywords = true
                end
              elsif arg.is_a?(Prism::SplatNode) && (elements = @source.splat_values(arg))
                arguments.concat(elements)
              else
                arguments << arg
              end
            end
            positions = Set.new #: Set[Integer | String]
            supplied = arguments.count { !_1.is_a?(Prism::SplatNode) }
            @source.returned_calls(declaration, positions, supplied, keywords.keys.to_set, forwarded).each do |path, call_node|
              add_input(inputs, @calls, path, call_node)
            end
            values = [] #: Array[Prism::Node]
            return :splat if unknown_keywords && positions.any?(String)
            # A nonliteral splat can change every following position.
            if (start = arguments.index { _1.is_a?(Prism::SplatNode) })
              return :splat if positions.any? { _1.is_a?(Integer) && _1 >= start }
            end
            positions.each do |key|
              if key.is_a?(Integer)
                argument = arguments[key]
                values << argument if argument && !argument.is_a?(Prism::SplatNode)
              else
                values.concat(keywords[key] || [])
              end
            end
            unless values.empty?
              previous = forwarded[node.object_id] ||= []
              values.each { |value| previous << value unless previous.include?(value) }
            end
            @source.value_calls(input.path, values, chain: false, forwarded: forwarded).each do |arg_call|
              add_input(inputs, @calls, input.path, arg_call)
            end
          end
        end
      end
      nil
    end

    # A call that appears to reach another family can in fact reach this
    # one, so check the receiver before leaving the spelling alone too.
    # @rbs call: Calls::Call
    # @rbs calls: Calls?
    def uncertain_result(call, calls) #: String?
      return unless calls
      receiver_inputs(call, calls).each do |earlier|
        next unless earlier.kind == "typed" && earlier.unknown_input?
        args = earlier.arguments
        count = args.size unless args.any? { %w[splat hash kwargs block_pass].include?(_1["node"]) } ||
          (earlier.data["keywords"] || {}).any? || Array(earlier.data["keyword_splats"]).any?
        result = earlier.data["return_type"] if (earlier.data["keywords"] || {}).any?
        choice = earlier.decls.find { @hierarchy.different_results?(_1, count, keyword_result: result) }
        return choice if choice
      end
      nil
    end

    # Name only the receiver of this particular send. Another call in
    # the chain can share its start and even its selector.
    # @rbs call: Calls::Call
    def nullable_receiver_hint(call) #: String?
      finish = call.data["end"] or return
      return unless call.line.positive? && call.column >= 0 && @source.ruby_paths.include?(call.path)
      start = @source.offset(call.path, call.line, call.column)
      nodes = @source.visits_at(call.path, start).map(&:node).grep(Prism::CallNode).select do |node|
        node.name.to_s == call.name && node.location.end_line == finish["line"] &&
          node.location.end_character_column == finish["column"]
      end
      return unless nodes.one?
      receiver = nodes.fetch(0).receiver
      case receiver
      when Prism::LocalVariableReadNode, Prism::InstanceVariableReadNode
        "check whether #{receiver.name} can be nil before calling #{call.name} (receiver type #{call.receiver_type})"
      when Prism::CallNode
        input = recorded(call.path, receiver) or return
        return unless input.data["end"] && input.data["return_type"] == call.receiver_type && input.decls.one?
        "check why #{input.decls.fetch(0)} can return nil before calling #{call.name}"
      end
    end

    # Look at the selector and argument starts only. An error elsewhere on
    # the line may be about a different call, even on the same receiver.
    # @rbs call: Calls::Call
    def unresolved_hint(call) #: String?
      return unless call.line.positive? && call.column >= 0 && @source.ruby_paths.include?(call.path)
      at = @source.offset(call.path, call.line, call.column)
      nodes = @source.visits_at(call.path, at).map(&:node).grep(Prism::CallNode).select { _1.name.to_s == call.name }
      return unless nodes.size == 1
      node = nodes.fetch(0)
      places = [node.message_loc].compact #: Array[Prism::Location]
      node.arguments&.arguments&.each { |arg| places << arg.location } if call.kind == "error"
      places.each do |loc|
        rows = @calls.diagnostics_at(call.path, loc.start_line, loc.start_character_column)
        rows.each do |row|
          code = row["code"]
          if call.kind == "no_method"
            next unless code == "Ruby::NoMethod"
          else
            next unless %w[Ruby::ArgumentTypeMismatch Ruby::UnresolvedOverloading].include?(code)
          end
          message = row["message"].to_s.lines.first.to_s.strip
          next if message.empty?
          return "check #{code} at line #{loc.start_line}, column #{loc.start_character_column + 1}: #{message}"
        end
      end
      nil
    end

    # Whether the generator that wrote the templates folder shows that the
    # call reaches no method of the family. What it takes for granted is an
    # assumption of this call.
    # @rbs call: Calls::Call
    def apart?(call) #: bool
      apart = @templates&.apart or return false
      return false unless (assumes = apart.assumes(call, apart_owners)) && apart.unread(@source).nil?
      place = @templates&.source_of(call.path) || call.path
      reason = "the receiver has no type, and #{assumes}, so the call reaches no method of #{@owners.join(" or ")}"
      @apart_calls = true
      if @strict
        refuse(place, call.line, reason, "give the receiver a type, or leave out --strict")
      else
        assume(place, call.line, reason)
      end
      true
    end

    # The family's classes as a row of the generator names them: an object of
    # a class is no class, so a row that names one settles nothing for the
    # methods of the class itself.
    def apart_owners #: Array[String]
      target.kind == :instance ? @owners : @owners.map { "singleton(#{_1})" }
    end

    # What a call with no type does with the target, where the generator of
    # the templates folder names the classes of every object it can stand on,
    # or nil where that settles nothing. An object of one that lacks the name
    # raises, as nil does, before the rename and after it, so nothing may
    # give one the new name, and no code may read the name that the exception
    # holds.
    # @rbs call: Calls::Call
    # @rbs source: bool
    def within(call, source) #: [Symbol, String?, String?]?
      apart = @templates&.apart or return
      return unless target.separator == "#" && (row = apart.within(call)) && apart.unread(@source).nil?
      # `leaf.title.title` has two calls of the name at one place.
      return unless @hierarchy.classes?(row.classes) && (source ? @calls : @templates&.calls)&.starting_at(call.path, call.line, call.column).to_a.one? { _1.name == call.name }
      found = standing(row)
      reached = reached_through(found, call.name)
      return if reached.empty?
      verdict = implementers_verdict(found, call.name)
      return verdict if verdict.first == :refused
      if verdict.first == :reaches
        return if @hierarchy.nil_answers?(call.name) || nil_texts.answers(call.name, call.path)
        verdict = past_nil_verdict(call, reached, source: source)
        return verdict unless verdict.first == :reaches
      end
      # A call left where it is stands on the same word as one renamed.
      reason = "#{row.assumes}, so the call reaches #{reached.sort.join(" or ")}"
      place = @templates&.source_of(call.path) || call.path
      @apart_calls = true
      return [:refused, reason, "give the receiver a type, or leave out --strict"] if @strict
      assume(place, call.line, reason)
      @untyped_calls << [call.path, call.line, call.column, call.name] if verdict.first == :reaches
      verdict
    end

    # The classes that the objects of a row's calls are of, as the classes
    # behind an interface with no name.
    # @rbs row: Apart::Within
    def standing(row) #: Hierarchy::Implementers
      classes = row.classes.flat_map { [_1, *@hierarchy.below(_1)] }.uniq.sort
      Hierarchy::Implementers.new(interface: "", classes: classes, file: "", line: 0, problem: nil)
    end

    # @rbs decls: Array[String] -- what a typed call reaches
    def reached_verdict(decls) #: [Symbol, String?, String?]
      inside = decls & (one_method + @twins.keys)
      interface = decls.find { _1.split(/[#.]/).first.to_s.split("::").last.to_s.start_with?("_") }
      if inside.empty? && interface
        through_interface(interface)
      elsif inside.empty?
        [:left, nil, nil]
      elsif inside.size < decls.size
        [:refused, "the call reaches #{inside.join(", ")} and also #{(decls - inside).join(", ")}", "narrow the receiver's type to one side"]
      else
        [:reaches, nil, nil]
      end
    end

    # What a call the checker refused on a receiver that may be nil reaches
    # when it runs. Nil would raise NoMethodError, so the call runs only
    # on the other alternatives, and reaches what each of them, and each
    # class below one, answers the name with. The checker refuses such a
    # call and names no declaration, so without this every method of the
    # name in the project was blocked by it. Nil when that is not sure: an
    # alternative that is not one class, one that does not answer the name,
    # or nil itself answering the name or anything through method_missing,
    # by a signature or by a text of the project.
    # An intersection of a class with interfaces is an object of the class,
    # as long as no interface of it declares the name.
    # @rbs call: Calls::Call
    # @rbs &block: (String) -> void
    def past_nil(call, &block) #: Array[String]?
      alternatives = union_alternatives(call.receiver_type.to_s) or return
      others = alternatives - ["nil"]
      return if others.size != alternatives.size - 1 || others.empty?
      return if @hierarchy.nil_answers?(call.name)
      if (place = nil_texts.answers(call.name, call.path))
        yield place
        return
      end
      reached = others.map do |type|
        next behind_alternative(type, call.name) if @interface && type.match?(/\A[^&]*::_\w+\z/)
        first = @hierarchy.reached_on_object(type, call.name) or return
        owner = type.delete_prefix("(").delete_suffix(")").split(" & ").find { !_1.split("::").last.to_s.start_with?("_") } or return
        [first, *@hierarchy.below(owner).map { @hierarchy.reached(_1, call.name) }]
      end.flatten
      return if reached.empty? || reached.any?(&:nil?)
      reached.compact.uniq.sort
    end

    # What a call reaches on the alternative that is an interface.
    # @rbs type: String
    # @rbs name: String
    def behind_alternative(type, name) #: Array[String]?
      return unless @hierarchy.interface?(type) && @hierarchy.interface_answers?(type, name)
      found = @hierarchy.implementers(type)
      return reached_through(found, name) if found && found.problem.nil?
      found = fitting(type) or return
      assume_fitting(found)
      reached_through(found, name)
    end

    # The alternatives of a union as the checker prints it, `(A | B)`, or
    # nil when the type is not a union of names and of intersections of
    # names, `(A & _B)`.
    # @rbs type: String
    def union_alternatives(type) #: Array[String]?
      inner = type[/\A\((.*)\)\z/, 1] or return
      parts = inner.split(" | ")
      parts if parts.size > 1 && parts.all? { _1.match?(/\A(?:nil|::[\w:]+|\(::[\w:]+(?: & ::[\w:]+)+\))\z/) }
    end

    # The alternatives of a type, and the type itself when it is no union.
    # @rbs type: String
    def alternatives_of(type) #: Array[String]
      one = type[/\A\((.*) \| nil\)\z/, 1]
      union_alternatives(type) || (one && !one.include?("|") ? [one, "nil"] : [type])
    end

    # @rbs return: NilTexts
    def nil_texts = @nil_texts ||= NilTexts.new(@source, @hierarchy)

    # @rbs return: RecordAttributes
    def record_attributes = @record_attributes ||= RecordAttributes.new(@source, @templates)

    # @rbs return: ExceptionReaders
    def exception_readers = @exception_readers ||= ExceptionReaders.new(@source, @hierarchy, @templates)

    # The first place that may read the exception of a call in the file. None
    # can stand on an assumption about the project's sends, said once.
    # @rbs path: String
    def exception_reader(path) #: String?
      found = exception_readers.first(path)
      assume_reports unless found
      return found if found || @assumed_sends || (place = exception_readers.assumed).nil?
      @assumed_sends = true
      file, _, line = place.rpartition(":")
      assume(file, line.to_i, "a send of a name that the text does not show, as the one here, is taken not to run a test and read the exception that the test's assertion returns, which names the method that nil did not answer")
      found
    end

    # Says each handler that gives the exception to a person alone, once.
    def assume_reports #: void
      (exception_readers.reported - @assumed_reports).each do |place|
        @assumed_reports << place
        file, _, line = place.rpartition(":")
        assume(file, line.to_i, "the code here only reports an exception, in the log, to Sentry, or in the text of a failed test, so where nil did not answer the method, that report will say the new name; no other program is taken to read it there")
      end
    end

    # A call typed to an interface member. An interface is structural, so
    # any object may stand behind it, unless the interface lists the
    # classes behind it (`%a{implemented_by: ...}`): then the call reaches
    # what those classes, and the classes below them, answer the name with,
    # as a call on a union of them would.
    # @rbs decl: String -- the interface member, as `::_Interface#name`
    def through_interface(decl) #: [Symbol, String?, String?]
      interface, name = decl.split("#", 2)
      found = @hierarchy.implementers(interface.to_s)
      if found.nil? && @interface
        found = fitting(interface.to_s)
        return [:refused, "the call goes through the interface #{decl}, whose methods every object has", "give the receiver a class type"] unless found
        assume_fitting(found)
      end
      unless found
        return [:refused, "the call goes through the interface #{decl}, and an object of #{target.owner} may stand behind it",
          "give the receiver a class type, or run tydy refs #{decl} to check every matching class and the assumptions before renaming the interface"]
      end
      if (problem = found.problem)
        return [:refused, problem, "correct the annotation at #{relative(found.file)}:#{found.line}"]
      end
      implementers_verdict(found, name.to_s)
    end

    # @rbs found: Hierarchy::Implementers
    def assume_fitting(found) #: void
      assume("", 0, "every value typed #{found.interface} is taken to be of #{found.classes.join(" or ")}, since the RBS gives no other class all its methods; any other object that untyped code passes in, as one of a class the RBS does not know, would still have the old name")
    end

    # @rbs found: Hierarchy::Implementers
    # @rbs name: String
    def reached_through(found, name) #: Array[String]
      @hierarchy.reached_through(found, name, written: written_in(name))
    end

    # The owners the project's Ruby writes an instance method of the name in,
    # with those of the `delegate` lines that the rename follows.
    # @rbs name: String
    def written_in(name) #: Array[String]
      written = @written_in[name] ||= writers(Target.new("::Object", name, :instance)).map { |_, visit| visit.owner }.uniq
      name == target.name ? written | @delegates.map(&:owner) : written
    end

    # What the method_missing of Rails' own tests may answer, as their bodies
    # say: one of a view's sends the controller the helper of a route, one of
    # a test with fixtures gives the records of a set, and each hands any
    # other name on.
    # @rbs names: Array[String]
    def test_answers(names) #: Hash[String, bool]
      { "::ActionView::TestCase::Behavior" => names.any? { route_name?(_1) }, "::ActiveRecord::TestFixtures" => names.any? { fixture_name?(_1) } }
    end

    # What the method_missing of a library may answer, by the class or the
    # module that has it, for each one whose body is known.
    # @rbs names: Array[String]
    def library_answers(names) #: Hash[String, bool]
      known = test_answers(names).merge(RecordAttributes::OWNER => record_attributes.answers?(names))
      known.merge(ATTACHMENT => blob_answers?(names, known))
    end

    # An attachment of Active Storage hands a name it does not have to its
    # blob (`delegate_missing_to :blob`), and to nothing else.
    ATTACHMENT = "::ActiveStorage::Attachment" #: String
    BLOB = "::ActiveStorage::Blob" #: String
    BLOB_NAMES = /ActiveStorage::(?:Blob|Record)\b|\bclass Blob\b|active_storage_(?:blob|record)\b/ #: Regexp

    # Whether a blob may answer one of the names.
    # @rbs names: Array[String]
    # @rbs known: Hash[String, bool]
    def blob_answers?(names, known) #: bool
      above = @hierarchy.ancestors(BLOB, :instance)
      # Without its signature nothing says what it answers.
      return true unless above.include?(RecordAttributes::OWNER)
      return true if names.any? { |name| @hierarchy.answers?(BLOB, :instance, name) || written_in(name).intersect?(above) }
      return true if @hierarchy.caught_by([BLOB], names.first.to_s, written: written_in("method_missing"), known: known)
      # A text can give it a method_missing by a macro or in a block.
      texts = (@source.ruby_paths + @source.other_paths).reject { _1.end_with?(".rbs", ".md") }.map { @source.text(_1).scrub }
      texts.any? { _1.match?(BLOB_NAMES) } && texts.any? { _1.match?(/delegate_missing_to|method_missing/) }
    end

    # Whether a set of fixtures has the name, which Rails makes of the path of
    # the set's file below a folder that the text may not show.
    # @rbs name: String
    def fixture_name?(name) #: bool
      sets = @fixture_sets ||= @source.project_files.filter_map { |path| "/#{path.delete_suffix(".yml")}".tr("/", "_") if path.end_with?(".yml") }
      return true if sets.any? { _1.end_with?("_#{name}") }
      # A folder of fixtures outside the project, or a set named by hand.
      @own_fixtures = @source.ruby_paths.any? { @source.text(_1).match?(/fixture_(?:paths?|sets|table_names)\b|setup_fixture_accessors/) } if @own_fixtures.nil?
      @own_fixtures == true
    end

    # Whether Rails may answer the name with the helper of a route or of a
    # mounted engine. An engine gives its own name to a mount without `as:`,
    # which the text of its gem shows.
    # @rbs name: String
    def route_name?(name) #: bool
      return true if name == "main_app" || name.end_with?("_path", "_url")
      mounted = @mounted ||= @source.ruby_paths.flat_map do |path|
        next [] unless @source.text(path).include?("mount")
        names = [] #: Array[String?]
        @source.each_visit(path) do |v|
          node = v.node
          next unless node.is_a?(Prism::CallNode) && node.name == :mount
          as = node.arguments&.arguments.to_a.grep(Prism::KeywordHashNode).flat_map(&:compact_child_nodes).find do |one|
            one.is_a?(Prism::AssocNode) && one.key.is_a?(Prism::SymbolNode) && one.key.unescaped == "as"
          end
          value = as.value if as.is_a?(Prism::AssocNode)
          names.concat(as ? [value.is_a?(Prism::SymbolNode) || value.is_a?(Prism::StringNode) ? value.unescaped : nil] : engine_names(node))
        end
        names
      end
      # An inflection of the app says where the underscores of a class's name
      # go, and a scope around the mount writes its own name in front.
      mounted.any? { _1.nil? || name.delete("_").end_with?(_1.delete("_")) }
    end

    # The names that a mount with no `as:` may have, nil among them for any:
    # the one that the engine's file gives it, else its class's.
    # @rbs mount: Prism::CallNode
    def engine_names(mount) #: Array[String?]
      first = mount.arguments&.arguments&.first
      pair = first.elements.first if first.is_a?(Prism::KeywordHashNode)
      engine = pair.is_a?(Prism::AssocNode) ? pair.key : first
      return [nil] unless engine.is_a?(Prism::ConstantPathNode) || engine.is_a?(Prism::ConstantReadNode)
      own = @source.ruby_paths.any? { @source.text(_1).match?(/\b(?:engine_name|railtie_name)\b/) }
      own ? [nil] : Libraries.engine_names(engine.slice.delete_prefix("::")) || [nil]
    end

    # The classes that may stand behind an interface whose method reaches the
    # family, and that have no such method. A call raises on their objects
    # before a rename and after it, as long as nothing gives one the method,
    # so each place that is asked about the family is asked about them too.
    def lacking #: Array[String]
      @lacking ||= begin
        names = target.kind == :instance ? @hierarchy.env.interface_decls.keys.map(&:to_s) : [] #: Array[String]
        rows = (target.kind == :instance && @templates&.apart&.listing(target.name)) || [] #: Array[Apart::Within]
        found = names.filter_map { behind(_1) } + rows.select { @hierarchy.classes?(_1.classes) }.map { standing(_1) }
        found.flat_map { lacking_of(_1) }.uniq.sort
      end
    end

    # The classes that the annotation of an interface with the method names.
    # @rbs interface: String
    def behind(interface) #: Hierarchy::Implementers?
      found = @hierarchy.implementers(interface)
      found if found && found.problem.nil? && @hierarchy.interface_answers?(interface, target.name)
    end

    # @rbs found: Hierarchy::Implementers
    def lacking_of(found) #: Array[String]
      return [] if (reached_through(found, target.name) & one_method).empty?
      found.classes.select { @hierarchy.answered(_1, target.name).nil? }
    end

    # The first class without the method behind an interface that the call
    # goes through.
    # @rbs decls: Array[String]
    def lacking_behind(decls) #: String?
      return if lacking.empty?
      decls.each do |decl|
        interface = decl.split(/[#.]/).first.to_s
        found = behind(interface) if @hierarchy.interface?(interface)
        first = lacking_of(found).first if found
        return first if first
      end
      nil
    end

    # Says what keeps a record without the method from answering the name.
    # @rbs classes: Array[String]
    # @rbs name: String
    # @rbs at: String
    def assume_no_attribute(classes, name, at) #: void
      silent = classes.find { |c| !@hierarchy.answers?(c, :instance, name) && @hierarchy.ancestors(c, :instance).include?(RecordAttributes::OWNER) } or return
      reason = "#{silent} may stand #{at} and has no method #{name}; #{RecordAttributes::PREMISE}"
      assume("", 0, reason) if @assumptions.none? { _1.reason == reason }
    end

    # @rbs found: Hierarchy::Implementers
    # @rbs name: String
    def implementers_verdict(found, name) #: [Symbol, String?, String?]
      reached = reached_through(found, name)
      at = found.interface.empty? ? "at the call" : "behind the interface #{found.interface}"
      silent = found.classes.find { |c| @hierarchy.answered(c, name).nil? && written_in(name).intersect?(@hierarchy.ancestors(c, :instance)) }
      if silent
        return [:refused, "#{silent} may stand #{at}, and the project's Ruby gives it a method #{name} that no RBS declares",
          "declare the method in the RBS of #{silent}"]
      end
      inside = reached & one_method
      if inside.any? && (caught = @hierarchy.caught_by(found.classes, name, written: written_in("method_missing"), known: library_answers([name, new_name])))
        return [:refused, "#{caught} may stand #{at}, has no method #{name}, and may answer it in its method_missing",
          "declare the method in the RBS of #{caught}, or give the receiver a class type"]
      end
      assume_no_attribute(found.classes, name, at) if inside.any?
      # Such an object raised at the call, and would answer it now.
      taken = inside.any? && found.classes.find { |c| @hierarchy.answered(c, name).nil? && (@hierarchy.answers?(c, :instance, new_name) || written_in(new_name).intersect?(@hierarchy.ancestors(c, :instance))) }
      if taken
        return [:refused, "#{taken} may stand #{at}, has no method #{name}, and answers #{new_name}", "choose another name"]
      end
      if inside.empty?
        [:left, nil, nil]
      elsif inside.size < reached.size && found.interface.empty?
        [:refused, "the call stands on an object of #{found.classes.join(" or ")}, and reaches #{inside.join(", ")} and also #{(reached - inside).join(", ")}", "rename the methods of these classes by hand together"]
      elsif inside.size < reached.size
        [:refused, "the interface #{found.interface} #{found.file.empty? ? "fits" : "lists"} #{found.classes.join(", ")}, and a call through it reaches #{inside.join(", ")} and also #{(reached - inside).join(", ")}",
         found.file.empty? ? "give the receiver a class type, or run tydy refs #{found.interface}##{name} to check every matching class and the assumptions before renaming the interface" : "inspect the whole family with tydy refs #{found.interface}##{name} before renaming the interface method and its implementations together"]
      else
        [:reaches, nil, nil]
      end
    end

    # A receiver can be untyped because the preceding send failed, even
    # when the local and both methods already have signatures.
    # @rbs call: Calls::Call
    def receiver_diagnostic(call) #: String?
      return unless call.kind == "untyped" && !call.built? && @source.ruby_paths.include?(call.path)
      finish = call.data["end"] or return
      prefixes = @calls.prefix_calls(call).select { !_1.built? && %w[no_method error].include?(_1.kind) }
      return if prefixes.empty?

      at = @source.offset(call.path, call.line, call.column)
      nodes = @source.visits_at(call.path, at).map(&:node).grep(Prism::CallNode).select do |node|
        node.name.to_s == call.name && node.location.end_line == finish["line"] && node.location.end_character_column == finish["column"]
      end
      return unless nodes.one?
      inner = nodes.fetch(0).receiver
      return unless inner.is_a?(Prism::CallNode) && inner.location.start_offset == at
      found = prefixes.select do |prefix|
        prefix.name == inner.name.to_s && prefix.data.dig("end", "line") == inner.location.end_line &&
          prefix.data.dig("end", "column") == inner.location.end_character_column
      end
      unresolved_hint(found.fetch(0)) if found.one?
    end

    # @rbs call: Calls::Call
    def lost_hint(call) #: String
      hint = receiver_diagnostic(call)
      return hint if hint
      link = call.lost_at or return "give the receiver a type"
      ctx = link["context"] || {}
      where = [ctx["class_name"], ctx["method_name"]].compact.join("#")
      at = "#{link["node"]} at line #{link.dig("start", "line")}"
      at += " in #{where}" unless where.empty?
      case link["node"]
      when "ivar"
        link["in_type_env"] == false ? "the type is lost at #{at}: declare the instance variable in the class's RBS" : "the type is lost at #{at}"
      when "lvar"
        parameter_hint(call, link, where) || "the type is lost at #{at}: annotate the assignment with `#: Type`"
      when "send", "csend"
        "the type is lost at #{at}: give the method it calls a signature that returns a type"
      else
        "the type is lost at #{at}"
      end
    end

    # @rbs scope: Prism::Node
    def scope_locals(scope) #: Array[Symbol]
      case scope
      when Prism::DefNode, Prism::BlockNode, Prism::LambdaNode then scope.locals
      else Array(nil)
      end
    end

    # A local that is a parameter gets its type from the signature of its
    # method, or from the method that yields to its block.
    # @rbs call: Calls::Call
    # @rbs link: Hash[String, untyped]
    # @rbs where: String
    def parameter_hint(call, link, where) #: String?
      at = @source.offset(call.path, link.dig("start", "line").to_i, link.dig("start", "column").to_i)
      visit = @source.visits_at(call.path, at).find { _1.node.is_a?(Prism::LocalVariableReadNode) } or return nil
      name = visit.node.name
      visit.scopes.reverse_each do |scope|
        # The default does not tell us the type of a value already bound.
        if scope.is_a?(Prism::DefNode) && (body = scope.body).is_a?(Prism::StatementsNode)
          assignment = body.body.reverse.find do |part|
            (part.is_a?(Prism::LocalVariableOrWriteNode) || part.is_a?(Prism::LocalVariableAndWriteNode)) &&
              part.name == name && part.location.end_offset <= at
          end
          if assignment
            return "check both values of #{name}: the conditional assignment at line #{assignment.location.start_line} can keep the previous value"
          end
        end
        params = scope.is_a?(Prism::DefNode) || scope.is_a?(Prism::BlockNode) ? scope.parameters : nil
        next unless params && parameter_names(params).include?(name)
        return scope.is_a?(Prism::DefNode) ? "the parameter #{name} of #{where} is untyped in its signature: give it a type" : "the block parameter #{name} gets no type from the method that yields it: annotate the block or give that method a signature"
      end
      nil
    end

    # The names a parameter list binds.
    # @rbs node: Prism::Node
    def parameter_names(node) #: Array[Symbol]
      case node
      when Prism::NumberedParametersNode
        (1..node.maximum).map { |index| :"_#{index}" }
      when Prism::RequiredParameterNode, Prism::OptionalParameterNode, Prism::RequiredKeywordParameterNode,
           Prism::OptionalKeywordParameterNode
        [node.name]
      when Prism::RestParameterNode, Prism::KeywordRestParameterNode, Prism::BlockParameterNode
        name = node.name
        name ? [name] : []
      else
        node.compact_child_nodes.flat_map { parameter_names(_1) }
      end
    end

    # @rbs call: Calls::Call
    def rewrite_call(call) #: void
      at = @source.offset(call.path, call.line, call.column)
      matches = @source.visits_at(call.path, at).select do |v|
        n = v.node
        n.respond_to?(:message_loc) && n.message_loc&.slice == target.bare
      end
      # In text.text the calls start together but can reach different owners.
      # Older calls documents lack the end position, so never guess from order.
      if matches.size > 1
        if (finish = call.data["end"])
          last = @source.offset(call.path, finish["line"].to_i, finish["column"].to_i)
          matches = matches.select { _1.node.location.end_offset == last }
        end
        unless matches.size == 1
          return refuse(call.path, call.line, "calls named #{target.bare} start together and the checker did not distinguish them",
            "regenerate the calls JSON with end positions or split the chain")
        end
      end
      if !matches.empty?
        visit = matches.fetch(0)
        loc = visit.node.message_loc
        edit(call.path, loc, new_bare, "call") if loc
        capture_check(call, visit)
      else
        refuse(call.path, call.line, "a typed call with no name in the source to rewrite", "rename this call by hand")
      end
    end

    # A call without a receiver would call a local variable of the new name.
    # @rbs call: Calls::Call
    # @rbs v: Source::Visit
    def capture_check(call, v) #: void
      node = v.node
      return unless node.is_a?(Prism::CallNode) && node.receiver.nil?
      locals = v.scopes.flat_map { scope_locals(_1) }
      return unless locals.include?(new_bare.to_sym)
      refuse(call.path, call.line, "the call has no receiver and a local variable is named #{new_bare}", "choose another name")
    end

    # Definitions, members, and literals in Ruby files.
    def plan_ruby #: void
      untyped = @calls.untyped_paths
      unread = @source.ruby_paths - @calls.ruby_paths
      # Members first: a file read earlier may build the object by keyword.
      @source.ruby_paths.each do |path|
        @source.marks(path).each do |v|
          n = v.node
          if n.is_a?(Prism::ClassNode)
            owner = qualify(v, n.constant_path.slice)
            check_subclass(path, v, owner, n.superclass)
            member_definitions(path, n.superclass, owner)
          end
          member_definitions(path, n.value, qualify(v, n.name.to_s)) if n.is_a?(Prism::ConstantWriteNode)
        end
      end
      @source.ruby_paths.each do |path|
        checked = !untyped.include?(path) && !unread.include?(path)
        @source.marks(path).each { ruby_node(path, _1, checked) }
      end
      forwarded
    end

    # The first missing edge is enough to lose an entire branch of possible
    # receivers. Even an empty subclass may have a child that intercepts a call.
    # Consider enclosing namespaces as well as top-level constants.
    # @rbs path: String
    # @rbs v: Source::Visit
    # @rbs owner: String
    # @rbs parent: Prism::Node?
    def check_subclass(path, v, owner, parent) #: void
      parent = @source.ungroup(parent)
      return unless parent.is_a?(Prism::ConstantReadNode) || parent.is_a?(Prism::ConstantPathNode)
      name = parent.full_name
      scope = v.owner == "::Object" || name.start_with?("::") ? "" : v.owner
      loop do
        candidate = scope + "::" + name.delete_prefix("::")
        if !@forwarding_hosts.empty? && possible_forwarding_alias?(candidate)
          refuse(path, parent.location.start_line, "#{owner} may inherit from a forwarding class through #{candidate}",
            "check the constant assignment before renaming by hand")
          return
        end
        if (@receivers.include?(candidate) || lacking.include?(candidate) || @forwarding_hosts.include?(candidate)) && !@hierarchy.under?(owner, candidate)
          refuse(path, parent.location.start_line,
            "#{owner} may inherit from #{candidate} but is missing from its RBS descendants",
            "declare the subclass and its superclass in RBS and check the file")
          return
        end
        # Stop at the first enclosing constant declared in RBS, matching Ruby's
        # lexical lookup so an inner class shadows an outer one of the same name.
        type_name = RBS::TypeName.parse(candidate)
        return if @hierarchy.env.class_decls.key?(type_name) ||
          @hierarchy.env.class_alias_decls.key?(type_name) ||
          @hierarchy.env.constant_decls.key?(type_name)
        break if scope.empty?
        scope = scope.rpartition("::").first
      end
    rescue Prism::ConstantPathNode::DynamicPartsInConstantPathError, Prism::ConstantPathNode::MissingNodesInConstantPathError
      # A computed parent cannot be matched to a named RBS class here.
      return
    end

    # ActionMailer::Base passes a class-level call to the instance method of
    # that name from its own method_missing, in a gem the project does not
    # hold. The sign left in the project is an RBS that declares the
    # class-level method with no def behind it.
    def forwarded #: void
      return unless target.kind == :instance
      @owners.each do |owner|
        singleton = Target.parse("#{owner}.#{target.name}")
        next if one_method.include?(singleton.to_s) || @twins.key?(singleton.to_s) || @singleton_defs.include?(owner)
        next unless @hierarchy.declares_itself?(owner, singleton)
        refuse("", 0, "the RBS declares #{singleton} and no def in the project makes it, so a library may pass it to the instance method", "change it by hand, with the class-level calls")
      end
    end

    # Action Mailer answers the class-level call `Mailer.name` from its own
    # method_missing by running the action `Mailer#name`, so the two are
    # one method for a rename. tydy takes them as one only where the
    # signature says so with `%a{mailer_action: ...}`, never from equal
    # names alone; the class-level method is then renamed with the action.
    def plan_mailer_actions #: void
      if target.kind == :singleton
        if @hierarchy.mailer_action(target.owner, target.name)
          refuse("", 0, "#{target} is the class-level call of the mailer action #{target.owner}##{target.name}",
            "rename #{target.owner}##{target.name}, and the class-level calls follow it")
        end
        return
      end
      return unless @mailer_actions
      @receivers.each do |owner|
        found = @hierarchy.mailer_action(owner, target.name) or next
        problem = found.problem
        next refuse(relative(found.file), found.line, problem, "correct the annotation") if problem
        @twins["#{owner}.#{target.name}"] = found
      end
    end

    # Rails renders a mailer action's template by the action's name, from
    # the first view prefix that holds one, and reads the mail's subject
    # and the lazy keys of its templates under `<mailer scope>.<action>`.
    # A rename that left them would raise MissingTemplate or change the
    # mail, so the action's own views move with it, and whatever else
    # finds them by the action's name stops the rename.
    def plan_mailer_views #: void
      # A parent mailer whose action is renamed too moves its own views.
      renamed = @twins.values.map { _1.prefixes.first }
      @twins.each_value do |action|
        if @singleton_defs.include?(action.owner)
          refuse(relative(action.file), action.line, "the project defines #{action.owner}.#{target.name} with a def, so Action Mailer does not answer the class-level call",
            "remove the def or the annotation")
        end
        own, *inherited = action.prefixes
        (inherited - renamed).each do |prefix|
          view = views(prefix, target.name).first or next
          refuse(view, 0, "#{view} is the template of #{target.name} for every mailer that inherits the #{prefix} views", "move it by hand")
        end
        views(own.to_s, target.name).each do |from|
          @moves << [from, File.join(File.dirname(from), new_name + File.basename(from).delete_prefix(target.name))]
        end
        taken = views(own.to_s, new_name).first
        refuse(taken, 0, "#{taken} already exists, and Rails would render it for the renamed action", "choose another name") if taken
        locale_keys(own.to_s)
        named_views(own.to_s)
      end
      @moves.uniq!
    end

    # The views of the action `name` under one prefix, as Rails names them
    # (`welcome.text.erb`, `welcome.html+phone.erb`).
    # @rbs prefix: String
    # @rbs name: String
    def views(prefix, name) #: Array[String]
      Dir.glob(File.join(File.expand_path(@source.root), "app/views", prefix, "*")).filter_map do |full|
        relative(full) if File.file?(full) && File.basename(full).start_with?("#{name}.")
      end.sort
    end

    # A locale file that may hold the subject of the mail, or a lazy key of
    # its template, under the mailer's scope and the action's name.
    # @rbs prefix: String
    def locale_keys(prefix) #: void
      scope = prefix.split("/").last.to_s
      key = ->(name) { /^\s*["']?#{Regexp.escape(name)}["']?\s*:/ }
      Dir.glob(File.join(File.expand_path(@source.root), "config/locales/**/*.{yml,yaml,rb}")).sort.each do |full|
        text = File.read(full, encoding: "UTF-8").scrub
        next unless text.match?(key.(scope)) && text.match?(key.(target.name))
        refuse(relative(full), 0, "#{relative(full)} may hold keys under #{prefix.tr("/", ".")}.#{target.name} (the mail's subject or a lazy key of its template), which Rails reads by the action's name",
          "move the keys by hand")
      end
    end

    # A file that names the action's template by its path, or chooses
    # templates or view paths by name, which tydy does not follow.
    # @rbs prefix: String
    def named_views(prefix) #: void
      path = /["':]#{Regexp.escape(prefix)}\/#{Regexp.escape(target.name)}\b/
      chooser = /\b(?:template_name|template_path|prepend_view_path|append_view_path|view_paths\s*=)/
      files = @source.ruby_paths | Dir.glob(File.join(File.expand_path(@source.root), "app/views/**/*")).select { File.file?(_1) }.map { relative(_1) }
      files.sort.each do |file|
        text = File.read(File.join(@source.root, file), encoding: "UTF-8").scrub
        if text.match?(path)
          refuse(file, 0, "#{file} names the template #{prefix}/#{target.name} by its path", "change it by hand")
        elsif text.match?(chooser)
          refuse(file, 0, "#{file} chooses a template or a view path by name, which tydy does not follow", "rename the action by hand")
        end
      end
    end

    # A nested class can return its final statement to the caller, as
    # can a class_methods block. Neither returns earlier declarations. The
    # last one of a class_methods block is discarded with the call where
    # the call is ActiveSupport's, which only returns it.
    # @rbs path: String
    # @rbs node: Prism::Node
    def discarded_declaration?(path, node) #: bool
      root = @source.tree(path).value
      return true if direct_statement?(root, node)

      @source.marks(path).any? do |visit|
        outer = visit.node
        body = case outer
        when Prism::ClassNode, Prism::ModuleNode, Prism::SingletonClassNode
          outer.body
        when Prism::CallNode
          next false unless outer.name == :class_methods && outer.receiver.nil?
          block = outer.block
          block.body if block.is_a?(Prism::BlockNode)
        end
        next false unless body.is_a?(Prism::StatementsNode) && body.body.include?(node)
        next true unless body.body.last.equal?(node)
        outer.is_a?(Prism::CallNode) && concern_blocks.dropped?(path, outer) && discarded_declaration?(path, outer)
      end
    end

    # @rbs return: ConcernBlocks
    def concern_blocks = @concern_blocks ||= ConcernBlocks.new(@source, @calls)

    # Declarations return names. Allow a direct declaration or a
    # visibility modifier used as a statement, e.g. private def foo.
    # @rbs path: String
    # @rbs definition: Prism::DefNode | Prism::CallNode
    def standalone_definition?(path, definition) #: bool
      return true if discarded_declaration?(path, definition)

      @source.marks(path).any? do |visit|
        call = visit.node
        call.is_a?(Prism::CallNode) && call.receiver.nil? && VISIBILITY.include?(call.name) &&
          (definition.is_a?(Prism::DefNode) || call.location.start_line == definition.location.start_line) &&
          call.arguments&.arguments == [definition] && discarded_declaration?(path, call)
      end
    end

    # A def in a branch may never run, even if the branch surrounds the
    # whole class. Follow only statements directly in the enclosing bodies.
    # @rbs node: Prism::Node?
    # @rbs definition: Prism::Node
    def direct_statement?(node, definition) #: bool
      case node
      when Prism::ProgramNode then direct_statement?(node.statements, definition)
      when Prism::StatementsNode then node.body.any? { direct_statement?(_1, definition) }
      when Prism::ClassNode, Prism::ModuleNode, Prism::SingletonClassNode then direct_statement?(node.body, definition)
      else node.equal?(definition)
      end
    end

    # @rbs path: String
    # @rbs v: Source::Visit
    # @rbs checked: bool
    def ruby_node(path, v, checked) #: void
      n = v.node
      object_methods.find(path, v).each { |f| f.fix ? refuse(path, f.line, f.reason, f.fix) : assume(path, f.line, f.reason) }
      case n
      when Prism::DefNode
        line = n.location.start_line
        if n.name.to_s == "method_missing" && @owners.include?(v.owner)
          refuse(path, line, "#{v.owner} defines method_missing, which may answer the old name", "rename by hand")
        end
        # ActionMailer passes a class-level call to the instance method of
        # that name through self.method_missing, and the RBS then declares
        # the class-level method with no def behind it.
        if n.name.to_s == "method_missing" && (v.singleton || n.receiver) && target.kind == :instance && @owners.any? { @hierarchy.under?(_1, v.owner) }
          refuse(path, line, "#{v.owner}.method_missing may pass a class-level call of #{target.name} to the instance method", "rename by hand, with the class-level calls")
        end
        # Reopening a class outside the Steepfile can introduce a method
        # that neither the RBS nor the before/after diagnostics mention.
        kind = (v.singleton || n.receiver) ? :singleton : :instance
        if n.name.to_s == new_name && kind == target.kind && @receivers.include?(v.owner) &&
            (n.receiver.nil? || n.receiver.is_a?(Prism::SelfNode)) && !@hierarchy.answers?(v.owner, target.kind, new_name)
          refuse(path, line, "#{v.owner}#{target.separator}#{new_name} already exists in Ruby", "choose another name")
        end
        return unless n.name.to_s == target.name
        # Ruby defines a def in a block on whatever class the block runs in
        # (`included do`, `Module.new do`), which the nesting does not say.
        if @owners.include?(v.owner) && v.scopes.any? { _1.is_a?(Prism::BlockNode) || _1.is_a?(Prism::LambdaNode) }
          return refuse(path, line, "def #{n.name} is inside a block, which may define it on another class or module", "move the def out of the block, or change it by hand")
        end
        @singleton_defs << v.owner if kind == :singleton
        both = ["#{v.owner}##{n.name}", "#{v.owner}.#{n.name}"]
        # `def self?.x` in the RBS makes the two one family; two separate
        # declarations would leave one behind.
        if module_functions(path).include?(n.location.start_offset) && @owners.include?(v.owner) && !(both - @family).empty?
          return refuse(path, line, "module_function makes #{n.name} an instance method and a module method from one def, and the RBS declares them apart", "declare it with def self?.#{n.name} in the RBS")
        end
        return unless kind == target.kind
        if @owners.include?(v.owner)
          unless standalone_definition?(path, n)
            return refuse(path, line, "def #{target.name} returns its name, which the enclosing expression may use", "write the definition as a separate statement")
          end
          edit(path, n.name_loc, new_name, "def")
        elsif !checked && unread.helper?(path, v)
          assume(path, line, "def #{target.name} of #{v.owner}, in a file the type checker did not read, is a method the class calls on itself")
        elsif !checked
          refuse(path, line, "def #{target.name} in a file the type checker did not read", "add the file to the Steepfile's check")
        elsif @receivers.include?(v.owner) && !direct_statement?(@source.tree(path).value, n)
          refuse(path, line, "the override of #{target} in #{v.owner} may not run, leaving calls to the old name", "define the override unconditionally or rename by hand")
        elsif @receivers.include?(v.owner) && n.breadth_first_search { _1.is_a?(Prism::SuperNode) || _1.is_a?(Prism::ForwardingSuperNode) }
          # The RBS shows this def only as an interface's member or not at
          # all, so it is not in the family and would keep the old name.
          refuse(path, line, "def #{target.name} of #{v.owner} calls #{target} by super, and the RBS of #{v.owner} does not declare it", "declare #{target.name} in the RBS of #{v.owner}")
        end
      when Prism::DefinedNode
        # The checker can omit these expressions entirely. A probe of
        # the destination can also change, from absent to present.
        observed = n.value.breadth_first_search do |node|
          node.is_a?(Prism::CallNode) && (names.include?(node.name.to_s) || node.name.to_s == new_name)
        end
        if observed.is_a?(Prism::CallNode)
          refuse(path, observed.location.start_line, "defined? observes whether #{observed.name} exists",
            "keep the method name or update the availability check by hand")
        end
      when Prism::AliasMethodNode
        line = n.location.start_line
        [n.new_name, n.old_name].each do |name|
          next unless name.is_a?(Prism::SymbolNode) && names.include?(name.unescaped.to_s)
          # In a class of the family the alias names the target there, so
          # it is renamed with it; elsewhere it may name another method.
          text = literal_text(name)
          if text && target.kind == :instance && @owners.include?(v.owner) && name.value_loc
            edit(path, name.value_loc, text, "alias")
            note_member(path, name.location.start_offset)
          else
            refuse(path, line, "alias names the method", "rename the alias by hand")
          end
        end
      when Prism::CallTargetNode
        if n.name.to_s == target.name && !reported_call?(path, n, n.name)
          refuse(path, n.location.start_line, "the checker did not report the assignment to #{n.name}",
            "write the assignment separately")
        end
      when Prism::CallOperatorWriteNode, Prism::CallOrWriteNode, Prism::CallAndWriteNode
        if n.read_name.to_s == target.bare && !reported_call?(path, n, target.name.to_sym)
          refuse(path, n.location.start_line, "#{n.slice.lines.first.to_s.strip} calls #{target.bare} and #{target.bare}= by one name",
            "write the read and the write out first, as in `item.#{target.bare} = item.#{target.bare} + 1`")
        end
      when Prism::CallNode
        ruby_call(path, v, n, checked)
      when Prism::HashPatternNode
        n.elements.each do |e|
          next unless e.is_a?(Prism::AssocNode) && e.key.is_a?(Prism::SymbolNode) && e.key.unescaped == target.bare && member?
          refuse(path, e.location.start_line, "a pattern reads the member #{target.bare} by name, and the type checker does not check patterns", "rename the key by hand")
        end
      when Prism::SymbolNode, Prism::StringNode
        literal(path, v, n, checked)
      end
    end

    # @rbs v: Source::Visit
    # @rbs name: String
    def qualify(v, name) #: String
      return name if name.start_with?("::")
      v.owner == "::Object" ? "::#{name}" : "#{v.owner}::#{name}"
    end

    # `Data.define(:a, :b)` and `Struct.new(:a)` define readers.
    # @rbs path: String
    # @rbs value: Prism::Node?
    # @rbs owner: String
    def member_definitions(path, value, owner) #: void
      return unless value.is_a?(Prism::CallNode) && %i[define new].include?(value.name)
      return unless value.receiver && %w[Data Struct ::Data ::Struct].include?(value.receiver.slice)
      Array(value.arguments&.arguments).each do |a|
        next unless a.is_a?(Prism::SymbolNode) && a.unescaped == target.bare
        note_member(path, a.location.start_offset)
        next unless @owners.include?(owner) && target.kind == :instance
        if value.receiver.slice.end_with?("Struct") || target.name.end_with?("=")
          refuse(path, a.location.start_line, "a Struct member is a reader and a writer together", "rename the member by hand")
        else
          loc = a.value_loc
          edit(path, loc, new_bare, "member") if loc
          @member = true
          unless @members
            refuse(path, a.location.start_line, "#{target.bare} is a member, and to_h, members, inspect, and pattern matching show its name",
              "pass --members if no code reads the member's name; the rename is then checked, not proven")
          end
        end
      end
    end

    # @rbs path: String
    # @rbs offset: Integer
    def note_member(path, offset) #: void
      @member_symbols[path] = Array(@member_symbols[path]) + [offset]
    end

    # A private method is called with no receiver or with `self.`, so a call
    # on another receiver in a file the type checker did not read cannot
    # reach it, and a literal there reaches it only through a dispatching
    # call, which `dispatch_parent` finds without the type checker.
    def private? #: bool
      @private = @hierarchy.private?(target, @owners) if @private.nil?
      @private == true
    end

    def run_time_names #: RunTimeName
      @run_time_names ||= RunTimeName.new(@source, @calls, @hierarchy)
    end

    def object_methods #: ObjectMethods
      @object_methods ||= ObjectMethods.new(@source, @hierarchy, run_time_names, family: @family, target: target, new_name: new_name, lacking: lacking)
    end

    def given_methods #: GivenMethods
      GivenMethods.new(@source, @hierarchy, run_time_names, evaluated, owners: @owners, lacking: lacking, target: target, new_name: new_name, delegates: @delegates)
    end

    # What gives one of the classes a method that its RBS does not say.
    def check_given_methods #: void
      given_methods.find.each do |path, f|
        # ObjectMethods says the same of a module that one object is given.
        next if f.reason.include?("mixes in a module that the text does not name") && @assumptions.any? { _1.path == path && _1.line == f.line && _1.reason.end_with?("a module the source does not name") }
        f.fix ? refuse(path, f.line, f.reason, f.fix) : assume(path, f.line, f.reason)
      end
    end

    def member? #: bool
      @member == true
    end

    # A send can forward its remaining arguments to another send. A
    # predicate observes the name once and does not forward the flag.
    SENDS = %w[send public_send __send__ try try!].freeze #: Array[String]
    CAPTURES = %w[method public_method instance_method public_instance_method].freeze #: Array[String]
    PROBES = %w[respond_to? method_defined? public_method_defined? protected_method_defined? private_method_defined?].freeze #: Array[String]
    LOOKUPS = (SENDS + CAPTURES + PROBES).freeze #: Array[String]

    METHOD_LISTS = %i[methods public_methods private_methods protected_methods singleton_methods
                      instance_methods public_instance_methods private_instance_methods protected_instance_methods].freeze #: Array[Symbol]
    LIST_QUERIES = %i[include? member? index rindex find_index count grep grep_v any? all? none? one?
                      intersect? & - | intersection difference union == != === eql? equal? <=>].freeze #: Array[Symbol]

    # Testing membership observes both the disappearance of the old name
    # and the appearance of the new one. A local may hold either operand.
    # @rbs path: String
    # @rbs call: Prism::CallNode
    def method_list_query(path, call) #: void
      return unless LIST_QUERIES.include?(call.name) && call.receiver && call.arguments
      return unless @source.text(path).include?("methods")
      operands = [call.receiver, *call.arguments.arguments] #: Array[Prism::Node]
      # A list can occur on either side of a comparison or set operation.
      # Follow block parameters too, as in methods.any? { |m| m == :size }.
      operands.each_with_index do |operand, i|
        candidates = [operand] #: Array[Prism::Node]
        calls = @source.value_calls(path, candidates, chain: true, dispatch: true)
        next unless calls.any? { METHOD_LISTS.include?(_1.name) }
        operands.each_with_index do |other, j|
          next if i == j
          @source.dispatch_values(path, other).each do |value|
            next unless value.is_a?(Prism::SymbolNode) || value.is_a?(Prism::StringNode)
            next unless value.unescaped == target.name || value.unescaped == new_name
            return refuse(path, call.location.start_line, "the method list is tested for #{value.unescaped}",
              "check which method names the list must expose before renaming")
          end
        end
      end
    end

    # A typed file may still have whole subtrees with no calls, for
    # example a pattern arm skipped by Steep. A call elsewhere on the
    # line, or a shorter call in the same chain, does not cover this one.
    # @rbs path: String
    # @rbs node: Prism::Node
    # @rbs name: Symbol
    def reported_call?(path, node, name) #: bool
      loc = node.location
      @calls.named(name.to_s).any? do |call|
        next false if call.built? || call.path != path || call.line != loc.start_line
        next false unless @source.offset(path, call.line, call.column) == loc.start_offset
        same = @source.visits_at(path, loc.start_offset).count do |visit|
          other = visit.node
          other.equal?(node) || (other.is_a?(Prism::CallNode) && other.name == name)
        end
        next true if same == 1
        finish = call.data["end"]
        next false unless finish
        @source.offset(path, finish["line"].to_i, finish["column"].to_i) == loc.end_offset
      end
    end

    # @rbs path: String
    # @rbs v: Source::Visit
    # @rbs n: Prism::CallNode
    # @rbs checked: bool
    def ruby_call(path, v, n, checked) #: void
      if checked && n.name.to_s == target.name && !reported_call?(path, n, n.name)
        refuse(path, n.location.start_line, "the checker did not report the call to #{n.name}, which may reach #{target}",
          "rewrite the expression so the checker sees the call, or rename by hand")
      end
      method_list_query(path, n)
      # A scope defines a class method and relation methods together. The
      # literal is a definition, even when the checker only sees the calls.
      if n.name == :scope && (first = n.arguments&.arguments&.first) &&
          (first.is_a?(Prism::SymbolNode) || first.is_a?(Prism::StringNode)) &&
          (names.include?(first.unescaped) || first.unescaped == new_name)
        refuse(path, first.location.start_line, "scope defines #{first.unescaped} on the model and its relations",
          "rename the scope and its calls together by hand, then regenerate the signatures")
      end
      # Generated signatures can give the forwarding class its own method
      # declaration. A call typed to that declaration can reach the target.
      if n.name == :delegate_missing_to && target.kind == :instance && !@owners.include?(v.owner) &&
          @hierarchy.answers?(v.owner, :instance, target.name)
        refuse(path, n.location.start_line, "#{v.owner} declares #{target.name} and delegate_missing_to may forward it to #{target}",
          "check the delegated calls by hand and regenerate the forwarding class's signatures")
      end
      if !checked && names.include?(n.name.to_s) && !(private? && n.receiver && !n.receiver.is_a?(Prism::SelfNode))
        unread_call(path, v, n)
      end
      args = Array(n.arguments&.arguments)
      # The enumerator invokes the selected method later, even if private.
      # A matching old literal is handled by dispatch_parent below.
      dispatch = n.name.to_s
      forwarded = args
      index = 0
      while LOOKUPS.include?(dispatch)
        key = dispatch_argument(forwarded[index])
        while key.is_a?(Prism::SplatNode) && (array = dispatch_argument(key.expression)).is_a?(Prism::ArrayNode)
          forwarded = forwarded.take(index) + array.elements + forwarded.drop(index + 1)
          key = dispatch_argument(forwarded[index])
        end
        if CAPTURES.include?(dispatch)
          # A lookup can start succeeding under the destination name.
          # Only an old literal passed directly goes through named_call.
          # A captured dispatcher can receive its arguments elsewhere.
          if key.is_a?(Prism::SymbolNode) || key.is_a?(Prism::StringNode)
            if LOOKUPS.include?(key.unescaped) || %w[to_enum enum_for].include?(key.unescaped)
              refuse(path, n.location.start_line, "#{dispatch} captures #{key.unescaped} for later dispatch",
                "call the dispatcher directly with an explicit method name")
            elsif key.unescaped == new_name || (names.include?(key.unescaped) && !key.equal?(args.first))
              refuse(path, n.location.start_line, "#{dispatch} looks up #{key.unescaped}, which the rename can change",
                "use a direct call to the old method or choose another destination")
            end
          elsif forwarded[index]
            refuse(path, n.location.start_line, "#{dispatch} looks up a method by a computed name",
              "use an explicit method name so the lookup can be checked")
          end
          break
        end
        unless key.is_a?(Prism::SymbolNode) || key.is_a?(Prism::StringNode)
          # The ordinary runtime-name check sees only the outer selector.
          # An implicit receiver can inherit through a computed superclass
          # or an include missing from RBS. Treat it like an explicit one.
          if forwarded[index] && PROBES.include?(dispatch)
            refuse(path, n.location.start_line, "#{dispatch} checks a computed method name that the rename can change",
              "use a literal name so the method check can be verified")
          elsif forwarded[index] && (index.positive? || dispatch == "try!")
            refuse(path, n.location.start_line, "#{dispatch} receives a computed method name",
              "use a direct call with an explicit method name")
          end
          break
        end
        # A missing destination may be intentional, for example when
        # rescuing NoMethodError or guarding a fallback with respond_to?.
        if key.unescaped == new_name || (names.include?(key.unescaped) && !key.equal?(args.first))
          refuse(path, n.location.start_line, "#{dispatch} can observe the rename through #{key.unescaped}",
            "choose a different destination or call the original method directly")
          break
        end
        break if PROBES.include?(dispatch)
        dispatch = key.unescaped
        index += 1
      end
      if dispatch == "to_enum" || dispatch == "enum_for"
        selector = forwarded[index]
        unsafe = case selector
        when nil then names.include?("each") || new_name == "each"
        when Prism::SymbolNode, Prism::StringNode then selector.unescaped == new_name || (index.positive? && names.include?(selector.unescaped))
        else true
        end
        if unsafe
          refuse(path, n.location.start_line, "#{dispatch} may invoke the old or new name when enumerated",
            "use an explicit method name that the rename does not affect")
        end
      end
      if %i[attr_reader attr_writer attr_accessor].include?(n.name) && n.receiver.nil?
        args.each do |a|
          next unless (a.is_a?(Prism::SymbolNode) || a.is_a?(Prism::StringNode)) && a.unescaped == target.bare
          note_member(path, a.location.start_offset)
          next unless @owners.include?(v.owner) && (v.singleton ? :singleton : :instance) == target.kind
          writer = target.name.end_with?("=")
          # The other half of a pair written as two calls is another method.
          next if n.name == (writer ? :attr_reader : :attr_writer)
          plan_attribute(path, n, args, a)
        end
      end
      if (Source::DISPATCH.include?(n.name) || n.name.to_s.start_with?("instance_variable")) && args.first && !args.first.is_a?(Prism::SymbolNode) && !args.first.is_a?(Prism::StringNode) && %i[send public_send __send__ try].include?(n.name) && !ordinary_try?(path, n) &&
         run_time_names.may_reach?(path, v, n, spellings: names | [new_name, new_bare], owners: @owners, kind: target.kind, forwarders: @forwarders)
        # A chain can start on an earlier line. Two sends on one line
        # also need distinct locations before identical blockers are folded.
        loc = n.message_loc || n.location
        reason = "#{n.name} names a method at run time"
        literal = @source.dispatch_values(path, args.first).any? do |value|
          (value.is_a?(Prism::SymbolNode) || value.is_a?(Prism::StringNode)) &&
            (names.include?(value.unescaped) || value.unescaped == new_name)
        end
        # Direct callers may supply known names without exhausting all
        # possible selectors. Only a matching known name proves a hit.
        known = run_time_names.values(path, v, args.first, exact: true)
        hit = known && (names | [new_name, new_bare]).any? { |s| known.any? { _1.match?(s) } }
        if @strict || literal || hit || run_time_names.indirect_selector?(path, v, args.first)
          refuse(path, loc.start_line, reason,
            "check the receiver and possible method names at column #{loc.start_character_column + 1} before renaming")
        else
          assume(path, loc.start_line, reason)
        end
      end
      keyword_labels(path, n) if member?
      return unless n.block.is_a?(Prism::BlockArgumentNode)
      symbol = n.block.expression
      while symbol.is_a?(Prism::ParenthesesNode)
        body = symbol.body
        symbol = body.is_a?(Prism::StatementsNode) ? body.body.last : nil
      end
      unless symbol.is_a?(Prism::SymbolNode)
        # The same local can also be used as data. Rewriting its
        # assignment would change those uses as well as the dispatch.
        @source.dispatch_values(path, symbol).each do |value|
          next unless value.is_a?(Prism::SymbolNode)
          next unless names.include?(value.unescaped) || value.unescaped == new_name
          return refuse(path, n.block.location.start_line, "the block argument can pass :#{value.unescaped} as a method name",
            "check where the symbol is used as data and write the method call in an explicit block")
        end
        return
      end
      # A missing method can start answering even when the checker has
      # no element type and its report stays the same.
      if symbol.unescaped == new_name
        return refuse(path, n.location.start_line, "&:#{new_name} can start calling the renamed method",
          "choose another destination or check the symbol proc by hand")
      end
      return unless names.include?(symbol.unescaped)
      # A replacement can use the symbol as data. Neither changing its
      # spelling nor writing out a block preserves that conversion.
      if (override = @source.symbol_proc_override)
        file, location = override
        note_member(path, symbol.location.start_offset)
        return refuse(path, n.location.start_line, "Symbol#to_proc may change at #{file}:#{location.start_line}",
          "check the symbol conversion before renaming this method")
      end
      unless symbol.equal?(n.block.expression)
        return refuse(path, n.location.start_line, "a grouped symbol names #{symbol.unescaped} as a block",
          "make the symbol a direct block argument before renaming")
      end
      return if block_symbol(path, n, symbol)
      line = n.block.location.start_line
      call = @calls.named(n.name.to_s).find do |candidate|
        finish = candidate.data["end"]
        candidate.path == path && %w[untyped no_method error].include?(candidate.kind) && finish &&
          @source.offset(path, candidate.line, candidate.column) == n.location.start_offset &&
          @source.offset(path, finish["line"].to_i, finish["column"].to_i) == n.location.end_offset
      end
      fix = if call && call.kind != "untyped"
        "the checker reports #{call.kind} at the call of #{n.name}: fix that call before expanding the symbol proc"
      elsif call
        "the call of #{n.name} is untyped, so what it yields is not known: #{lost_hint(call)}"
      else
        "run tydy block #{path}:#{line} #{symbol.unescaped}, which writes the block out so the type checker sees the call"
      end
      refuse(path, line, "&:#{symbol.unescaped} calls the method by name", fix)
    end

    # @rbs node: Prism::Node?
    def dispatch_argument(node) #: Prism::Node?
      while node.is_a?(Prism::ParenthesesNode)
        body = node.body
        node = body.is_a?(Prism::StatementsNode) ? body.body.last : nil
      end
      node
    end

    MAKERS = %w[define_method define_singleton_method alias_method].freeze #: Array[String]
    EVALUATORS = %w[eval class_eval module_eval instance_eval].freeze #: Array[String]
    EXECUTORS = %w[class_exec module_exec instance_exec].freeze #: Array[String]

    # An override can be absent from RBS or live on a single object, or in a
    # template or a script.
    # @rbs name: String
    def may_replace_method?(name) = @source.replaced?(name) #: bool

    # Follows `items.map(&:total)`, whose proc sends the name to each value
    # the method yields, and says whether it could. The checker records the
    # call of `map` alone, so the RBS of `map` on the receiver's type says
    # what it yields. A symbol that reaches another method is left.
    # @rbs path: String
    # @rbs node: Prism::CallNode
    # @rbs symbol: Prism::SymbolNode
    def block_symbol(path, node, symbol) #: bool
      call = recorded(path, node) or return false
      # An object of a union is one of its classes, so each must show
      # which method runs and what that hands the symbol.
      types = alternatives_of(call.receiver_type.to_s)
      # `&.` calls nothing on nil.
      types -= ["nil"] if node.safe_navigation?
      reached = types.map { @hierarchy.reached(_1, call.name) }
      return false if reached.empty? || reached.any?(&:nil?) || call.decls.sort != reached.compact.uniq.sort
      if %w[tap then yield_self].include?(call.name)
        return false unless call.decls == ["::Kernel##{call.name}"]
      end
      return false if may_replace_method?(call.name)
      return false if rewritten_locals(call, @calls, source: true)&.first(call, elements: true)
      classes = types.map { @hierarchy.yielded(_1, call.name) }
      return false if classes.any?(&:nil?)
      sent = sent_to(classes.compact.flatten.uniq, symbol.unescaped, through: true)
      return false if sent == :unknown || (sent == :target && private?)
      note_member(path, symbol.location.start_offset)
      loc = symbol.value_loc
      edit(path, loc, new_name, "block symbol") if sent == :target && loc
      true
    end

    # What a name sent to an object of one of the classes reaches: the
    # target, another method on each of them, or not one of the two.
    # @rbs classes: Array[String]
    # @rbs name: String
    # @rbs through: bool -- whether the name is called on the objects, as a call the checker records is
    def sent_to(classes, name, through: false) #: :target | :other | :unknown
      reached = classes.map { @hierarchy.reached_on_object(_1, name) }
      return :unknown if reached.empty? || reached.any?(&:nil?)
      # An included interface can hide the mixin that supplies the body. A
      # call then reaches what the classes behind the interface answer, and
      # anything else that takes the name says nothing of them.
      hidden, shown = reached.compact.partition { |decl| decl.include?("#") && @hierarchy.interface?(decl.partition("#").first) }
      return :unknown if hidden.any? && !through
      behind = hidden.uniq.to_h { [_1, through_interface(_1).first] }
      return :unknown if behind.values.include?(:refused)
      hits = shown.count { one_method.include?(_1) } + hidden.count { behind[_1] == :reaches }
      return :other if hits.zero?
      hits == reached.size ? :target : :unknown
    end

    # The checker's typed call at a node, told from the others of its chain
    # by where it ends.
    # @rbs path: String
    # @rbs node: Prism::CallNode
    def recorded(path, node) #: Calls::Call?
      call = run_time_names.typed_call(path, node) or return
      call unless uncertain_result(call, @calls)
    end

    # `attr_reader :price` names the method and the instance variable at
    # once, and only the method gets the new name: the values written to
    # @price must still be what it reads. So the reader becomes a def that
    # reads the old variable, a writer one that sets it, and the half of an
    # attr_accessor that keeps its name stays an attribute. Renaming the variable too was refused: a
    # subclass, a template, or a library may name it, which is what
    # `tydy rename-ivar` checks.
    # @rbs path: String
    # @rbs n: Prism::CallNode
    # @rbs args: Array[Prism::Node]
    # @rbs name: Prism::Node
    def plan_attribute(path, n, args, name) #: void
      text = @source.text(path)
      writer = target.name.end_with?("=")
      from = n.location.start_offset
      stop = n.location.end_offset
      start = (text.byterindex("\n", from - 1) || -1) + 1 if from.positive?
      start ||= 0
      lead = text.byteslice(start, from - start).to_s
      tail = text.byteslice(stop, (text.byteindex("\n", stop) || text.bytesize) - stop).to_s
      indent = lead[/\A\s*/].to_s
      unless lead.match?(/\A\s*(?:(?:private|protected|public) )?\z/) && tail.match?(/\A\s*(?:#.*)?\z/)
        return refuse(path, n.location.start_line, "#{n.name} :#{target.bare} is part of a longer line, and the #{writer ? "writer" : "reader"} becomes a def that #{writer ? "sets" : "reads"} @#{target.bare}", "put the #{n.name} on a line of its own")
      end
      # The preceding line may assign the array returned by attr_reader,
      # even when the attribute occupies its own line. A def returns a symbol.
      unless standalone_definition?(path, n)
        return refuse(path, n.location.start_line, "#{n.name} returns names that the enclosing expression may use", "write the attribute as a separate statement")
      end
      type = tail[/\A\s*#:\s*(.+?)\s*\z/, 1]
      modified = !lead.strip.empty?
      # Steep reads the comment after `private def x = @y` as a claim about
      # what `private` returns, so such a def keeps it on its first line.
      apart = modified && type
      definition = apart ? "def #{new_name}" : "def #{new_name} = @#{target.bare}"
      ending = apart ? "\n#{indent}  @#{target.bare}\n#{indent}end" : ""
      rest = args.reject { _1.equal?(name) }
      stop += tail.bytesize
      written = writer ? "def #{new_name}(value)\n#{indent}  @#{target.bare} = value\n#{indent}end" : "#{definition}#{tail}#{ending}"
      paired = n.name == :attr_accessor
      written += "\n#{lead}#{writer ? "attr_reader" : "attr_writer"} #{name.slice}#{tail}" if paired
      written += "\n#{lead}#{n.name} #{rest.map(&:slice).join(", ")}#{tail}" unless rest.empty?
      (@reader_lines[path] ||= {})[n.location.start_line] = written.count("\n")
      # rbs-inline declares the variable from the attribute's comment, and a
      # def's comment declares only the method.
      declared = text.match?(/^\s*#\s*@rbs\s+@#{Regexp.escape(target.bare)}\s*:/)
      noted = type && !declared && !paired
      at = start
      while noted && at.positive?
        above = (at > 1 ? text.byterindex("\n", at - 2) || -1 : -1) + 1
        break unless text.byteslice(above, at - above).to_s.match?(/\A\s*#/)
        at = above
      end
      note = noted ? "#{indent}# @rbs @#{target.bare}: #{type}\n\n" : ""
      above = text.byteslice(at, start - at).to_s
      # The type of an attr_writer is its value's; a def states both.
      stated = type&.match?(/[|&]|->/) ? "(#{type})" : type
      above += "#{indent}#: (#{stated} value) -> #{stated}\n" if writer && type
      above += "#{indent}#{tail.strip}\n" if writer && !type && !tail.strip.empty? && rest.empty? && !paired
      replaced = "#{note}#{above}#{lead}#{written}".force_encoding(Encoding::UTF_8)
      @edits << Edit.new(path: path, from: at, to: stop, text: replaced, why: "attr")
    end

    # A call of the name that the checker did not read. A constant that
    # names a class of the RBS says what the call reaches as well as the
    # checker would, and so does a def of the caller's own class.
    # @rbs path: String
    # @rbs v: Source::Visit
    # @rbs n: Prism::CallNode
    def unread_call(path, v, n) #: void
      name = n.name.to_s
      line = n.location.start_line
      receiver = n.receiver
      if receiver && (owner = unread.constant(v, receiver))
        sent = sent_to(["singleton(#{owner})"], name)
        loc = n.message_loc
        return edit(path, loc, new_bare, "call") if sent == :target && loc
        return @left += 1 if sent == :other
      elsif (receiver.nil? || receiver.is_a?(Prism::SelfNode)) && !@receivers.include?(v.owner) && (own = unread.own(path, v, name))
        return @left += 1 if own == :own
        return assume(path, line, "a call of #{name} in a block of #{v.owner}, in a file the type checker did not read, reaches the def of that class")
      end
      refuse(path, line, "a call of #{name} in a file the type checker did not read", "add the file to the Steepfile's check")
    end

    def unread #: Unread
      @unread ||= Unread.new(@source, @hierarchy.env)
    end

    # Keyword labels of a call that builds or copies a member's object.
    # @rbs path: String
    # @rbs n: Prism::CallNode
    def keyword_labels(path, n) #: void
      return unless MEMBER_CALLS.include?(n.name.to_s)
      # Keywords come last among the arguments.
      hash = Array(n.arguments&.arguments).last
      return unless hash.is_a?(Prism::KeywordHashNode)
      call = @calls.named(n.name.to_s).find { _1.path == path && _1.line == n.location.start_line && @source.offset(path, _1.line, _1.column) == n.location.start_offset }
      call = nil if call && uncertain_result(call, @calls)
      owner = call&.receiver_type.to_s.sub(/\Asingleton\((.+)\)\z/, '\1')
      reaches = call && call.kind == "typed" && @owners.include?(owner)
      hash.elements.each do |e|
        next unless e.is_a?(Prism::AssocNode) && e.key.is_a?(Prism::SymbolNode) && e.key.unescaped == target.bare
        if !reaches
          refuse(path, n.location.start_line, "#{n.name}(#{target.bare}: ...) may build an object of #{target.owner}, and the receiver's type does not say", "give the receiver a type") if call.nil? || call.kind != "typed"
        elsif e.value.is_a?(Prism::ImplicitNode)
          refuse(path, n.location.start_line, "#{target.bare}: without a value reads a local of that name", "write the value out")
        else
          loc = e.key.value_loc
          edit(path, loc, new_bare, "keyword") if loc
        end
        note_member(path, e.key.location.start_offset)
      end
    end

    # @rbs path: String
    # @rbs v: Source::Visit
    # @rbs n: Prism::SymbolNode | Prism::StringNode
    # @rbs checked: bool
    def literal(path, v, n, checked) #: void
      value = n.unescaped
      return unless value.valid_encoding?
      # The compiled routes say which action a routes file's literal names.
      return if @templates&.route(path)
      # Rails routes name an action as "controller#action", and a router
      # sends that name to the controller's public method.
      if n.is_a?(Prism::StringNode) && (action = value[%r{\A[a-z0-9_/]+#([^#\s]+)\z}, 1]) && names.include?(action)
        return assume_literal(path, n.location.start_line, "the string #{value.inspect} names #{action} as an action, which a router calls by name")
      end
      return unless names.include?(value)
      return if (@member_symbols[path] || []).include?(n.location.start_offset)
      line = n.location.start_line
      parent = dispatch_parent(path, n)
      body = parent ? nil : class_body_call(path, n)
      if body && target.kind == :instance && (@owners.include?(body[0]) || @owners.any? { @hierarchy.under?(body[0], _1) })
        loc = n.is_a?(Prism::SymbolNode) ? n.value_loc : n.content_loc
        edit(path, loc, new_bare, "callback") if loc
        assume_literal(path, line, "#{body[1]}(:#{n.unescaped}) in the body of #{body[0]} names the method, as a callback does; it is renamed with it")
      elsif parent && VISIBILITY.include?(parent) && (sent = shown(path, v, n)) != :unknown
        loc = n.is_a?(Prism::SymbolNode) ? n.value_loc : n.content_loc
        edit(path, loc, new_name, "visibility") if sent == :target && loc
      elsif parent == :delegate && n.is_a?(Prism::SymbolNode) && @delegates.any? { _1.path == path && _1.offset == n.location.start_offset }
        loc = n.value_loc
        edit(path, loc, new_bare, "delegate") if loc
      elsif parent && %i[try try!].include?(parent) && (sent = tried(path, n)) != :unknown
        loc = n.is_a?(Prism::SymbolNode) ? n.value_loc : n.content_loc
        edit(path, loc, new_name, "named call") if sent == :target && loc
      elsif parent && (text = literal_text(n)) && (why = named_call(path, v, n, parent))
        loc = n.is_a?(Prism::SymbolNode) ? n.value_loc : n.content_loc
        edit(path, loc, text, why) if loc
      elsif parent
        fix = if parent == :unstub
          "check the proxy and whether the returned list of names is used before renaming"
        else
          "rename by hand, or call the method directly"
        end
        refuse(path, line, "#{parent}(:#{n.unescaped}) names the method by a literal", fix)
      elsif !checked && !private? && !unread.key?(path, n)
        refuse(path, line, "#{n.is_a?(Prism::SymbolNode) ? "the symbol :#{n.unescaped}" : "the string #{n.unescaped.inspect}"} in a file the type checker did not read", "add the file to the Steepfile's check")
      else
        assume_literal(path, line, "a literal #{n.unescaped.inspect} spells the name")
      end
    end

    # The new spelling of a literal that names the target, or nil when it
    # names another spelling of it, such as the writer of a reader.
    # @rbs n: Prism::SymbolNode | Prism::StringNode
    def literal_text(n) #: String?
      return new_name if n.unescaped == target.name
      new_bare if n.unescaped == target.bare && !target.name.end_with?("=")
    end

    # Calls that take a method's name as their first argument and reach
    # that method on their receiver.
    NAMED_CALLS = %i[send __send__ public_send method].freeze #: Array[Symbol]

    # Why a literal names the target in a way the rename can follow, or nil.
    # `alias_method` in the body of a class of the family names the method
    # of that class. `send(:name)` and its kin name the method their typed
    # receiver answers to, which the RBS says when the type is one class.
    # @rbs path: String
    # @rbs v: Source::Visit
    # @rbs n: Prism::SymbolNode | Prism::StringNode
    # @rbs parent: Symbol
    def named_call(path, v, n, parent) #: String?
      call = named_call_node(path, n)
      return unless call
      if parent == :alias_method
        return "alias" if call.receiver.nil? && target.kind == :instance && @owners.include?(v.owner)
        return
      end
      return test_double(path, call, n, parent) if MOCHA_DOUBLES.key?(parent)
      return unless NAMED_CALLS.include?(parent) && call.arguments&.arguments&.first.equal?(n)
      # A retained Method exposes the old selector through name,
      # original_name and inspect, even if the method body is unchanged.
      if parent == :method
        invoked = @source.visits_at(path, call.location.start_offset).any? do |entry|
          outer = entry.node
          next false unless outer.is_a?(Prism::CallNode) && outer.receiver.equal?(call) && outer.name == :call
          invocation = recorded(path, outer)
          invocation && original_dispatch?(invocation, :call)
        end
        return unless invoked
      end
      typed = recorded(path, call) or return
      # Kernel can receive the selector on nil even if RBS gives the
      # lookup a non-null result. In particular method(:name) can capture
      # a different method, and send(:name) can stop raising altogether.
      return if implicit_nil_source(typed, @calls)
      return unless original_dispatch?(typed, parent)
      reached = @hierarchy.answered(typed.receiver_type.to_s, target.name, written: written_in(target.name))
      "named call" if reached && one_method.include?(reached)
    end

    # A project can implement send by forwarding the name to another
    # object. Even when the checker reports Kernel's method a Ruby def
    # or a generated method may have replaced it without a signature.
    # @rbs call: Calls::Call
    # @rbs name: Symbol
    def original_dispatch?(call, name) #: bool
      owner = case name
      when :__send__ then "::BasicObject"
      when :call then "::Method"
      else "::Kernel"
      end
      return false unless call.decls == ["#{owner}##{name}"]

      dispatch_unchanged?(name)
    end

    # @rbs name: Symbol
    def dispatch_unchanged?(name) #: bool
      !may_replace_method?(name.to_s)
    end

    # Calls of a class body that change who may call the methods they name.
    VISIBILITY = %i[private public protected private_class_method public_class_method].freeze #: Array[Symbol]

    # What a name that `private_class_method :name` or `private :name` takes
    # reaches in the class whose body the call is in. In a block the class is
    # not known.
    # @rbs path: String
    # @rbs v: Source::Visit
    # @rbs n: Prism::SymbolNode | Prism::StringNode
    def shown(path, v, n) #: :target | :other | :unknown
      node = named_call_node(path, n)
      return :unknown unless node && v.scopes.empty? && (node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode))
      of_class = node.name.end_with?("_class_method")
      return :unknown if of_class && v.singleton
      sent = sent_to([of_class || v.singleton ? "singleton(#{v.owner})" : v.owner], n.unescaped)
      # public, protected and private return their argument names. Even
      # a final call can escape as the value of a nested class expression.
      return :unknown if sent == :target && !of_class && !discarded_declaration?(path, node)
      sent
    end

    # Active Support's `try`, which sends the name when the object answers
    # it, and gives nil for nil.
    TRIES = %w[::Object#try ::Object#try! ::NilClass#try ::NilClass#try!].freeze #: Array[String]

    # What the name that a `try` takes first reaches on its receiver.
    # @rbs path: String
    # @rbs n: Prism::SymbolNode | Prism::StringNode
    def tried(path, n) #: :target | :other | :unknown
      node = named_call_node(path, n)
      return :unknown unless node && node.arguments&.arguments&.first.equal?(n)
      call = recorded(path, node)
      return :unknown unless call && call.decls.any? && (call.decls - TRIES).empty?
      sent = sent_to(alternatives_of(call.receiver_type.to_s) - ["nil"], n.unescaped, through: true)
      sent == :target && private? ? :unknown : sent
    end

    # Mocha's calls that replace a method of their receiver, named by the
    # literal they take, with the declaration each must reach. A call that
    # only shares the name, such as a stubs of the app's own, names nothing.
    MOCHA_DOUBLES = { stubs: "::Mocha::ObjectMethods#stubs", expects: "::Mocha::ObjectMethods#expects", unstub: "::Mocha::ObjectMethods#unstub" }.freeze #: Hash[Symbol, String]

    # The call that makes `C.any_instance` stand for every instance of C.
    MOCHA_ANY_INSTANCE = "::Mocha::ClassMethods#any_instance" #: String

    # Mocha returns the names it removed. A nonfinal statement discards
    # that array, unlike a return, assignment or last expression.
    # @rbs path: String
    # @rbs call: Prism::CallNode
    # @rbs receiver: Prism::CallNode
    # @rbs type: String
    def discarded_unstub?(path, call, receiver, type) #: bool
      constant = receiver.receiver
      return false unless constant.is_a?(Prism::ConstantReadNode) || constant.is_a?(Prism::ConstantPathNode)
      owner = "::" + constant.slice.delete_prefix("::")
      return false unless type == "singleton(#{owner})"
      return false if possible_forwarding_alias?(owner) || @assigned_constants&.include?(nil)
      # A class of the same short name can be resolved differently by
      # Ruby. Require a matching declaration and reject hidden installers.
      declared = false
      @source.ruby_paths.each do |file|
        @source.each_visit(file) do |entry|
          case node = entry.node
          when Prism::ClassNode
            declared = true if entry.owner == "::Object" && node.constant_path.slice.delete_prefix("::") == owner.delete_prefix("::")
          when Prism::DefNode
            return false if node.name == :const_missing
          when Prism::CallNode
            return false if %i[autoload eval instance_eval class_eval module_eval].include?(node.name)
            if %i[attr attr_reader attr_accessor].include?(node.name)
              return false if node.arguments&.arguments&.any? { !_1.is_a?(Prism::SymbolNode) && !_1.is_a?(Prism::StringNode) }
            end
          end
        end
      end
      return false unless declared
      @source.each_visit(path) do |visit|
        statements = visit.node
        next unless statements.is_a?(Prism::StatementsNode)
        return true if statements.body[0...-1].to_a.include?(call)
      end
      false
    end

    # Why a Mocha double names the target, or nil. `obj.stubs(:name)` and
    # `obj.expects(:name)` replace the method obj answers for the name, and
    # `C.any_instance.stubs(:name)` the one every instance of C answers.
    # Both count only when the checker says the calls reach Mocha's own
    # declarations and the subject is of one class whose method of that
    # name is in the family. RSpec's `receive` is not followed: its subject
    # is an argument of another call, and the calls JSON gives no argument
    # types.
    # @rbs path: String
    # @rbs call: Prism::CallNode
    # @rbs n: Prism::SymbolNode | Prism::StringNode
    # @rbs parent: Symbol
    def test_double(path, call, n, parent) #: String?
      return unless call.arguments&.arguments == [n] && call.block.nil?
      double = reaching(path, call, MOCHA_DOUBLES.fetch(parent)) or return
      # A project method can redirect the double without changing the
      # declarations loaded by the checker.
      return unless double.decls == [MOCHA_DOUBLES.fetch(parent)] && dispatch_unchanged?(parent)
      return if implicit_nil_source(double, @calls)
      receiver = call.receiver
      subject =
        if receiver.is_a?(Prism::CallNode) && receiver.name == :any_instance && receiver.arguments.nil? && receiver.block.nil?
          any = reaching(path, receiver, MOCHA_ANY_INSTANCE) or return
          return unless any.decls == [MOCHA_ANY_INSTANCE] && dispatch_unchanged?(:any_instance)
          return if parent == :unstub && !discarded_unstub?(path, call, receiver, any.receiver_type.to_s)
          any.receiver_type.to_s[/\Asingleton\((::[\w:]+)\)\z/, 1]
        else
          return if parent == :unstub
          double.receiver_type
        end
      return unless subject
      ambiguous = @source.ambiguous_constants
      return if ambiguous.include?("*") || subject.scan(/[A-Z]\w*/).any? { ambiguous.include?(_1) }
      reached = @hierarchy.reached_on_object(subject, target.name)
      "test double" if reached && one_method.include?(reached)
    end

    # The checker's call at a node, when it is typed and reaches the
    # declaration.
    # @rbs path: String
    # @rbs node: Prism::CallNode
    # @rbs declaration: String
    def reaching(path, node, declaration) #: Calls::Call?
      at = node.message_loc || node.location
      match = @calls.named(node.name.to_s).find do |c|
        c.path == path && c.kind == "typed" && c.decls.include?(declaration) &&
          [node.location.start_offset, at.start_offset].include?(@source.offset(path, c.line, c.column))
      end
      match if match && !uncertain_result(match, @calls)
    end

    # The arguments of a call, with the names in the list that
    # `private %i[total raw]` takes.
    # @rbs call: Prism::CallNode
    def named_arguments(call) #: Array[Prism::Node]
      args = Array(call.arguments&.arguments)
      VISIBILITY.include?(call.name) ? args.flat_map { _1.is_a?(Prism::ArrayNode) ? _1.elements : [_1] } : args
    end

    # The call whose argument a literal is.
    # @rbs path: String
    # @rbs n: Prism::SymbolNode | Prism::StringNode
    def named_call_node(path, n) #: Prism::CallNode?
      @named_calls ||= {} #: Hash[String, Hash[Integer, Prism::CallNode]]
      @named_calls[path] ||= begin
        map = {} #: Hash[Integer, Prism::CallNode]
        @source.marks(path).each do |v|
          c = v.node
          next unless c.is_a?(Prism::CallNode)
          named_arguments(c).each { map[_1.location.start_offset] = c if _1.is_a?(Prism::SymbolNode) || _1.is_a?(Prism::StringNode) }
        end
        map
      end
      @named_calls[path][n.location.start_offset]
    end

    # The defs that follow a bare `module_function` in the same body.
    # @rbs path: String
    def module_functions(path) #: Array[Integer]
      @module_functions ||= {} #: Hash[String, Array[Integer]]
      @module_functions[path] ||= begin
        found = [] #: Array[Integer]
        @source.each_visit(path) do |v|
          body = v.node
          next unless body.is_a?(Prism::StatementsNode)
          on = false
          body.body.each do |statement|
            on = true if statement.is_a?(Prism::CallNode) && statement.name == :module_function && statement.receiver.nil? && statement.arguments.nil?
            on = false if statement.is_a?(Prism::CallNode) && %i[public private protected].include?(statement.name) && statement.receiver.nil? && statement.arguments.nil?
            found << statement.location.start_offset if on && statement.is_a?(Prism::DefNode)
          end
        end
        found
      end
    end

    # The class and the call a literal is an argument of, when the call has
    # no receiver and is written in a class body, outside any def or block:
    # `before_action :require_host`, `validate :check`, and `rescue_from E,
    # with: :handle` name a method of the class's instances, which the
    # framework sends to them.
    # @rbs path: String
    # @rbs n: Prism::Node
    def class_body_call(path, n) #: [String, Symbol]?
      @class_body ||= {} #: Hash[String, Hash[Integer, [String, Symbol]]]
      @class_body[path] ||= begin
        map = {} #: Hash[Integer, [String, Symbol]]
        @source.marks(path).each do |v|
          c = v.node
          # A block in the body, such as `included do` or `configure do`, runs its
          # calls on the class too; a def or a lambda is code that runs later.
          next unless c.is_a?(Prism::CallNode) && c.receiver.nil? && v.scopes.all?(Prism::BlockNode) && !v.singleton && !Source::DISPATCH.include?(c.name)
          Array(c.arguments&.arguments).each do |a|
            values = a.is_a?(Prism::KeywordHashNode) ? a.elements.filter_map { _1.value if _1.is_a?(Prism::AssocNode) } : [a]
            values = values.flat_map { _1.is_a?(Prism::ArrayNode) ? _1.elements : [_1] }
            values.each { map[_1.location.start_offset] = [v.owner, c.name] if _1.is_a?(Prism::SymbolNode) || _1.is_a?(Prism::StringNode) }
          end
        end
        map
      end
      @class_body[path][n.location.start_offset]
    end

    # The dispatching call a literal is a direct argument of, if any. Hash
    # keys are data: the walk in Source reaches them, so look at the parent.
    # @rbs path: String
    # @rbs n: Prism::Node
    def dispatch_parent(path, n) #: Symbol?
      @dispatch ||= {} #: Hash[String, Hash[Integer, Symbol]]
      @dispatch[path] ||= begin
        map = {} #: Hash[Integer, Symbol]
        @source.marks(path).each do |v|
          c = v.node
          next unless c.is_a?(Prism::CallNode) && Source::DISPATCH.include?(c.name)
          next if ordinary_try?(path, c)
          named_arguments(c).each do |a|
            map[a.location.start_offset] = c.name if a.is_a?(Prism::SymbolNode) || a.is_a?(Prism::StringNode)
            next unless a.is_a?(Prism::KeywordHashNode) || (a.is_a?(Prism::HashNode) && Source::STUB_DISPATCH.include?(c.name))
            a.elements.each do |e|
              next unless e.is_a?(Prism::AssocNode)
              map[e.value.location.start_offset] = c.name if e.value.is_a?(Prism::SymbolNode) || e.value.is_a?(Prism::StringNode)
              if Source::STUB_DISPATCH.include?(c.name) && (e.key.is_a?(Prism::SymbolNode) || e.key.is_a?(Prism::StringNode))
                map[e.key.location.start_offset] = c.name
              end
            end
          end
        end
        map
      end
      @dispatch[path][n.location.start_offset]
    end

    # A `try` / `try!` call whose typed target(s) are plain methods defined in
    # checked project source (with no dynamic dispatch or `super` in their
    # bodies) is an ordinary method call, not ActiveSupport dynamic dispatch.
    # @rbs path: String
    # @rbs n: Prism::CallNode
    def ordinary_try?(path, n) #: bool
      return false unless %i[try try!].include?(n.name)
      call = recorded(path, n) or return false
      return false if call.decls.empty?
      call.decls.all? { ordinary_try_decl?(_1, n.name.to_s) }
    end

    # @rbs decl: String
    # @rbs name: String
    def ordinary_try_decl?(decl, name) #: bool
      @ordinary_try_cache ||= {} #: Hash[String, bool]
      cached = @ordinary_try_cache[decl]
      return cached unless cached.nil?
      @ordinary_try_cache[decl] = check_ordinary_try_decl(decl, name)
    end

    # @rbs decl: String
    # @rbs name: String
    def check_ordinary_try_decl(decl, name) #: bool
      parsed = Target.parse(decl)
      return false unless parsed.name == name
      checked = @calls.ruby_paths - @calls.untyped_paths
      below = @hierarchy.below(parsed.owner)
      owners = [parsed.owner, *below]
      defs_by_owner = {} #: Hash[String, Array[Prism::DefNode]]
      checked_owner_def = false
      @source.ruby_paths.each do |file|
        in_checked = checked.include?(file)
        @source.each_visit(file) do |visit|
          node = visit.node
          next unless node.is_a?(Prism::DefNode) && node.name.to_s == name
          kind = (node.receiver || visit.singleton) ? :singleton : :instance
          next unless kind == parsed.kind && owners.include?(visit.owner)
          checked_owner_def = true if in_checked && visit.owner == parsed.owner
          (defs_by_owner[visit.owner] ||= []) << node
        end
      end
      return false unless checked_owner_def
      below.each do |sub|
        sub_target = Target.parse("#{sub}#{parsed.separator}#{name}")
        return false if @hierarchy.declares_itself?(sub, sub_target) && Array(defs_by_owner[sub]).empty?
      end
      defs_by_owner.values.flatten.all? { !dispatches_dynamically?(_1) }
    end

    # @rbs node: Prism::Node
    def dispatches_dynamically?(node) #: bool
      case node
      when Prism::SuperNode, Prism::ForwardingSuperNode
        return true
      when Prism::CallNode
        return true if Source::DISPATCH.include?(node.name) || %i[eval instance_eval class_eval module_eval method public_method].include?(node.name)
      end
      node.compact_child_nodes.any? { dispatches_dynamically?(_1) }
    end

    # RBS the project owns.
    def plan_signatures #: void
      owners = @owners | @twins.values.map(&:owner)
      owners.flat_map { @hierarchy.own_files_of(_1) }.uniq.each do |full|
        path = relative(full)
        text, decls = @hierarchy.signature(full)
        each_class_decl(decls, nil) do |owner, decl|
          next unless owners.include?(owner)
          decl.members.each { signature_member(path, text, _1, owner) }
        end
      end
    end

    # The member of an interface that lists the classes behind it, when
    # those classes answer the name with the family alone: the classes keep
    # satisfying the interface only if its member is renamed with them. An
    # interface with no list is not one method with the family.
    def plan_interfaces #: void
      return unless target.kind == :instance
      @hierarchy.interface_members(target.name).each do |interface, full, member|
        found = @hierarchy.implementers(interface)
        if found.nil? && @interface
          found = fitting(interface)
          assume_fitting(found) if found && !(reached_through(found, target.name) & one_method).empty?
        end
        next unless found
        path = relative(full)
        line = member.location&.start_line.to_i
        verdict, reason, fix = implementers_verdict(found, target.name)
        # A wrong list says nothing about a rename of a class it does not name.
        verdict, reason, fix = :refused, found.problem, "correct the annotation at #{relative(found.file)}:#{found.line}" if found.problem && verdict != :left
        next if verdict == :left
        next if verdict == :refused && found.problem.nil? && drop_member(interface, full, member, found)
        next refuse(path, line, reason.to_s, fix) if verdict == :refused
        if @hierarchy.interface_answers?(interface, new_name)
          next refuse(path, line, "the interface #{interface} has a method #{new_name} already", "choose another name")
        end
        if (written = interface_comment(interface))
          next refuse(written[0], written[1], "the interface #{interface} is written in a comment of the Ruby, which tydy does not change", "rename #{target.name} there and in its classes by hand")
        end
        @interface_members << "#{interface}##{target.name}"
        text, = @hierarchy.signature(full)
        loc = member.location&.[](:name)
        @edits << Edit.new(path: path, from: byte(text, loc.start_pos), to: byte(text, loc.end_pos), text: new_name, why: "signature") if loc
      end
    end

    # What sigfactory writes at the top of each file that it writes again.
    GENERATED = /\A# Generated by sigfactory\b/ #: Regexp

    # Takes the member out of an interface that sigfactory made of what the
    # classes behind it have in common (`_Shared`), where only some of them
    # get the new name. They share the method no more, so the next file that
    # sigfactory writes has no such member. Only a call through the interface
    # would miss it: none may be left, and none may be a call that the checker
    # could not follow, which the plan refuses by itself. An interface that a
    # person wrote says what its author asks for, and stays.
    # @rbs interface: String
    # @rbs full: String -- the path of the signature file
    # @rbs member: RBS::AST::Members::MethodDefinition
    # @rbs found: Hierarchy::Implementers
    def drop_member(interface, full, member, found) #: bool
      reached = reached_through(found, target.name)
      text, = @hierarchy.signature(full)
      return false if @interface || (reached & one_method).empty? || (reached - one_method).empty?
      return false unless interface.end_with?("::_Shared") && text.match?(GENERATED)
      decl = "#{interface}##{target.name}"
      return false if [@calls, @templates&.calls].compact.any? { |calls| calls.named(target.name).any? { _1.decls.include?(decl) } }
      lines = text.lines
      loc = member.location or return false
      first = [loc, *member.annotations.filter_map(&:location)].map(&:start_line).min || loc.start_line
      from = lines.take(first - 1).sum(&:bytesize)
      size = lines[first - 1..loc.end_line - 1].to_a.sum(&:bytesize)
      @edits << Edit.new(path: relative(full), from: from, to: from + size, text: "", why: "signature")
      true
    end

    # Where rbs-inline reads an interface from (`# @rbs!`). The signature
    # file it writes would take the old name again.
    # @rbs interface: String
    def interface_comment(interface) #: [String, Integer]?
      pattern = /^\s*#\s+interface\s+(?:\S+::)?#{Regexp.escape(interface.split("::").last.to_s)}\b/
      @source.ruby_paths.each do |path|
        at = @source.text(path).b =~ pattern or next
        return [path, @source.text(path).byteslice(0, at).to_s.count("\n") + 1]
      end
      nil
    end

    # @rbs decls: Array[untyped]
    # @rbs outer: String?
    # @rbs &block: (String, untyped) -> void
    def each_class_decl(decls, outer, &block) #: void
      decls.each do |d|
        next unless d.is_a?(RBS::AST::Declarations::Class) || d.is_a?(RBS::AST::Declarations::Module)
        name = d.name.absolute? || outer.nil? ? d.name.to_s : "#{outer}::#{d.name}"
        name = "::#{name}" unless name.start_with?("::")
        yield name, d
        each_class_decl(d.members, name, &block)
      end
    end

    # @rbs path: String
    # @rbs text: String
    # @rbs m: untyped
    # @rbs owner: String
    def signature_member(path, text, m, owner) #: void
      case m
      when RBS::AST::Members::MethodDefinition
        if m.kind == :singleton && m.name.to_s == target.name && @twins.key?("#{owner}.#{target.name}")
          loc = m.location&.[](:name)
          @edits << Edit.new(path: path, from: byte(text, loc.start_pos), to: byte(text, loc.end_pos), text: new_name, why: "signature") if loc
          return
        end
        kinds = m.kind == :singleton_instance ? %i[instance singleton] : [m.kind]
        if m.name.to_s == target.name && kinds.include?(target.kind)
          loc = m.location&.[](:name)
          @edits << Edit.new(path: path, from: byte(text, loc.start_pos), to: byte(text, loc.end_pos), text: new_name, why: "signature") if loc
        end
        keyword_signature(path, text, m) if member? && %i[new initialize [] with members].include?(m.name)
      when RBS::AST::Members::AttrReader, RBS::AST::Members::AttrWriter, RBS::AST::Members::AttrAccessor
        return unless m.name.to_s == target.bare && (m.kind == :singleton) == (target.kind == :singleton)
        half = target.name.end_with?("=") ? RBS::AST::Members::AttrWriter : RBS::AST::Members::AttrReader
        if m.is_a?(half)
          loc = m.location&.[](:name)
          # An attribute with no variable written declares the one of its
          # name, which the Ruby still reads and writes.
          variable = m.ivar_name.nil? && names_variable? ? " (@#{target.bare})" : ""
          @edits << Edit.new(path: path, from: byte(text, loc.start_pos), to: byte(text, loc.end_pos), text: "#{new_bare}#{variable}", why: "signature") if loc
        elsif m.is_a?(RBS::AST::Members::AttrAccessor)
          split_accessor(path, text, m)
        end
      when RBS::AST::Members::Alias
        # Only the classes of the family come here, so an alias of the same
        # kind names the target in its class and is renamed with it.
        { new_name: m.new_name, old_name: m.old_name }.each do |key, name|
          next unless name.to_s == target.name
          loc = m.location&.[](key)
          if loc && m.kind == target.kind
            @edits << Edit.new(path: path, from: byte(text, loc.start_pos), to: byte(text, loc.end_pos), text: new_name, why: "signature")
          else
            refuse(path, m.location&.start_line.to_i, "an RBS alias names the method", "rename the alias by hand")
          end
        end
      end
    end

    # The half that takes the new name still uses the variable of the old
    # one, and the other half stays as it is.
    # @rbs path: String
    # @rbs text: String
    # @rbs m: RBS::AST::Members::AttrAccessor
    def split_accessor(path, text, m) #: void
      loc = m.location
      name = loc&.[](:name)
      keyword = loc&.[](:keyword)
      return refuse(path, 0, "attr_accessor #{m.name} has no place in the RBS", "split the attribute") unless loc && name && keyword
      from = byte(text, loc.start_pos)
      to = byte(text, loc.end_pos)
      lead = text.byteslice(from, byte(text, keyword.start_pos) - from).to_s
      after = text.byteslice(byte(text, name.end_pos), to - byte(text, name.end_pos)).to_s
      variable = m.ivar_name.nil? && names_variable? ? " (@#{target.bare})" : ""
      line = (text.byterindex("\n", from) || -1) + 1
      indent = text.byteslice(line, from - line).to_s[/\A\s*/]
      halves = target.name.end_with?("=") ? %w[attr_writer attr_reader] : %w[attr_reader attr_writer]
      both = "#{lead}#{halves[0]} #{new_bare}#{variable}#{after}\n#{indent}#{lead}#{halves[1]} #{target.bare}#{after}"
      @edits << Edit.new(path: path, from: from, to: to, text: both, why: "signature")
    end

    # A Data member's name in `new`, `[]`, `initialize`, `with`, and
    # `members`: as a keyword, a parameter name, and a symbol.
    # @rbs path: String
    # @rbs text: String
    # @rbs m: untyped
    def keyword_signature(path, text, m) #: void
      loc = m.location or return
      from = byte(text, loc.start_pos)
      span = text.byteslice(from, byte(text, loc.end_pos) - from).to_s
      span.scan(/(?<=[(,\s?:\[])#{Regexp.escape(target.bare)}(?=[:,\s\])])/) do
        md = Regexp.last_match or next
        start = from + md.bytebegin(0).to_i
        @edits << Edit.new(path: path, from: start, to: start + target.bare.bytesize, text: new_bare, why: "signature keyword")
      end
    end

    # Whether the project's code names the instance variable of the
    # method's name, as an attribute does without writing it.
    def names_variable? #: bool
      return @names_variable == true unless @names_variable.nil?
      variable = /@#{Regexp.escape(target.bare)}(?!\w)|\battr_\w+\b.*[:"']#{Regexp.escape(target.bare)}(?!\w)/
      @names_variable = @source.ruby_paths.any? { @source.text(_1).match?(variable) }
    end

    # RBS gives character offsets. Taking the characters one by one made
    # each signature of a large file cost a pass over the file in Ruby.
    # @rbs text: String
    # @rbs char: Integer
    def byte(text, char) #: Integer
      utf8 = text.dup.force_encoding(Encoding::UTF_8)
      utf8.ascii_only? ? [char, utf8.bytesize].min : utf8[0, char].to_s.bytesize
    end

    # @rbs full: String
    def relative(full) #: String
      full.delete_prefix(File.expand_path(@source.root) + "/")
    end

    # A declaration in the project's own signature files is the project's
    # only where its Ruby writes the method in that owner. A generator
    # such as sigfactory writes a library's classes there too, and a
    # project that reopens a library class to patch one method does not
    # own its other methods. Taking an unwritten one for a library's only
    # refuses more; it never lets a write through.
    def plan_written_declarations #: void
      written = written_owners
      @family.each do |decl|
        owner = decl.delete_suffix(target.separator + target.name)
        next if (owner == target.owner && @interface.nil?) || written.include?(owner)
        next if @hierarchy.own_files_of(owner).empty? || !@hierarchy.outside(target, [decl]).empty?
        refuse("", 0, "#{decl} is declared by a library, which tydy does not change", "rename only methods the project declares")
      end
    end

    # The owners the project's Ruby writes the target in: a def, an
    # attribute, an alias, a delegation, or define_method with the name.
    # A nesting can name a class shorter than the RBS does, so each owner
    # is kept under every suffix of its path.
    # @rbs method: Target
    def written_owners(method = target) #: Array[String]
      writers(method).flat_map { |_, v| suffixes(v.owner) }.uniq
    end

    # @rbs owner: String
    def suffixes(owner) #: Array[String]
      parts = owner.delete_prefix("::").split("::")
      parts.each_index.map { "::" + parts.drop(_1).join("::") }.to_a
    end

    # Possible interceptors can only block a rename. Do not use this
    # broader scan to prove the project owns a library declaration.
    # @rbs method: Target
    def forwarding_writers(method) #: Array[String]
      owners = written_owners(method)
      @source.ruby_paths.each do |path|
        # A name can be split across tokens or computed at run time.
        @source.each_visit(path) do |v|
          node = v.node
          kind = v.singleton ? :singleton : :instance
          owner = v.owner
          case node
          when Prism::AliasMethodNode
            if aliases_writer?(path, node.old_name)
              owners.concat(suffixes(owner))
              next
            end
            next unless possible_writer_name?(node.new_name, method)
          when Prism::CallNode, Prism::DefNode
            next if node.is_a?(Prism::CallNode) && other_defs?(path, node, method)
            receiver = @source.ungroup(node.receiver)
            if receiver.is_a?(Prism::ConstantReadNode) || receiver.is_a?(Prism::ConstantPathNode)
              owner = qualify(v, receiver.slice)
              kind = :instance
            elsif receiver && !receiver.is_a?(Prism::SelfNode)
              if node.is_a?(Prism::CallNode) && !receiver.is_a?(Prism::IntegerNode) &&
                  (forwarding_macro?(node, method) || indirect_forwarding_writer?(path, node))
                refuse(path, node.location.start_line, "a method writer may act on a forwarding class", "check the receiver before renaming by hand")
                owners.concat(suffixes(owner))
              end
              next
            end
            if node.is_a?(Prism::CallNode) && another_self?(path, v) &&
                (!receiver || receiver.is_a?(Prism::SelfNode)) &&
                (forwarding_macro?(node, method) || indirect_forwarding_writer?(path, node))
              # An installer can run on a different module via extend.
              # A caller does not have to pass the installed name.
              refuse(path, node.location.start_line, "a method writer can run with a forwarding class as self",
                "check the installer before renaming by hand")
            end
            if node.is_a?(Prism::CallNode) && indirect_forwarding_writer?(path, node)
              # An evaluator or a captured writer can install either kind.
              owners.concat(suffixes(owner))
              next
            end
            if node.is_a?(Prism::DefNode)
              next unless node.name.to_s == method.name
              kind = :singleton if receiver
            else
              # Inside a singleton method self is the class object. At
              # the top of class << self it is the singleton class.
              kind = :instance if v.singleton && v.scopes.first.is_a?(Prism::DefNode)
              kind = :singleton if node.name == :define_singleton_method
              next unless forwarding_macro?(node, method)
            end
          else next
          end
          owners.concat(suffixes(owner)) if kind == method.kind
        end
      end
      owners.uniq
    end

    # Whether code may run with a self that the text around it does not name:
    # in a def, a lambda, or a block that its call may hand to another object.
    # The block of a loop over a list written there runs where it stands.
    # @rbs path: String
    # @rbs visit: Source::Visit
    def another_self?(path, visit) #: bool
      visit.scopes.any? { |scope| !(scope.is_a?(Prism::BlockNode) && loops(path).include?(scope)) }
    end

    # @rbs path: String
    def loops(path) #: Set[Prism::Node]
      @loops ||= {} #: Hash[String, Set[Prism::Node]]
      @loops[path] ||= begin
        found = Set.new.compare_by_identity #: Set[Prism::Node]
        @source.each_visit(path) do |visit|
          node = visit.node
          next unless node.is_a?(Prism::CallNode) && node.block.is_a?(Prism::BlockNode) && %i[each each_with_index map to_h].include?(node.name)
          found << node.block if @source.ungroup(node.receiver).is_a?(Prism::ArrayNode)
        end
        found
      end
    end

    MIXERS = ReplacedBodies::MIXERS

    # A module that writes one of the names answers ahead of a forwarder once
    # code mixes it into the forwarding class, which no signature says. Only a
    # module can be mixed in, so where none writes a name nothing is asked.
    # @rbs names: Array[String]
    # @rbs chain: Set[String] -- the classes and modules a forwarder is looked up in
    def check_mixers(names, chain) #: void
      scripts = OwnScripts.new(@source)
      return unless names.any? { module_writes?(Target.new("::Object", _1, :instance)) }
      @source.ruby_paths.reject { scripts.include?(_1) }.each do |path|
        @source.each_visit(path) do |visit|
          next unless visit.node.is_a?(Prism::CallNode) && mixes_into_forwarder?(path, visit, chain)
          refuse(path, visit.node.location.start_line, "a module that writes #{names.join(" or ")} may be mixed into a forwarding class",
            "check the modules and the receiver before renaming by hand")
        end
      end
    end

    # Whether a module, or code that may run as the body of one, writes the
    # method. The methods being renamed keep one name wherever they are mixed in.
    # @rbs method: Target
    def module_writes?(method) #: bool
      @source.ruby_paths.any? do |path|
        found = false
        @source.each_visit(path) do |visit|
          next if found
          node = visit.node
          next unless writes?(path, node, method)
          next if method.name == target.name && target.kind == :instance && @owners.include?(visit.owner)
          # What a class of its own, or a singleton class, holds cannot be mixed in.
          # A receiver, as in `Extra.module_eval(code)`, may be any module.
          found = visit.scopes.any? || (node.is_a?(Prism::CallNode) && !node.receiver.nil?) || (!visit.singleton && (visit.owner.end_with?("::ClassMethods") || ruby_modules.include?(visit.owner)))
        end
        found
      end
    end

    # @rbs path: String
    # @rbs node: Prism::Node
    # @rbs method: Target
    def writes?(path, node, method) #: bool
      case node
      when Prism::DefNode then node.name.to_s == method.name && node.receiver.nil?
      when Prism::AliasMethodNode then possible_writer_name?(node.new_name, method)
      when Prism::CallNode
        # A block written at an evaluator is visited with the rest of the
        # file, and what it holds counts there by its own name.
        return false if (EVALUATORS + EXECUTORS).include?(node.name.to_s) && node.block.is_a?(Prism::BlockNode)
        forwarding_macro?(node, method) || (indirect_forwarding_writer?(path, node) && !other_defs?(path, node, method))
      else false
      end
    end

    def ruby_modules #: Set[String]
      @ruby_modules ||= @source.ruby_paths.each_with_object(Set.new) do |path, found|
        @source.each_visit(path) { |visit| found << "::#{[visit.owner.delete_prefix("::Object").delete_prefix("::"), visit.node.constant_path.slice.delete_prefix("::")].reject(&:empty?).join("::")}" if visit.node.is_a?(Prism::ModuleNode) }
      end
    end

    # @rbs path: String
    # @rbs visit: Source::Visit
    # @rbs chain: Set[String]
    def mixes_into_forwarder?(path, visit, chain) #: bool
      node = visit.node
      return false unless node.is_a?(Prism::CallNode)
      args = Array(node.arguments&.arguments)
      unless MIXERS.include?(node.name.to_s)
        return false unless SENDS.include?(node.name.to_s) || CAPTURES.include?(node.name.to_s)
        name = @source.ungroup(args.first)
        return false unless (name.is_a?(Prism::SymbolNode) || name.is_a?(Prism::StringNode)) && MIXERS.include?(name.unescaped)
        # A method object may be bound to, or called on, anything.
        return true if CAPTURES.include?(node.name.to_s)
        args = args.drop(1)
      end
      # No literal is a module, as in RSpec's `include("text")`.
      return false if args.none? { |arg| !LITERALS.include?(arg.class) }
      receiver = @source.ungroup(node.receiver)
      return true if %w[append_features extend_object prepend_features].any? { node.slice.include?(_1) }
      if receiver.is_a?(Prism::ConstantReadNode) || receiver.is_a?(Prism::ConstantPathNode)
        named = suffixes("::#{receiver.slice.delete_prefix("::")}").last
        return chain.any? { _1.end_with?(named.to_s) } || possible_forwarding_alias?("::#{receiver.slice.delete_prefix("::")}")
      end
      return true if receiver && !receiver.is_a?(Prism::SelfNode)
      visit.owner == "::Object" || another_self?(path, visit) || suffixes(visit.owner).any? { chain.include?(_1) } || possible_forwarding_alias?(visit.owner)
    end

    LITERALS = [Prism::StringNode, Prism::SymbolNode, Prism::IntegerNode, Prism::FloatNode, Prism::InterpolatedStringNode, Prism::KeywordHashNode, Prism::HashNode, Prism::ArrayNode,
                Prism::RegularExpressionNode, Prism::NilNode, Prism::TrueNode, Prism::FalseNode].freeze #: Array[Class]

    # Whether a string that runs as a class body only writes methods of other
    # names, as a macro does that every caller hands a symbol.
    # @rbs path: String
    # @rbs node: Prism::CallNode
    # @rbs method: Target
    def other_defs?(path, node, method) #: bool
      return false unless EVALUATORS.include?(node.name.to_s)
      names = evaluated.coded_defs(path, node)
      !names.nil? && !names.include?(method.name)
    end

    # Sending or capturing a writer can separate its invocation from the
    # target name. The checker need not see the resulting definition.
    FORWARDING_MAKERS = (MAKERS + EVALUATORS + EXECUTORS + %w[attr attr_reader attr_writer attr_accessor delegate delegate_missing_to]).freeze #: Array[String]

    # @rbs path: String
    # @rbs node: Prism::CallNode
    def indirect_forwarding_writer?(path, node) #: bool
      operation = node.name.to_s
      return true if EVALUATORS.include?(operation) || EXECUTORS.include?(operation)
      return aliases_writer?(path, node.arguments&.arguments&.at(1)) if operation == "alias_method"
      return false unless SENDS.include?(operation) || CAPTURES.include?(operation)
      args = Array(node.arguments&.arguments)
      # With the selector alone there is no name, source or block to
      # install a method. Selector dispatch itself is checked separately.
      if SENDS.include?(operation) && args.one? && !node.block
        first = args.first
        return false unless first.is_a?(Prism::SplatNode) || first.is_a?(Prism::ForwardingArgumentsNode)
      end
      aliases_writer?(path, args.first)
    end

    # @rbs path: String
    # @rbs argument: Prism::Node?
    def aliases_writer?(path, argument) #: bool
      selector = @source.ungroup(argument)
      # A parameter stands for the symbols that its callers write.
      names = evaluated.sent_names(path, selector) if selector.is_a?(Prism::LocalVariableReadNode)
      names ||= [selector.unescaped] if selector.is_a?(Prism::SymbolNode) || selector.is_a?(Prism::StringNode)
      return true unless names
      names.any? { |name| [FORWARDING_MAKERS, SENDS, CAPTURES].any? { _1.include?(name) } }
    end

    # What the project's Ruby hands to an evaluator or a send.
    def evaluated = @evaluated ||= ReplacedBodies.new(@source, %w[class_eval module_eval]) #: ReplacedBodies

    # @rbs node: Prism::CallNode
    # @rbs method: Target
    def forwarding_macro?(node, method) #: bool
      args = Array(node.arguments&.arguments)
      case node.name
      when :define_method, :define_singleton_method, :alias_method
        args = args.take(1)
      when :delegate
        names, options = args.partition { |arg| !arg.is_a?(Prism::KeywordHashNode) }
        # `to:` and its like make no name. `prefix:` makes another one, and a
        # splat may bring it.
        return true if options.any? { |given| given.is_a?(Prism::KeywordHashNode) && !given.elements.all? { |pair| pair.is_a?(Prism::AssocNode) && pair.key.is_a?(Prism::SymbolNode) && pair.key.unescaped != "prefix" } }
        args = names
      when :attr, :attr_reader, :attr_writer, :attr_accessor, :delegate_missing_to
        # Multiple names may be declared together.
      else return false
      end
      args.any? { |arg| possible_writer_name?(arg, method) }
    end

    # Only a known, different name can rule out an interceptor.
    # @rbs arg: Prism::Node
    # @rbs method: Target
    def possible_writer_name?(arg, method) #: bool
      name = @source.ungroup(arg)
      spelling =
        case name
        when Prism::SymbolNode, Prism::StringNode then name.unescaped
        when Prism::InterpolatedStringNode, Prism::InterpolatedSymbolNode
          name.parts.map do |part|
            return true unless part.is_a?(Prism::StringNode)
            part.unescaped
          end.join
        else return true
        end
      spelling == method.bare || spelling == method.name
    end

    # Where the project's Ruby writes the method, whatever the class.
    # @rbs method: Target
    def writers(method) #: Array[[String, Source::Visit]]
      found = [] #: Array[[String, Source::Visit]]
      kind = method.kind
      @source.ruby_paths.each do |path|
        next unless @source.text(path).include?(method.bare)
        @source.each_visit(path) do |v|
          n = v.node
          own_kind = v.singleton ? :singleton : :instance
          hit =
            case n
            when Prism::DefNode
              n.name.to_s == method.name && ((v.singleton || n.receiver) ? :singleton : :instance) == kind
            when Prism::AliasMethodNode
              own_kind == kind && n.new_name.is_a?(Prism::SymbolNode) && n.new_name.unescaped == method.name
            when Prism::CallNode
              n.receiver.nil? && own_kind == kind && written_by_call?(n, method)
            else false
            end
          found << [path, v] if hit
        end
      end
      found
    end

    # The RBS says which classes stand behind an interface only as far as it
    # knows them. A class of the project that writes the method and that the
    # RBS does not give it could be passed in from untyped code.
    def check_unknown_writers #: void
      return unless @interface
      kinds = %i[instance singleton] #: Array[:instance | :singleton]
      kinds.each do |kind|
        writers(Target.new(target.owner, target.name, kind)).each do |path, v|
          next if suffixes(v.owner).any? { @hierarchy.answers?(_1, kind, target.name) }
          unknown_writer(path, v)
        end
        check_hidden_fits(kind)
      end
      @source.ruby_paths.each do |path|
        next unless @source.text(path).include?(target.bare)
        @source.each_visit(path) { |v| unknown_writer(path, v) if makes_member?(path, v) }
      end
    end

    # A class that has the target in the RBS, and another method of the
    # interface only in the Ruby, fits though the RBS does not say so.
    # @rbs kind: :instance | :singleton
    def check_hidden_fits(kind) #: void
      [@interface.to_s, *@interface_members.map { _1.delete_suffix("##{target.name}") }].uniq.each do |interface|
        (@hierarchy.interface_methods(interface) - [target.name]).each do |name|
          writers(Target.new(target.owner, name, kind)).each do |path, v|
            owner = suffixes(v.owner).find { @hierarchy.answers?(_1, kind, target.name) } or next
            next if @receivers.include?(owner) || @hierarchy.answers?(owner, kind, name)
            refuse(path, v.node.location.start_line, "#{owner} has #{name}, which the RBS does not declare, so it may stand behind #{interface}",
              "declare #{name} in the RBS of #{owner}, or rename by hand")
          end
        end
      end
    end

    # @rbs path: String
    # @rbs v: Source::Visit
    def unknown_writer(path, v) #: void
      refuse(path, v.node.location.start_line, "this gives an object the method #{target.name}, and the RBS does not know its class, so it may stand behind #{@interface}",
        "declare the class in the RBS, or rename by hand")
    end

    # `Struct.new(:total)` and `OpenStruct.new(total: 1)`, unless the RBS
    # gives the constant it is assigned to the method.
    # @rbs path: String
    # @rbs v: Source::Visit
    def makes_member?(path, v) #: bool
      n = v.node
      return false unless n.is_a?(Prism::CallNode) && %i[new define].include?(n.name)
      maker = n.receiver&.slice.to_s.delete_prefix("::")
      return false unless %w[Struct Data OpenStruct].include?(maker)
      named = Array(n.arguments&.arguments).any? do |a|
        case a
        when Prism::SymbolNode, Prism::StringNode then a.unescaped == target.bare
        when Prism::KeywordHashNode, Prism::HashNode
          a.elements.any? { |e| e.is_a?(Prism::AssocNode) && (k = e.key) && (k.is_a?(Prism::SymbolNode) || k.is_a?(Prism::StringNode)) && k.unescaped == target.bare }
        else false
        end
      end
      return named if maker == "OpenStruct" || !named
      name = member_class(path, n) or return true
      suffixes("#{v.owner == "::Object" ? "" : v.owner}::#{name}").none? { @hierarchy.answers?(_1, :instance, target.name) }
    end

    # The constant or the class that `Struct.new(...)` defines.
    # @rbs path: String
    # @rbs call: Prism::CallNode
    def member_class(path, call) #: String?
      found = nil #: String?
      @source.each_visit(path) do |visit|
        case (n = visit.node)
        when Prism::ConstantWriteNode then found = n.name.to_s if n.value.equal?(call)
        when Prism::ClassNode then found = n.constant_path.slice if n.superclass.equal?(call)
        end
      end
      found
    end

    # @rbs n: Prism::CallNode
    # @rbs method: Target
    def written_by_call?(n, method) #: bool
      args = Array(n.arguments&.arguments)
      symbol = ->(a) { (a.is_a?(Prism::SymbolNode) || a.is_a?(Prism::StringNode)) && a.unescaped == method.bare }
      case n.name
      when :attr_reader then !method.name.end_with?("=") && args.any?(&symbol)
      when :attr_writer then method.name.end_with?("=") && args.any?(&symbol)
      when :attr_accessor, :delegate, :delegate_missing_to then args.any?(&symbol)
      when :alias_method, :define_method then args.first ? symbol.(args.first) : false
      else false
      end
    end

    # A gem that looks the method up by name may call it on the project's
    # objects as a hook: ActionText asks `respond_to?(:attachable_...)`.
    # A method that hides one of Kernel's is one the libraries look up for
    # Kernel's sake, and an assumption says so already.
    def plan_libraries #: void
      return if @assumptions.any? { _1.reason.include?(" hides ::Kernel#") || _1.reason.include?(" hides ::Object#") }
      Libraries.lookups(target.name, private: private?).first(3).each do |gem, file, line|
        refuse(relative(file), line, "the gem #{gem} looks up #{target.name} by name, and may call it on the project's objects as a hook",
          "keep the name, or rename by hand once no object it handles answers it")
      end
    end

    # A template's Ruby is not in the calls the checker gave for the
    # project. Its text, a CSS class, a comment, and a local of its Ruby
    # are no places. Any other spelling is a call that may reach the
    # target: only the compiled templates can say which it reaches.
    # A noted text that does not stand for its file leaves the file with
    # the plain checker's calls, which miss what the notes resolve. When
    # the file spells the name, a call there may reach the target unseen.
    # A write over noted calls is checked on the notes written again, so it
    # needs the command that writes them.
    def plan_noted #: void
      templates = @templates or return
      root = @source.root
      templates.stale(root).each do |path, reason|
        next if File.file?(File.join(root, path)) && !@source.text(path).include?(target.bare)
        refuse(path, 1, "the checker reads this file with notes, and its noted text cannot be used: #{reason}",
          "write the noted texts again with the command that writes the templates folder")
      end
      used = templates.usable(root).first
      return if @compiles || used.nil?
      refuse(used.path, 1, "the checker's calls of this file come from its noted text, and no command writes the noted texts after the write",
        "pass --compile with the command that writes the templates folder")
    end

    def plan_templates #: void

      @source.template_paths.each do |path|
        all = TemplateText.new(path, @source.text(path)).spellings(target.bare).reject { _1.kind == :text }
        all.select { _1.kind == :literal }.each { template_literal(path, _1) }
        all = all.reject { _1.kind == :literal }
        spellings = all.reject { _1.kind == :local }
        next if spellings.empty?
        compiled = @templates if @templates&.compiled?
        entry = compiled&.entry(path)
        unless compiled && entry
          spellings.map(&:line).uniq.each do |line|
            if compiled
              refuse(path, line, "the compiled templates hold no text for this template, which names #{target.bare}",
                "compile every template the project has into the templates folder")
            else
              refuse(path, line, "a template names #{target.bare} in its Ruby, and the type checker does not read templates",
                "pass --templates with the compiled templates (docs/templates.md), or rename it in the template by hand")
            end
          end
          next
        end
        if (reason = entry.reason)
          spellings.map(&:line).uniq.each { refuse(path, _1, "the template names #{target.bare} in its Ruby, and it was not compiled: #{reason}", "rename it in the template by hand") }
          next
        end
        lines = spellings.map(&:line).uniq
        all.select { lines.include?(_1.line) }.group_by(&:line).each { |line, on_line| plan_template_line(path, entry, line, on_line) }
      end
    end

    # A literal in a template's Ruby is data, as in a Ruby file: it is
    # assumed only when its whole value names the method, or names it as
    # a route's action.
    # @rbs path: String
    # @rbs spelling: TemplateText::Spelling
    def template_literal(path, spelling) #: void
      value = spelling.literal.to_s
      if (action = value[%r{\A[a-z0-9_/]+#([^#\s]+)\z}, 1]) && names.include?(action)
        assume_literal(path, spelling.line, "the string #{value.inspect} names #{action} as an action, which a router calls by name")
      elsif names.include?(value)
        assume_literal(path, spelling.line, "a literal #{value.inspect} spells the name")
      end
    end

    # A line is a place only when every spelling of the name in its Ruby
    # is a call, a local, or a parameter of the compiled text, the template and the compiled text agree on which are locals, and the calls
    # either all reach the target or none does, unless both Ruby trees
    # identify the argument of a Jbuilder field at the same position.
    # @rbs path: String
    # @rbs entry: Templates::Entry
    # @rbs line: Integer
    # @rbs spellings: Array[TemplateText::Spelling]
    def plan_template_line(path, entry, line, spellings) #: void
      templates = @templates or return
      return refuse(path, line, "the type checker did not type the compiled text of this template", "fix the compiled template so the checker reads it") unless templates.typed?(entry)
      checked = templates.calls_on(entry, line, names)
      verdicts = checked.map do |call|
        verdict, reason, fix = verdict(call, source: false, decls: templates.decls(call))
        return refuse(path, line, reason.to_s, fix) if verdict == :refused
        return refuse(path, line, "the compiler made a call named #{target.bare} that the template does not spell", "rename it in the template by hand") if call.built?
        verdict
      end
      reaching = verdicts.count(:reaches)
      locals = templates.locals_on(entry, line, target.bare)
      calls = spellings.reject { _1.kind == :local }
      if line == 1 && verdicts.empty? && locals == 2 && spellings.one?
        original = TemplateText.first_expression(path, @source.text(path), spellings.fetch(0))
        # A render can omit a local and dispatch to a helper. Only a
        # separate class can be ruled out even if the view mixes in a module.
        if original && target.kind == :instance && @forwarders.empty? && @hierarchy.classes?(@owners)
          return if templates.bound_local?(entry, target.bare, original[0], original[1]) { |view|
            @hierarchy.separate_view?(view, @owners, target.bare) && templates.separate_view?(view, @owners, target.bare, @hierarchy)
          }
        end
      end
      if verdicts.size + locals != spellings.size
        refuse(path, line, "the line spells #{target.bare} #{spellings.size} times in its Ruby, and the compiled template has #{verdicts.size} calls and #{locals} locals of the name there",
          "rename it in the template by hand")
      # Each spelling is a local of the compiled text, and no object of the
      # owners is the view, so none of them is a call of the target.
      elsif verdicts.empty? && local_apart?(templates, entry)
        @left += spellings.size
      # A compiler can add a local for one render. If another omits
      # it, a bare name can call a helper even with no compiled call.
      elsif locals > spellings.size - calls.size || (reaching.positive? && locals != spellings.size - calls.size)
        refuse(path, line, "tydy and the compiled template do not agree which spellings of #{target.bare} on this line are locals",
          "check whether every render supplies #{target.bare} as a local. If omitted, the name may call a helper")
      elsif reaching.positive?
        if reaching != calls.size
          field = verdicts.index(:left)
          value = verdicts.index(:reaches)
          unless field && value && verdicts.size == 2 && locals.zero? &&
              templates.field_argument?(entry, @source.text(path), checked.fetch(field), checked.fetch(value), calls.fetch(1).from)
            return refuse(path, line, "on this line, a spelling of #{target.bare} reaches #{target} and another does not, and the compiled template does not say which is which",
              "split the line, or rename it in the template by hand")
          end
          calls = [calls.fetch(1)]
          @left += 1
        end
        return refuse(path, line, "the write changes a template, and no command compiles the templates after it", "pass --compile with the command that writes the templates folder") unless @compiles
        calls.each do |call|
          key = "#{target.bare}: " if call.shorthand
          @edits << Edit.new(path: path, from: call.from, to: key ? call.to + 1 : call.to, text: "#{key}#{new_bare}", why: "template call")
        end
      else
        @left += verdicts.size
      end
    end

    # @rbs templates: Templates
    # @rbs entry: Templates::Entry
    def local_apart?(templates, entry) #: bool
      target.kind == :instance && @forwarders.empty? && @hierarchy.classes?(@owners) && templates.name_apart?(entry, target.bare) do |view|
        @hierarchy.separate_view?(view, @owners, target.bare) && templates.separate_view?(view, @owners, target.bare, @hierarchy)
      end
    end

    # The actions `resources` and `resource` reach by their conventional
    # names, without spelling them.
    RESOURCE_ACTIONS = %w[index show new create edit update destroy].freeze #: Array[String]

    # The calls that draw a route whose first argument is its path, which
    # also names the action when nothing else does.
    ROUTE_VERBS = %i[get post put patch delete match].freeze #: Array[Symbol]

    # A router calls an action by its name, and Rails renders the template
    # of the action's name when the action renders nothing itself. Neither
    # is a call the type checker sees in the project's Ruby. The compiled
    # routes (docs/templates.md) make the router's calls places; without
    # them, an action that a route may reach without spelling it, or whose
    # name picks a template file, is refused.
    def plan_routes #: void
      return unless target.kind == :instance && !private? && controller?
      # A folder with noted texts alone compiled no template and no
      # routes file, so the routes are read as without one.
      if (templates = @templates) && templates.compiled?
        templates.rendered_by_default(family).each do |entry|
          refuse(entry.path, 1, "Rails renders this template by default for #{target.bare}, so its file name follows the action's name",
            "render the template by name in the action, or keep the name")
        end
        templates.unsettled.each do |u|
          next unless u.controllers.any? { |c| c == "*" || @receivers.include?(c) || @owners.any? { |o| c == o || @hierarchy.under?(o, c) } }
          refuse(u.path.to_s, u.line.to_i, "a route may reach #{target.bare} by name: #{u.reason}", "keep the name, or rename by hand")
        end
        templates.routes.each { plan_route_file(templates, _1) }
        @source.ruby_paths.select { _1.start_with?("config/routes") && !templates.route(_1) }.each do |path|
          refuse(path, 1, "the compiled templates hold no text for this routes file", "compile every routes file into the templates folder")
        end
      else
        unconventional = !RESOURCE_ACTIONS.include?(target.bare)
        @source.ruby_paths.select { _1.start_with?("config/routes") }.each do |path|
          next if unconventional
          @source.text(path).each_line.with_index(1) do |text, line|
            named = text[/\bresources?\b\s*\(?\s*:(\w+)/, 1] or next
            next unless text.include?("controller:") || controller_dirs.any? { |dir| [named, "#{named}s"].include?(dir.split("/").last) }
            refuse(path, line, "a resources route may reach #{target.bare} without spelling it, and tydy does not read routes",
              "pass --templates with the compiled routes (docs/templates.md), or keep the name")
          end
        end
        @source.template_paths.each do |path|
          next unless File.basename(path).split(".").first == target.bare && controller_dirs.any? { |dir| File.dirname(path).end_with?(dir) }
          refuse(path, 1, "Rails renders this template by default for #{target.bare}, so its file name follows the action's name",
            "render the template by name in the action, or keep the name")
        end
      end
    end

    # @rbs templates: Templates
    # @rbs route: Templates::Route
    def plan_route_file(templates, route) #: void
      path = route.path
      if (reason = route.reason)
        return refuse(path, 1, "a route of this file may reach #{target.bare}, and it was not compiled: #{reason}", "keep the name, or rename by hand")
      end
      return refuse(path, 1, "the type checker did not type the compiled routes", "fix the compiled routes so the checker reads them") unless templates.route_typed?(route)
      literals = route_literals(path)
      templates.route_calls(route, names).each do |line, calls|
        verdicts = calls.map do |call|
          next :left if draws_nothing?(call)
          verdict, reason, fix = verdict(call, source: false, decls: templates.decls(call))
          next refuse(path, line, reason.to_s, fix) if verdict == :refused
          verdict
        end
        reaching = verdicts.count(:reaches)
        next @left += verdicts.size if reaching.zero?
        spelled = literals.fetch(line, [])
        # Rails draws PATCH and PUT for the same resource update. Count
        # them together only if both reach this action and no other route
        # on the line spells the name.
        paired = target.bare == "update" && spelled.one? && spelled.fetch(0)[2] == :resource &&
                 verdicts.size == 2 && resource_update?(@source.text(path).lines.fetch(line - 1))
        if spelled.empty?
          refuse(path, line, "a route on this line reaches #{target} without spelling its name", "name the action in the route, or keep the name")
        elsif reaching != verdicts.size || (!paired && spelled.size != verdicts.size)
          refuse(path, line, "this line spells #{target.bare} #{spelled.size} times, and its routes call #{target.bare} #{verdicts.size} times, #{reaching} of them on #{target}",
            "split the line, or rename it in the route by hand")
        elsif (fixed = spelled.find { _1[2] == :resource })
          refuse(path, line, "#{fixed[3]} reaches #{target.bare} by its conventional name", "keep the name")
        elsif !@compiles
          refuse(path, line, "the write changes a route, and no command compiles the routes after it", "pass --compile with the command that writes the templates folder")
        else
          spelled.each do |from, to, kind, _|
            text = kind == :path ? "#{@source.text(path).byteslice(from...to)}, action: :#{new_bare}" : new_bare
            @edits << Edit.new(path: path, from: from, to: to, text: text, why: "route")
          end
        end
      end
    end

    # A path or helper called update is not evidence of a fixed action.
    # Limit the duplicate count to a single resource declaration.
    # @rbs line: String
    def resource_update?(line) #: bool
      tree = Prism.parse(line)
      body = tree.value.statements.body
      return false unless tree.success? && body.one?
      call = body.first
      return false unless call.is_a?(Prism::CallNode) && !call.receiver && !call.block && %i[resource resources].include?(call.name)
      args = Array(call.arguments&.arguments)
      options = args.last
      return false unless args.size == 2 && args.first.is_a?(Prism::SymbolNode) && options.is_a?(Prism::KeywordHashNode)
      pairs = options.elements.reject do |entry|
        entry.is_a?(Prism::AssocNode) && entry.key.is_a?(Prism::SymbolNode) && entry.key.unescaped == "param" && entry.value.is_a?(Prism::SymbolNode)
      end
      pair = pairs.first
      return false unless pairs.one? && pair.is_a?(Prism::AssocNode) && pair.key.is_a?(Prism::SymbolNode) && pair.key.unescaped == "only"
      value = pair.value
      actions = value.is_a?(Prism::ArrayNode) ? value.elements : [value]
      actions.all? { _1.is_a?(Prism::SymbolNode) } && actions.any? { _1.is_a?(Prism::SymbolNode) && _1.unescaped == "update" }
    end

    # Whether a route names an action that its controller does not have, as
    # `resource :profile` names seven. The compiled text makes the controller
    # with `new` where it calls the action, so the object is of that class and
    # of none below it, and the call reaches no method of another class.
    # Anywhere else a call that the checker cannot resolve may stand on an
    # object of another class than the checker says. A module of the family
    # may be one that the controller has and its RBS leaves out.
    # @rbs call: Calls::Call
    def draws_nothing?(call) #: bool
      type = call.receiver_type.to_s
      return false unless call.kind == "no_method" && !@owners.include?(type) && @hierarchy.classes?(@owners) && @hierarchy.raises_on?(type, call.name)
      # The checker's line about this call keeps the old name.
      @past_nil_calls[[call.path, call.line, call.name]] = false
      true
    end

    # The literals of a routes file that spell the target's name, by line:
    # the location to write, and what it is. `:path` is a verb's path that
    # also names the action, which keeps the path and names the action
    # apart; `:action` is the name alone (`action: :x`, `to: "c#x"`);
    # `:resource` is a name `resources` fixes (`only: [:x]`).
    # @rbs path: String
    def route_literals(path) #: Hash[Integer, Array[[Integer, Integer, Symbol, String]]]
      found = Hash.new { |h, k| h[k] = [] } #: Hash[Integer, Array[[Integer, Integer, Symbol, String]]]
      route_literal_walk(Prism.parse(@source.text(path)).value, nil, found)
      found
    end

    # @rbs node: Prism::Node
    # @rbs call: Prism::CallNode?
    # @rbs found: Hash[Integer, Array[[Integer, Integer, Symbol, String]]]
    def route_literal_walk(node, call, found) #: void
      # `as:` names the route's helper (`top_path`), never the action.
      return if node.is_a?(Prism::AssocNode) && (key = node.key).is_a?(Prism::SymbolNode) && key.unescaped == "as"

      if node.is_a?(Prism::CallNode) && (ROUTE_VERBS.include?(node.name) || %i[resources resource].include?(node.name))
        call = node
      elsif call && (node.is_a?(Prism::SymbolNode) || node.is_a?(Prism::StringNode))
        value = node.unescaped
        loc = node.is_a?(Prism::SymbolNode) ? node.value_loc : node.content_loc
        if loc && value == target.bare
          kind = %i[resources resource].include?(call.name) ? :resource : (call.arguments&.arguments&.first.equal?(node) ? :path : :action)
          found[node.location.start_line] << [loc.start_offset, loc.end_offset, kind, "#{call.name} on line #{call.location.start_line}"]
        elsif loc && node.is_a?(Prism::StringNode) && value.match?(%r{\A[a-z0-9_/]+##{Regexp.escape(target.bare)}\z})
          at = loc.start_offset + value.bytesize - target.bare.bytesize
          found[node.location.start_line] << [at, at + target.bare.bytesize, :action, "to"]
        end
      end
      node.compact_child_nodes.each { route_literal_walk(_1, call, found) }
    end

    # Whether a router may call the target: a class that has it is named as a
    # controller, or is below one of Rails' controllers. The owner may be a
    # module that a controller includes, whose methods are its actions.
    def controller? #: bool
      @receivers.any? { |o| o.end_with?("Controller") || %w[::ActionController::Base ::ActionController::API ::ActionController::Metal].any? { @hierarchy.under?(o, _1) } }
    end

    # The view folders of the target's owners (`::Admin::PostsController`
    # renders from `admin/posts`).
    def controller_dirs #: Array[String]
      @receivers.select { _1.end_with?("Controller") }.map do |o|
        o.delete_prefix("::").delete_suffix("Controller").split("::").map { |part| part.gsub(/([a-z\d])([A-Z])/, '\1_\2').downcase }.join("/")
      end
    end
  end
end
