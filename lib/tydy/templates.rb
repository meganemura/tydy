# frozen_string_literal: true
# rbs_inline: enabled

require "digest"
require "json"
require "prism"

module Tydy
  # The compiled templates a caller hands tydy (docs/templates.md): for
  # each template of the project, a Ruby text whose line N is the
  # template's line N, and the type checker's calls over those texts. The
  # type checker does not read templates, so this is the one way tydy
  # learns what a call in a template reaches. It knows no template syntax
  # (TemplateText) and compiles nothing.
  #
  # The same folder can hold noted texts: a Ruby file of the project with
  # the comments a generator hands its own checker (`@type self`,
  # `@implements`), with every line and column kept. tydy reads that file's
  # calls from the folder in place of the plain file's, so a call that the
  # checker resolves only with a note is a call tydy can follow.
  class Templates
    # @rbs @dir: String
    # @rbs @stale: Hash[String, String]?
    # @rbs @trees: Hash[String, Prism::Node?]
    # @rbs @view_hierarchy: Hierarchy?
    # @rbs @entries: Hash[String, Entry]
    # @rbs @locals: Hash[String, Hash[Integer, Array[Symbol]]]

    # `compiled` is nil when the caller could not compile the template, and
    # `reason` says why.
    # `default_render` names the actions whose implicit render picks this
    # file: its name follows theirs.
    Entry = Data.define(:path, :handler, :compiled, :reason, :default_render)

    # A routes file: line N of `compiled` calls, on an instance of its
    # controller, each action that a route defined on line N reaches.
    # `compiled` is nil when the caller could not compile it, and `reason`
    # says why.
    Route = Data.define(:path, :compiled, :reason)

    # A route that is no call of the compiled text: one with no source
    # location, or whose controller or action is not a literal. It may reach
    # a public method of each of `controllers` ("*" is any controller).
    Unsettled = Data.define(:path, :line, :reason, :controllers)

    # A noted text: `text` is the noted Ruby of the project file `path`,
    # relative to the folder, and `original` the SHA-256 of the file's bytes
    # when the generator read it.
    Noted = Data.define(:path, :text, :original)

    attr_reader :noted #: Array[Noted]

    attr_reader :routes #: Array[Route]

    attr_reader :unsettled #: Array[Unsettled]

    attr_reader :calls #: Calls

    # The calls that reach no object of some classes, by the generator's word.
    attr_reader :apart #: Apart

    # A declaration of the compiled code that stands for methods of the
    # project, such as the view's copy of a controller's `helper_method`:
    # a call that reaches it reaches them.
    attr_reader :forwards #: Hash[String, Array[String]]

    # @rbs dir: String
    def self.read(dir) #: Templates
      manifest = File.join(dir, "templates.json")
      raise Error, "#{manifest} is missing" unless File.file?(manifest)
      json = JSON.parse(File.read(manifest))
      raise Error, "#{manifest} is version #{json["version"].inspect}, and tydy reads version 1" unless json["version"] == 1
      list = Array(json["templates"]) #: Array[Hash[String, untyped]]
      entries = list.map do |t|
        compiled = t["compiled"]&.to_s
        Entry.new(path: t.fetch("path").to_s, handler: t["handler"].to_s, compiled: compiled,
                  reason: compiled ? nil : (t["reason"] || "the caller did not compile it").to_s,
                  default_render: (t["default_render"] || []).map { _1.to_s })
      end
      route_list = Array(json["routes"]) #: Array[Hash[String, untyped]]
      routes = route_list.map do |r|
        compiled = r["compiled"]&.to_s
        Route.new(path: r.fetch("path").to_s, compiled: compiled, reason: compiled ? nil : (r["reason"] || "the caller did not compile it").to_s)
      end
      unsettled_list = Array(json["unsettled_routes"]) #: Array[Hash[String, untyped]]
      unsettled = unsettled_list.map do |u|
        Unsettled.new(path: u["path"]&.to_s, line: u["line"]&.to_i, reason: u.fetch("reason").to_s, controllers: (u["controllers"] || []).map { _1.to_s })
      end
      given = json["forwards"] || {} #: Hash[String, Array[String]]
      forwards = given.to_h { |k, v| [k.to_s, v.map(&:to_s)] }
      noted_list = Array(json["noted"]) #: Array[Hash[String, untyped]]
      noted = noted_list.map { Noted.new(path: _1.fetch("path").to_s, text: _1.fetch("text").to_s, original: _1.fetch("original").to_s) }
      new(dir, entries, Calls.read(File.join(dir, "calls.json")).past_nil, forwards: forwards, routes: routes, unsettled: unsettled, noted: noted, apart: Apart.of(json["apart"]))
    end

    # @rbs dir: String
    # @rbs entries: Array[Entry]
    # @rbs calls: Calls
    # @rbs forwards: Hash[String, Array[String]]
    # @rbs routes: Array[Route]
    # @rbs unsettled: Array[Unsettled]
    # @rbs noted: Array[Noted]
    # @rbs apart: Apart
    def initialize(dir, entries, calls, forwards: {}, routes: [], unsettled: [], noted: [], apart: Apart.new([], {})) #: void
      @apart = apart
      @noted = noted
      @stale = nil
      @routes = routes
      @unsettled = unsettled
      @dir = dir
      @entries = entries.to_h { [_1.path, _1] }
      @calls = calls
      @forwards = forwards
      @locals = {}
      @trees = {}
    end

    # Whether the folder compiled any template or routes file. A generator
    # that checks no template writes a folder with its noted texts alone,
    # and then a template or a routes file is read as without a folder.
    def compiled? = !@entries.empty? || !@routes.empty? #: bool

    # The noted texts tydy cannot use, by project file, with why: the file
    # changed or went away after the generator read it, or the folder's
    # calls hold none for the text. A plain file's calls stand for such a
    # file, and those miss what the notes give, so a rename that may reach
    # it refuses rather than read them.
    # @rbs root: String
    def stale(root) #: Hash[String, String]
      if (kept = @stale)
        return kept
      end
      out = {} #: Hash[String, String]

      noted.each do |n|
        file = File.join(root, n.path)
        reason = if !File.file?(file)
          "the file is gone"
        elsif Digest::SHA256.file(file).hexdigest != n.original
          "the file changed after the noted text was written"
        elsif !calls.ruby_paths.include?(n.text)
          "the folder's calls hold none for its noted text"
        end
        out[n.path] = reason if reason
      end
      @stale = out
    end


    # The noted texts that stand for their files.
    # @rbs root: String
    def usable(root) #: Array[Noted]
      noted.reject { stale(root).key?(_1.path) }
    end

    # The project's calls with each usable noted text's calls in place of
    # its file's, at the file's path. The noted text keeps every line and
    # column, so a call there is a call of the file.
    # @rbs project: Calls
    # @rbs root: String
    def merge(project, root) #: Calls
      by_text = usable(root).to_h { [_1.text, _1.path] }
      return project if by_text.empty?
      noted = calls.files.filter_map { |f| (path = by_text[f["path"].to_s]) ? [path, f.merge("path" => path)] : nil }.to_h
      files = project.files.map { noted.fetch(_1["path"].to_s, _1) }
      Calls.new(project.json.merge("files" => files), env: project.env, type_argument_sites: project.type_argument_sites)
    end

    # The declarations a call of a compiled template reaches, through the

    # forwards.
    # @rbs call: Calls::Call
    def decls(call) #: Array[String]
      call.decls.flat_map { forwards.fetch(_1, [_1]) }.uniq
    end

    # The template or the routes file that a compiled text was made from.
    # @rbs path: String
    def source_of(path) #: String?
      (@entries.values.find { _1.compiled == path } || routes.find { _1.compiled == path })&.path
    end

    # The Ruby that a template or a routes file was compiled to, by the path
    # that the calls name.
    # @rbs path: String
    def ruby(path) #: Prism::Node?
      file = File.join(@dir, path)
      Prism.parse_file(file).value if File.file?(file)
    end

    # @rbs path: String
    def entry(path) #: Entry?
      @entries[path]
    end

    # The tree of the Ruby that a template was compiled to, or nil where the
    # folder has none that parses.
    # @rbs path: String
    def compiled_tree(path) #: Prism::Node?
      return @trees[path] if @trees.key?(path)
      compiled = entry(path)&.compiled
      file = compiled && File.join(@dir, compiled)
      result = Prism.parse(File.binread(file)) if file && File.file?(file)
      @trees[path] = result&.success? ? result.value : nil
    end

    # @rbs path: String
    def route(path) #: Route?
      routes.find { _1.path == path }
    end

    # The templates whose file name follows one of the declarations.
    # @rbs decls: Array[String]
    def rendered_by_default(decls) #: Array[Entry]
      @entries.values.select { (_1.default_render & decls).any? }
    end

    # The calls of a compiled routes text with one of the names, by line.
    # @rbs route: Route
    # @rbs names: Array[String]
    def route_calls(route, names) #: Hash[Integer, Array[Calls::Call]]
      names.flat_map { calls.named(_1) }.select { _1.path == route.compiled }.uniq.group_by(&:line)
    end

    # Whether the checker typed the compiled routes text.
    # @rbs route: Route
    def route_typed?(route) #: bool
      calls.ruby_paths.include?(route.compiled) && !calls.untyped_paths.include?(route.compiled)
    end

    # Whether the checker typed the compiled text of the template.
    # @rbs entry: Entry
    def typed?(entry) #: bool
      calls.ruby_paths.include?(entry.compiled) && !calls.untyped_paths.include?(entry.compiled)
    end

    # The calls on line `line` of the compiled text with one of the names.
    # @rbs entry: Entry
    # @rbs line: Integer
    # @rbs names: Array[String]
    def calls_on(entry, line, names) #: Array[Calls::Call]
      names.flat_map { calls.named(_1) }.select { _1.path == entry.compiled && _1.line == line }.uniq
    end

    # The template checker can have declarations the application checker
    # never saw. An empty class reopening in the project proves nothing
    # about a superclass in the generated signatures.
    # @rbs view: String
    # @rbs owners: Array[String]
    # @rbs name: String
    # @rbs project: Hierarchy
    def separate_view?(view, owners, name, project) #: bool
      paths = Dir.glob("**/*.rbs", File::FNM_DOTMATCH, base: @dir)
      if paths.empty? && calls.signature_paths.empty?
        # Without a second signature set, require the project to give the
        # view a known base. An empty reopening does not establish one.
        return project.under?(view, "::ActionView::Base")
      end
      return false unless (paths - calls.signature_paths).empty?

      hierarchy = @view_hierarchy ||= Hierarchy.load(calls, @dir)
      hierarchy.classes?(owners) && hierarchy.separate_view?(view, owners, name)
    rescue RBS::BaseError, StandardError
      false
    end

    # Whether a bare name in the template can reach no method of the owners,
    # also where a render leaves the local of the name out: then the view
    # answers it, or raises, and the block says that the view and the owners
    # have nothing to do with each other. A view may forward the name to a
    # controller, so no forwarded one counts.
    # @rbs entry: Entry
    # @rbs bare: String
    # @rbs &separate: (String) -> bool
    def name_apart?(entry, bare) #: bool
      return false if forwards.any? { |key, methods| key.end_with?("##{bare}") || methods.any? { _1.end_with?("##{bare}") } }
      path = File.join(@dir, entry.compiled.to_s)
      view = view_of(File.open(path, &:gets).to_s) if File.file?(path)
      !view.nil? && yield(view)
    end

    # The class that the first line of a compiled template opens.
    # @rbs line: String
    def view_of(line) #: String?
      view = line[/\Aclass ((?:::)?[A-Z]\w*(?:::[A-Z]\w*)*); def template\(/, 1]
      "::#{view.delete_prefix("::")}" if view
    end

    # A compiler can bind a local from local_assigns before the first
    # expression. Match the original Ruby to a unique place in the compiled
    # line and require an actual local read at the same byte in that Ruby.
    # @rbs entry: Entry
    # @rbs bare: String
    # @rbs code: String
    # @rbs offset: Integer
    # @rbs &separate: (String) -> bool
    def bound_local?(entry, bare, code, offset) #: bool
      # Some renders can omit a local and fall back to a forwarded helper.
      return false if forwards.any? { |key, methods| key.end_with?("##{bare}") || methods.any? { _1.end_with?("##{bare}") } }
      path = File.join(@dir, entry.compiled.to_s)
      return false unless File.file?(path) && bare.match?(/\A[a-z_]\w*\z/)
      helper = /\A(?:[a-z_]\w*\.)?[a-z_]\w*[!?]?/
      return false unless code.match?(/#{helper}(?:\(#{Regexp.escape(bare)}\)| +#{Regexp.escape(bare)} +do)\z/)
      text = File.binread(path)
      line = text.lines.first or return false
      view = view_of(line) or return false
      return false unless yield(view)
      start = line.index(code) or return false
      return false unless start == line.rindex(code)
      result = Prism.parse(text)
      return false unless result.success?
      tree = result.value
      # The local may itself supply a name to a reflective call. A match
      # for the local does not tell us what that call will dispatch to.
      return false if tree.breadth_first_search do |node|
        node.is_a?(Prism::BlockArgumentNode) ||
          (node.is_a?(Prism::CallNode) && (Source::DISPATCH.include?(node.name) ||
            %i[eval instance_eval class_eval module_eval to_proc].include?(node.name) ||
            node.name.to_s.match?(/(?:\A|_)methods\z/) ||
            node.name.to_s.delete_suffix("=") == bare))
      end
      binding = tree.breadth_first_search do |node|
        node.is_a?(Prism::LocalVariableWriteNode) && node.name.to_s == bare &&
          node.location.end_offset <= start && node.value.slice == "local_assigns[:#{bare}]"
      end
      return false unless binding
      # Accept a direct argument only. A value used inside a larger
      # expression can help construct a method name.
      !tree.breadth_first_search do |node|
        next false unless node.is_a?(Prism::CallNode)
        args = Array(node.arguments&.arguments)
        arg = args.first
        args.one? && arg.is_a?(Prism::LocalVariableReadNode) && arg.name.to_s == bare &&
          arg.location.start_offset == start + offset
      end.nil?
    end

    # A Jbuilder line can name a field and a call that supplies its
    # value. Only the argument may change. Check both Ruby trees since
    # a compiler can move an expression or give it a different parse.
    # @rbs entry: Entry
    # @rbs source: String
    # @rbs field: Calls::Call
    # @rbs value: Calls::Call
    # @rbs at: Integer
    def field_argument?(entry, source, field, value, at) #: bool
      return false unless entry.handler == "jbuilder" && entry.path.end_with?(".jbuilder")
      return false unless field.name == value.name && field.line == value.line && field.line.positive?
      return false unless field.kind == "typed" && field.decls.any? && [field, value].all? { _1.node == "send" }
      # The caller knows what the value reaches, also where it has no type and
      # the folder says what it stands on.
      return false unless value.kind == "untyped" || (value.kind == "typed" && value.decls.any?)
      path = File.join(@dir, entry.compiled.to_s)
      return false unless File.file?(path)

      compiled = File.binread(path)
      line = source.lines[field.line - 1]
      return false unless line && line.ascii_only? && line == compiled.lines[field.line - 1]

      nested_at?(source, field, value, at) && nested_at?(compiled, field, value, nil)
    end

    # @rbs text: String
    # @rbs field: Calls::Call
    # @rbs value: Calls::Call
    # @rbs at: Integer?
    def nested_at?(text, field, value, at) #: bool
      parsed = Prism.parse(text.dup.force_encoding(Encoding::UTF_8))
      return false unless parsed.success?

      !parsed.value.breadth_first_search do |node|
        next false unless node.is_a?(Prism::CallNode) && matches_call?(node, field)
        args = node.arguments&.arguments
        next false unless args && args.one?
        arg = args.first
        next false unless arg.is_a?(Prism::CallNode) && matches_call?(arg, value)
        next false unless arg.arguments.nil? && node.location.end_offset == arg.location.end_offset

        at.nil? || arg.message_loc&.start_offset == at
      end.nil?
    end

    # @rbs node: Prism::CallNode
    # @rbs call: Calls::Call
    def matches_call?(node, call) #: bool
      loc = node.location
      !node.receiver.nil? && !node.block && node.call_operator == "." && node.message == call.name &&
        loc.start_line == call.line && loc.start_column == call.column &&
        loc.end_line == call.line && call.data.dig("end", "line") == loc.end_line &&
        call.data.dig("end", "column") == loc.end_column
    end

    # How many locals and parameters named `bare` the compiled text has on
    # a line: those spellings in the template are no call.
    # @rbs entry: Entry
    # @rbs line: Integer
    # @rbs bare: String
    def locals_on(entry, line, bare) #: Integer
      lines = @locals[entry.compiled.to_s] ||= locals(entry)
      lines.fetch(line, []).count(bare.to_sym)
    end

    private

    # @rbs entry: Entry
    def locals(entry) #: Hash[Integer, Array[Symbol]]
      path = File.join(@dir, entry.compiled.to_s)
      found = Hash.new { |h, k| h[k] = [] } #: Hash[Integer, Array[Symbol]]
      return found unless File.file?(path)
      result = Prism.parse_file(path)
      TemplateText.locals(result.value).each { |loc, name| found[loc.start_line] << name }
      found
    end
  end
end
