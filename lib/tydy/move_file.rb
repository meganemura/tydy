# frozen_string_literal: true
# rbs_inline: enabled

require "fileutils"
require "pathname"

module Tydy
  # Files moved to another folder of the project, with every path that
  # reaches them: requires, the paths a file builds on its own place, and
  # the paths other files spell from the project's root. The classes keep
  # their names, so this is for a project that requires its files: where an
  # autoloader reads the constant from the path, `tydy class --move-file` is
  # the step. A path that Ruby computes is not guessed, it refuses.
  class MoveFile
    # @rbs @calls: Calls
    # @rbs @source: Source
    # @rbs @directory_override: bool?
    # @rbs @folder: String
    # @rbs @features: Hash[String, String]
    # @rbs @files: Array[String]

    # The folders a gem or its tests put on the load path.
    LOAD_ROOTS = %w[lib test spec].freeze #: Array[String]

    # Calls that take a feature or a path looked up on the load path.
    FEATURES = %i[require load autoload].freeze #: Array[Symbol]

    # `__FILE__` handed to one of these reads the file's own text, wherever
    # it lies.
    OWN_TEXT = %i[read binread file foreach readlines].freeze #: Array[Symbol]

    attr_reader :edits #: Array[Rename::Edit]
    attr_reader :blockers #: Array[Rename::Blocker]
    attr_reader :assumptions #: Array[Rename::Assumption]

    # Each moved file, by its path before.
    attr_reader :moves #: Hash[String, String]

    # @rbs calls: Calls
    # @rbs source: Source
    # @rbs files: Array[String]
    # @rbs folder: String
    def initialize(calls, source, files:, folder:) #: void
      @calls = calls
      @source = source
      @folder = clean(folder)
      @edits = []
      @blockers = []
      @assumptions = []
      @moves = {}
      @files = source.project_files.select { File.file?(full(_1)) && !File.symlink?(full(_1)) }
      files.each { move(clean(_1)) }
      @features = moves.keys.to_h { [_1.delete_suffix(".rb"), _1] }
      plan if blockers.empty?
      @blockers = @blockers.uniq
      @assumptions = @assumptions.uniq
    end

    def ok? #: bool
      blockers.empty?
    end

    # Writes the edits, then moves the files, and gives back each file's
    # text before, by its path before.
    def write #: Hash[String, String]
      before = moves.keys.to_h { [_1, File.binread(full(_1))] }
      edits.group_by(&:path).each do |path, list|
        before[path] ||= File.binread(full(path))
        out = before.fetch(path).dup
        list.sort_by { -_1.from }.each { |e| out[e.from...e.to] = e.text.b }
        # Writing in place keeps the file's mode.
        File.binwrite(full(path), out)
      end
      moves.each do |from, to|
        FileUtils.mkdir_p(File.dirname(full(to)))
        File.rename(full(from), full(to))
      end
      before
    end

    # @rbs before: Hash[String, String]
    def put_back(before) #: void
      moves.each { |from, to| File.rename(full(to), full(from)) }
      before.each { |path, text| File.binwrite(full(path), text) }
      moves.values.map { File.dirname(_1) }.uniq.sort_by { -_1.size }.each do |dir|
        while dir != "." && Dir.exist?(full(dir)) && Dir.empty?(full(dir))
          Dir.rmdir(full(dir))
          dir = File.dirname(dir)
        end
      end
    end

    # Each call and each diagnostic after the write against the ones before,
    # with a moved file read at its new path. No edit adds or removes a line.
    # @rbs before: Calls
    # @rbs after: Calls
    def differences(before, after) #: Array[[String, Integer, Integer]]
      a = keys(before, moves)
      b = keys(after, {})
      (a.keys | b.keys).filter_map { |k| [k, a[k].to_i, b[k].to_i] unless a[k] == b[k] }
    end

    private

    # @rbs path: String
    def clean(path) #: String
      Pathname(path).cleanpath.to_s
    end

    # @rbs path: String
    def full(path) #: String
      File.join(@source.root, path)
    end

    # @rbs calls: Calls
    # @rbs paths: Hash[String, String]
    def keys(calls, paths) #: Hash[String, Integer]
      list = calls.each_call.map do |c|
        [paths.fetch(c.path, c.path), c.line, c.name, c.kind, fresh(c.receiver_type), fresh(c.data["return_type"]), c.decls.sort].to_s
      end
      list += calls.diagnostics.map { |path, d| [paths.fetch(path, path), d.dig("start", "line"), d["code"], fresh(d["message"].to_s)].to_s }
      # A file with no call is in the program too, and a move can take it
      # out of what the Steepfile checks.
      list += calls.files.map { |file| ["file", paths.fetch(file["path"].to_s, file["path"].to_s), file["status"]].to_s }
      list.tally
    end

    # @rbs text: String?
    def fresh(text) #: String?
      text && Calls.comparable(text)
    end

    # @rbs path: String
    def move(path) #: void
      return refuse(path, 0, "#{path} is outside the project") if [path, @folder].any? { _1.start_with?("..", "/") }
      return refuse(path, 0, "#{path} is not a file git lists in the project") unless @files.include?(path)
      return refuse(path, 0, "#{path} is no Ruby or JSON file", "move it by hand") unless @source.ruby_paths.include?(path) || path.end_with?(".json")
      add(path, @folder == "." ? File.basename(path) : File.join(@folder, File.basename(path)))
      generated(path) if path.end_with?(".rb")
    end

    # @rbs from: String
    # @rbs to: String
    def add(from, to) #: void
      return refuse(from, 0, "#{from} is in #{@folder} already") if from == to
      return refuse(from, 0, "#{to} exists already") if File.exist?(full(to)) || moves.value?(to)
      moves[from] = to
    end

    # rbs-inline writes the signatures of lib/a/b.rb to a/b.rbs under its
    # output folder and names its source in the first line. The next run
    # writes the new path, so the file at the old one would declare the
    # same names a second time.
    # @rbs path: String
    def generated(path) #: void
      to = moves[path] or return
      @files.each do |sig|
        next unless sig.end_with?(".rbs") && File.open(full(sig), "rb") { _1.gets.to_s }.start_with?("# Generated from #{path} with RBS::Inline")
        root = path.delete_suffix(".rb").split("/")
        out = sig.delete_suffix(".rbs").split("/")
        while root.any? && root.last == out.last
          root.pop
          out.pop
        end
        source = root.empty? ? "" : "#{root.join("/")}/"
        next refuse(sig, 1, "#{to} is outside #{source}, whose signatures rbs-inline writes here", "choose a folder in #{source}") unless to.start_with?(source)
        add(sig, [*out, "#{to.delete_prefix(source).delete_suffix(".rb")}.rbs"].join("/"))
      end
    end

    def plan #: void
      return if autoloaded?
      @source.ruby_paths.each { ruby(_1) if File.file?(full(_1)) && !File.symlink?(full(_1)) }
      return unless blockers.empty?
      @files.each { mentions(_1) }
    end

    # An autoloader reads the constant from the path, so a file that moves
    # must rename its class.
    def autoloaded? #: bool
      found = moves.keys.find { _1.start_with?("app/") }
      found ||= moves.keys.find { _1.start_with?("lib/") } if loader?
      return false unless found
      refuse(found, 1, "an autoloader finds the constant by the path of #{found}", "rename the class with its file: tydy class OLD NEW --move-file")
      true
    end

    # Whether the gem makes a Zeitwerk loader for its lib/, which it does in
    # lib/ itself. A script or a test elsewhere may make one for other files.
    def loader? #: bool
      @source.ruby_paths.any? do |path|
        next false unless path.start_with?("lib/") && File.file?(full(path)) && @source.text(path).include?("Zeitwerk")
        !@source.tree(path).value.breadth_first_search do |node|
          node.is_a?(Prism::CallNode) && %i[new for_gem for_gem_extension].include?(node.name) && %w[Zeitwerk::Loader ::Zeitwerk::Loader].include?(node.receiver&.slice)
        end.nil?
      end
    end

    # @rbs path: String
    def ruby(path) #: void
      walk(path, @source.tree(path).value, [])
    end

    # @rbs path: String
    # @rbs node: Prism::Node
    # @rbs around: Array[Prism::Node]
    def walk(path, node, around) #: void
      case node
      when Prism::CallNode
        return if call(path, node)
        own_place(path, node, around) if node.name == :__dir__ && node.receiver.nil?
      when Prism::SourceFileNode
        own_place(path, node, around)
      when Prism::StringNode
        pattern(path, node)
      end
      inner = [*around, node]
      node.compact_child_nodes.each { walk(path, _1, inner) }
    end

    # Reads a call that takes a path. True where the call was read whole.
    # @rbs path: String
    # @rbs node: Prism::CallNode
    def call(path, node) #: bool
      given = node.arguments&.arguments || []
      if node.receiver.nil? && node.name == :require_relative
        literal = given.first
        if literal.is_a?(Prism::StringNode)
          relative(path, literal, File.dirname(path), File.dirname(moves.fetch(path, path)), feature: true)
          return true
        end
        computed(path, node, literal, File.dirname(path))
      elsif (node.receiver.nil? || node.receiver&.slice == "Kernel") && FEATURES.include?(node.name)
        literal = node.name == :autoload ? given[1] : given.first
        if literal.is_a?(Prism::StringNode)
          feature(path, literal)
          return true
        end
      elsif %w[File ::File].include?(node.receiver&.slice)
        return joined(path, node, given)
      end
      false
    end

    # `File.expand_path("x", __dir__)`, the same with `__FILE__` as the
    # base, and `File.join(__dir__, "x")`.
    # @rbs path: String
    # @rbs node: Prism::CallNode
    # @rbs given: Array[Prism::Node]
    def joined(path, node, given) #: bool
      return false unless given.size == 2
      literal, place = node.name == :join ? given.reverse : given
      return false unless %i[join expand_path].include?(node.name) && literal.is_a?(Prism::StringNode) && place
      if node.name == :expand_path && place.is_a?(Prism::SourceFileNode)
        relative(path, literal, path, moves.fetch(path, path), expand: true)
      elsif local_directory?(place)
        refuse(path, place.location.start_line, "__dir__ is a local variable", "rename the local before moving the file") if moves.key?(path)
        return false
      elsif own_folder?(place) || (node.name == :expand_path && directory_string?(path, place))
        return false if place.slice.start_with?("__dir__") && directory_override?(path)
        relative(path, literal, File.dirname(path), File.dirname(moves.fetch(path, path)), expand: node.name == :expand_path)
      else
        return false
      end
      true
    end

    # The same spelling can read a local with a base unrelated to this file.
    # @rbs node: Prism::Node
    def local_directory?(node) #: bool
      node = node.left if node.is_a?(Prism::OrNode)
      base = node.is_a?(Prism::CallNode) && node.slice == "__dir__.to_s" ? node.receiver : node
      base.is_a?(Prism::LocalVariableReadNode) && base.name == :__dir__
    end

    # The checker can still report Kernel#__dir__ for a project override.
    # Look once for definitions and literal names used by aliases or macros.
    # @rbs path: String
    def directory_override?(path) #: bool
      if @directory_override.nil?
        @directory_override = @source.ruby_paths.any? do |file|
          next false unless @source.text(file).include?("__dir__")
          @source.tree(file).value.breadth_first_search do |part|
            case part
            when Prism::DefNode then part.name == :__dir__
            when Prism::StringNode, Prism::SymbolNode then part.unescaped == "__dir__"
            else false
            end
          end
        end
      end
      return true if @directory_override
      @source.text(path).include?("using") &&
        !!@source.tree(path).value.breadth_first_search { _1.is_a?(Prism::CallNode) && _1.name == :using }
    end

    # Require the built-in directory and conversion.
    # @rbs path: String
    # @rbs node: Prism::Node
    def directory_string?(path, node) #: bool
      return false unless node.is_a?(Prism::CallNode) && node.slice == "__dir__.to_s" &&
        node.receiver.is_a?(Prism::CallNode)
      calls = @calls.each_call.select do |call|
        call.path == path && call.line == node.location.start_line && call.column == node.location.start_column
      end
      return false unless calls.any? { _1.name == "__dir__" && _1.decls == ["::Kernel#__dir__"] } &&
        calls.any? { _1.name == "to_s" && _1.decls == ["::String#to_s"] }
      @source.ruby_paths.none? do |file|
        next false unless @source.text(file).match?(/\bString\b/)
        @source.tree(file).value.breadth_first_search do |part|
          case part
          when Prism::ClassNode then %w[String ::String].include?(part.constant_path.slice)
          when Prism::CallNode
            %w[String ::String].include?(part.receiver&.slice) &&
              %i[class_eval module_eval class_exec module_exec prepend define_method alias_method].include?(part.name)
          else false
          end
        end
      end
    end

    # `__dir__`, `__dir__ || "."`, and `File.dirname(__FILE__)`.
    # @rbs node: Prism::Node
    def own_folder?(node) #: bool
      node = node.left if node.is_a?(Prism::OrNode)
      %w[__dir__ File.dirname(__FILE__) ::File.dirname(__FILE__)].include?(node.slice)
    end

    # A literal path from a base: the file it reaches or the file it is
    # written in may move.
    # @rbs path: String
    # @rbs literal: Prism::StringNode
    # @rbs base: String
    # @rbs new_base: String
    # @rbs feature: bool
    # @rbs expand: bool
    def relative(path, literal, base, new_base, feature: false, expand: false) #: void
      written = literal.unescaped
      return if written.start_with?("/")
      # Only expand_path interprets a leading tilde as a home directory.
      return if expand && written.start_with?("~")
      reached = clean(File.join(base, written))
      target = moves[reached]
      if !target && (file = @features[reached])
        # `require_relative "a"` reads a.rb though a folder a is there too.
        # Any other path of that name means the folder.
        if feature || !File.exist?(full(reached))
          target = moves.fetch(file).delete_suffix(".rb")
        else
          assume(path, literal, "#{literal.slice} names the folder #{reached}, not #{file}")
        end
      end
      return if target.nil? && base == new_base
      written_anew = Pathname(target || reached).relative_path_from(Pathname(new_base)).to_s
      written_anew = "./#{written_anew}" if expand && written_anew.start_with?("~")
      # ".." of a folder that climbs out of the project needs no name.
      replace(path, literal, written_anew) unless clean(File.join(new_base, written)) == (target || reached)
    end

    # @rbs path: String
    # @rbs literal: Prism::StringNode
    def feature(path, literal) #: void
      written = literal.unescaped
      wanted = written.delete_suffix(".rb")
      moves.each do |from, to|
        next unless from.end_with?(".rb")
        file = from.delete_suffix(".rb")
        next unless file == wanted || file.end_with?("/#{wanted}")
        root = file.delete_suffix(wanted).delete_suffix("/")
        unless LOAD_ROOTS.include?(root) || root.empty?
          assume(path, literal, "#{literal.slice} names #{from} only where #{root} is on the load path")
          next
        end
        unless root.empty? || to.start_with?("#{root}/")
          refuse(path, literal.location.start_line, "#{literal.slice} finds #{from} in #{root}, and #{to} is outside it", "choose a folder in #{root}")
          next
        end
        anew = to.delete_prefix(root.empty? ? "" : "#{root}/")
        replace(path, literal, written.end_with?(".rb") ? anew : anew.delete_suffix(".rb"))
      end
    end

    # A require_relative of a computed path. It stays where the text before
    # the computed part shows a folder that no moved file is in.
    # @rbs path: String
    # @rbs node: Prism::CallNode
    # @rbs value: Prism::Node?
    # @rbs base: String
    def computed(path, node, value, base) #: void
      head = value.is_a?(Prism::InterpolatedStringNode) && (first = value.parts.first).is_a?(Prism::StringNode) ? first.unescaped : ""
      from = clean(File.join(base, "#{head}x")).delete_suffix("x")
      return unless moves.key?(path) || head.empty? || moves.keys.any? { _1.start_with?(from) }
      refuse(path, node.location.start_line, "#{node.slice.lines.first.to_s.strip} computes a path that may reach a moved file", "write the paths out")
    end

    # A moved file that reads its own place in a form tydy does not read
    # would find another folder.
    # @rbs path: String
    # @rbs node: Prism::Node
    # @rbs around: Array[Prism::Node]
    def own_place(path, node, around) #: void
      return unless moves.key?(path)
      call = around.reverse.find { _1.is_a?(Prism::CallNode) }
      if node.is_a?(Prism::SourceFileNode) && call.is_a?(Prism::CallNode)
        given = call.arguments&.arguments || []
        # `__FILE__, __LINE__` labels code, and `$0 == __FILE__` compares.
        at = given.index { _1.equal?(node) }
        return if at && given[at + 1..].to_a.first&.slice.to_s.start_with?("__LINE__")
        return if %i[== != ===].include?(call.name) || (at == 0 && OWN_TEXT.include?(call.name))
      end
      fix = if node.is_a?(Prism::CallNode) && directory_override?(path)
              "check for a custom __dir__ or a refinement, or move the file by hand"
            else
              "write it as File.expand_path(\"...\", __dir__ || \".\"), or move the file by hand"
            end
      refuse(path, node.location.start_line, "#{(call || node).slice.lines.first.to_s.strip} reads the place of the file", fix)
    end

    # A glob that finds the file now and would not find it after the move.
    # @rbs path: String
    # @rbs node: Prism::StringNode
    def pattern(path, node) #: void
      written = node.unescaped
      return unless written.include?("*") && written.valid_encoding? && written.match?(%r{\A[\w./*{},-]+\z})
      flags = File::FNM_PATHNAME | File::FNM_EXTGLOB
      moves.each do |from, to|
        next unless (roots(from) & roots(to)).any? { |root| File.fnmatch?(written, from.delete_prefix(root), flags) && !File.fnmatch?(written, to.delete_prefix(root), flags) }
        next refuse(path, node.location.start_line, "#{node.slice} finds #{from} and would not find #{to}", "write the pattern so that it finds both") if written.include?("/")
        # Its base folder is not in the literal. One line speaks for all the
        # files, and a bare `*` asks for no kind of file.
        return written.include?(File.extname(from)) && assume(path, node, "#{node.slice} may list a folder that a file leaves, such as #{File.dirname(from)}")
      end
    end

    # Each folder a path lies in, from the project's root down.
    # @rbs path: String
    def roots(path) #: Array[String]
      parts = path.split("/")
      (0...parts.size).map { |n| parts.first(n).map { |part| "#{part}/" }.join }
    end

    # The path from the root in any text: a comment, a document, a workflow,
    # or a string that joins it to the root.
    # @rbs path: String
    def mentions(path) #: void
      text = @source.text(path).b
      return if text.include?("\0")
      moves.each do |from, to|
        stem = from.delete_suffix(".rb")
        at = -1
        while (at = text.index(stem.b, at + 1))
          whole = text.byteslice(at, from.bytesize) == from.b
          rest = text.byteslice(at + (whole ? from : stem).bytesize, 2).to_s
          next if rest.match?(%r{\A(?:[\w/-]|\.\w)}n)
          next if edits.any? { |e| e.path == path && e.from < at + stem.bytesize && at < e.to }
          if whole && from_root?(text, at)
            @edits << Rename::Edit.new(path: path, from: at, to: at + from.bytesize, text: to, why: "mention")
          elsif whole || (path.end_with?(".rb") && !File.exist?(full(stem)))
            # `#{root}/lib/a.rb`, a URL, or `File.join(root, "lib/a")`.
            @assumptions << Rename::Assumption.new(path: path, line: text.byteslice(0, at).to_s.count("\n") + 1, reason: "a path that may be #{from} stays as it is")
          end
        end
      end
    end

    # Whether a path at an offset starts at the root: nothing of a path is
    # in front of it, or only `./` and `../`, as in a document's link.
    # @rbs text: String
    # @rbs at: Integer
    def from_root?(text, at) #: bool
      front = text.byteslice([at - 200, 0].max, [at, 200].min).to_s
      front[%r{[\w./-]*\z}n].to_s.match?(%r{\A(?:\.{1,2}/)*\z}n)
    end

    # @rbs path: String
    # @rbs literal: Prism::StringNode
    # @rbs text: String
    def replace(path, literal, text) #: void
      return if literal.unescaped == text
      loc = literal.content_loc
      unless loc.slice == literal.unescaped
        return refuse(path, literal.location.start_line, "#{literal.slice} spells a path with an escape", "write the path plainly")
      end
      @edits << Rename::Edit.new(path: path, from: loc.start_offset, to: loc.end_offset, text: text, why: "path")
    end

    # @rbs path: String
    # @rbs node: Prism::Node
    # @rbs reason: String
    def assume(path, node, reason) #: void
      @assumptions << Rename::Assumption.new(path: path, line: node.location.start_line, reason: reason)
    end

    # @rbs path: String
    # @rbs line: Integer
    # @rbs reason: String
    # @rbs fix: String?
    def refuse(path, line, reason, fix = nil) #: void
      @blockers << Rename::Blocker.new(path: path, line: line, reason: reason, fix: fix)
    end
  end
end
