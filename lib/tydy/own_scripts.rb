# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # The scripts that run in a process of their own and never with the rest of
  # the project's code, such as a `bin/release` that builds an image. What one
  # does to a class of Ruby's own reaches no other file, so its
  # `include SSHKit::DSL` gives nil a method in that script alone (NilTexts).
  #
  # A script is one whose first line names Ruby and whose name has no ending,
  # so `require` never finds it. The rest is asked of the spelling, whichever
  # call may read it: the script spells no path of another Ruby file and names
  # no constant of the project, and no other file spells the script. The
  # constants count since `rails runner bin/release` runs any script with the
  # app, and no file says so. A script that looks into folders, that hands a
  # path it computes to a call that runs a file, or that takes a constant by a
  # name, is none, and there is none where another file loads a computed path.
  # Notes and stylesheets are not asked, since they run nothing.
  class OwnScripts
    # @rbs @source: Source
    # @rbs @found: Array[String]?

    # A first line with no option, since `-I` and `-r` name code as well.
    FIRST = %r{\A\#!(?:\S*/env[ \t]+ruby|\S*/ruby)[ \t]*$}n #: Regexp
    # Ruby's load path. With it as it stands, a name with no folder finds a library.
    PATHS = %i[$: $LOAD_PATH $-I].freeze #: Array[Symbol]
    # The calls that run a file, or code, by what they are given.
    RUNS = %i[require require_relative load autoload import load_rakefile eval_gemfile apply gemspec path git_source eval class_eval module_eval instance_eval].freeze #: Array[Symbol]
    # The calls that run or give a method by its name.
    SENDS = %i[send public_send __send__ method public_method instance_method public_instance_method singleton_method].freeze #: Array[Symbol]
    # What looks into folders, and what holds every class that Ruby loaded.
    FOLDERS = %i[Dir Find Pathname FileList Rake ObjectSpace].freeze #: Array[Symbol]
    # What gives a constant by a name, or every class below one.
    NAMING = /\b(?:const_get|const_set|constants|constantize|safe_constantize|subclasses|descendants)\b/n #: Regexp

    # @rbs source: Source
    def initialize(source) #: void
      @source = source
    end

    # @rbs path: String
    def include?(path) = found.include?(path) #: bool

    # A stand-alone rendering example can be Ruby with a .rb ending, and
    # require can find it without that ending. Check both spellings. This
    # does not make the example a script for changes to Object or nil.
    # @rbs path: String
    def separate_controller?(path) #: bool
      return false unless path.end_with?(".rb") && @source.ruby_paths.include?(path)
      return false if path.match?(%r{\A(?:app|config|db|lib|test|spec|vendor)/}) || @source.text(path).b.match?(NAMING)
      others = @source.ruby_paths - [path]
      return false if others.any? { loads_computed?(_1) && !gem_executable?(_1) }
      return false if spelled_elsewhere?(path) || spelled_elsewhere?(path, path.delete_suffix(".rb"))
      return false unless alone?(path, others.flat_map { endings(_1) }.uniq)
      !names?(path, others.flat_map { opened(_1) }.uniq)
    end

    private

    # A RubyGems binstub names an executable in an installed gem.
    # Require a plain executable name and a published gem, since a path
    # dependency may point back into the project. This exception is for
    # the private view directory of a separate controller only.
    # @rbs path: String
    def gem_executable?(path) #: bool
      return false unless File.extname(path).empty? && @source.text(path).b.match?(FIRST)
      tree = @source.tree(path)
      return false unless tree.success?
      loads = nodes(path).select { _1.is_a?(Prism::CallNode) && _1.name == :load }
      return false unless loads.one? && (load = loads.first).is_a?(Prism::CallNode) && tree.value.statements.body.include?(load)
      args = load.arguments&.arguments
      return false unless !load.receiver && !load.block && args && args.one?
      bin = args.first
      return false unless bin.is_a?(Prism::CallNode) && bin.name == :bin_path && bin.receiver&.slice == "Gem" && !bin.block
      parts = bin.arguments&.arguments
      return false unless parts && parts.size == 2 && parts.all? { _1.is_a?(Prism::StringNode) && _1.unescaped.match?(/\A[\w-]+\z/) }
      gem = parts.first
      return false unless gem.is_a?(Prism::StringNode) && published?(gem.unescaped)
      @source.ruby_paths.none? do |file|
        text = @source.text(file).b
        text.match?(/\b(?:loaded_specs|find_spec_for_exe|bin_file)\b|\bdef\s+(?:[\w:]+\.)?(?:load|bin_path)\b/n) ||
          (text.match?(/\bGem\b/n) && opened(file).include?(:Gem)) ||
          (text.include?("define_singleton_method") && nodes(file).any? { |node| executable_writer?(node) })
      end
    end

    # @rbs node: Prism::Node
    def executable_writer?(node) #: bool
      return false unless node.is_a?(Prism::CallNode) && node.name == :define_singleton_method
      name = node.arguments&.arguments&.first
      !name.is_a?(Prism::SymbolNode) || %w[load bin_path find_spec_for_exe bin_file].include?(name.unescaped)
    end

    # Bundler records its own version separately, even where the gems
    # that depend on it appear together in the GEM section.
    # @rbs name: String
    def published?(name) #: bool
      lock = File.join(@source.root, "Gemfile.lock")
      return false unless File.file?(lock) && !File.symlink?(lock)
      section = ""
      found = false
      File.foreach(lock, mode: "rb") do |line|
        section = line.strip unless line.start_with?(" ")
        found = true if name == "bundler" && section == "BUNDLED WITH" && line.match?(/\A +\d+(?:\.\d+)+\s*\z/n)
        next unless line.start_with?("    #{name} (")
        return false unless section == "GEM"
        found = true
      end
      found
    rescue SystemCallError
      false
    end

    def found #: Array[String]
      @found ||= begin
        scripts, others = @source.ruby_paths.partition { File.extname(_1).empty? && @source.text(_1).b.match?(FIRST) }
        asked = scripts.reject { @source.text(_1).b.match?(NAMING) }
        loaded = [] #: Array[String]
        if asked.empty? || others.any? { loads_computed?(_1, loaded) }
          []
        else
          # A script reached by its literal path runs with the application.
          # Its constants and its own loads count there too.
          others |= loaded
          asked -= loaded
          endings = @source.ruby_paths.to_h { [_1, endings(_1)] }
          constants = others.flat_map { opened(_1) }.uniq
          asked = asked.select { |path| alone?(path, endings.except(path).values.flatten.uniq) && !names?(path, constants) }
          asked.reject { spelled_elsewhere?(_1) }
        end
      end
    end

    # @rbs path: String
    def nodes(path) #: Array[Prism::Node]
      found = [@source.tree(path).value] #: Array[Prism::Node]
      found.each { found.concat(_1.compact_child_nodes) }
      found
    end

    # What the file spells in strings and symbols.
    # @rbs path: String
    def strings(path) #: Array[String]
      nodes(path).filter_map { _1.unescaped.b if _1.is_a?(Prism::StringNode) || _1.is_a?(Prism::SymbolNode) || _1.is_a?(Prism::XStringNode) }.uniq
    end

    # `load` takes a file of any name. One that ends in a literal with an
    # ending, as `load Rails.root.join("db/seeds.rb")`, takes no script.
    # @rbs path: String
    # @rbs loaded: Array[String]?
    def loads_computed?(path, loaded = nil) #: bool
      return false unless @source.text(path).b.match?(/\bload\b/n)
      nodes(path).any? do |node|
        next false unless node.is_a?(Prism::CallNode) && node.name == :load && (node.receiver.nil? || node.receiver&.slice == "Kernel")
        given = node.arguments&.arguments&.first or next false
        if loaded && node.arguments&.arguments&.size == 1 && !node.block && (file = loaded_script(given))
          loaded << file
          next false
        end
        last = given
        while last.is_a?(Prism::CallNode) || last.is_a?(Prism::InterpolatedStringNode)
          last = last.is_a?(Prism::CallNode) ? last.arguments&.arguments&.first : last.parts.last
        end
        !(last.is_a?(Prism::StringNode) && (given.equal?(last) || !File.extname(last.unescaped).empty?))
      end
    end

    # Rails.root is the application directory. Pathname#join with one
    # relative literal and #to_s keep the whole name. Follow it only to a
    # Ruby script we can read, with no link or further computed load.
    # @rbs given: Prism::Node
    def loaded_script(given) #: String?
      return unless given.is_a?(Prism::CallNode) && given.name == :to_s && !given.arguments && !given.block
      join = given.receiver
      return unless join.is_a?(Prism::CallNode) && join.name == :join && !join.block && join.receiver&.slice == "Rails.root"
      args = join.arguments&.arguments
      return unless args && args.one? && (literal = args.first).is_a?(Prism::StringNode)
      file = literal.unescaped
      return unless file.match?(%r{\A[\w-]+(?:/[\w-]+)+\z}) && @source.ruby_paths.include?(file)
      return unless @source.text(file).b.match?(FIRST) && @source.tree(file).success?
      # A require reads a .rb or an extension. A load, an eval, or a
      # computed send in the loaded script could run the other script
      # in the same process, under a name no file spells.
      return if nodes(file).any? do |node|
        node.is_a?(Prism::CallNode) && !(node.name == :require || node.name == :require_relative) &&
          (RUNS.include?(node.name) || SENDS.include?(node.name))
      end
      full = File.join(File.realpath(@source.root), file)
      return unless File.realpath(full) == full && File.stat(full).nlink == 1
      return if @source.ruby_paths.any? do |other|
        text = @source.text(other).b
        text.match?(/\beval\b|\broot\s*=|\bdef\s+(?:[\w:]+\s*\.\s*)?(?:root|join|to_s)\b/n) || replaces_load?(other) ||
          (text.match?(/\b(?:Rails|Pathname)\b/n) && opened(other).intersect?(%i[Rails Pathname]))
      end
      file
    rescue SystemCallError
      nil
    end

    # The call has just one path. A singleton method of another class
    # requiring more than one argument cannot run its body at that call.
    # Account for every textual definition, including code inside strings.
    # @rbs path: String
    def replaces_load?(path) #: bool
      text = @source.text(path).b
      count = text.scan(/\bdef\s+(?:[\w:]+\s*\.\s*)?load\b/n).size
      @source.marks(path).each do |visit|
        case node = visit.node
        when Prism::DefNode
          next unless node.name == :load
          return true unless visit.scopes.empty? && !visit.singleton && node.receiver.is_a?(Prism::SelfNode)
          return true if %w[::Kernel ::BasicObject ::Object ::Class ::Module].include?(visit.owner)
          params = node.parameters
          return true unless params && params.requireds.size > 1 && params.compact_child_nodes.all?(Prism::RequiredParameterNode)
          count -= 1
        when Prism::CallNode
          next unless %i[define_method define_singleton_method alias_method].include?(node.name)

          name = node.arguments&.arguments&.first
          return true unless name.is_a?(Prism::StringNode) || name.is_a?(Prism::SymbolNode)
          return true if %w[load root join to_s].include?(name.unescaped)
        when Prism::AliasMethodNode
          name = node.new_name
          return true unless name.is_a?(Prism::SymbolNode)
          return true if %w[load root join to_s].include?(name.unescaped)
        end
      end
      !count.zero?
    end

    # The ways to end a path with the file's, with and without `.rb`. The name
    # alone is one with `.rb`: without it, it is any word.
    # @rbs path: String
    def endings(path) #: Array[String]
      parts = path.delete_suffix(".rb").split("/")
      found = parts.each_index.map { |i| parts[i..].to_a.join("/") }
      path.end_with?(".rb") ? found[0...-1].to_a + found.map { "#{_1}.rb" } : found
    end

    # Whether a word is the path of a file, from any folder above it, with `.`
    # and `..` on the way.
    # @rbs word: String
    # @rbs endings: Array[String]
    def path?(word, endings) #: bool
      parts = File.expand_path(word, "/").split("/").drop(1)
      parts.each_index.any? { |i| (i.zero? || i < parts.size - 1) && endings.include?(parts[i..].to_a.join("/")) }
    end

    # Whether the script names no file of the project, and hands no call that
    # runs one a value that it computes.
    # @rbs path: String
    # @rbs endings: Array[String]
    def alone?(path, endings) #: bool
      return false if strings(path).flat_map { _1.split(%r{[^\w./]+}n) }.any? { path?(_1, endings) }
      nodes(path).none? do |node|
        case node
        when Prism::ConstantReadNode then FOLDERS.include?(node.name)
        when Prism::GlobalVariableReadNode then PATHS.include?(node.name)
        when Prism::SourceFileNode, Prism::BlockArgumentNode then true
        when Prism::AssocNode then (key = node.key).is_a?(Prism::SymbolNode) && %w[path gemspec].include?(key.unescaped)
        when Prism::CallNode
          arguments = node.arguments&.arguments || []
          sent = arguments.first if SENDS.include?(node.name)
          named = sent.is_a?(Prism::SymbolNode) ? sent.unescaped : nil
          given = SENDS.include?(node.name) ? arguments.drop(1) : arguments
          runs = RUNS.any? { _1 == node.name || _1.to_s == named }
          node.name == :__dir__ || (runs && !given.all?(Prism::StringNode)) || (SENDS.include?(node.name) && (node.receiver.nil? || named.nil?))
        else false
        end
      end
    end

    # The last names of the classes, modules, and constants a file writes.
    # @rbs path: String
    def opened(path) #: Array[Symbol]
      nodes(path).filter_map do |node|
        case node
        when Prism::ClassNode, Prism::ModuleNode, Prism::ConstantWriteNode, Prism::ConstantOrWriteNode then node.name
        when Prism::ConstantPathWriteNode, Prism::ConstantPathOrWriteNode then node.target.name
        end
      end
    end

    # Whether the script names one of the constants, in its code or in a
    # string that calls it. `Net::HTTP` names `Net`.
    # @rbs path: String
    # @rbs constants: Array[Symbol]
    def names?(path, constants) #: bool
      return true if strings(path).any? { |text| text.scan(/([A-Z]\w*)\s*(?:&?\.|::)/n).flatten.any? { constants.include?(_1.to_s.to_sym) } }
      nodes(path).any? do |node|
        case node
        when Prism::ConstantReadNode then constants.include?(node.name)
        # On a value, or from the top, the name stands for itself.
        when Prism::ConstantPathNode then !(node.parent.is_a?(Prism::ConstantReadNode) || node.parent.is_a?(Prism::ConstantPathNode)) && constants.include?(node.name)
        else false
        end
      end
    end

    # @rbs path: String
    # @rbs spelling: String
    def spelled_elsewhere?(path, spelling = path) #: bool
      folder, name = File.split(spelling)
      said = %r{(?:\A|/)#{Regexp.escape(name)}\z|#{Regexp.escape("#{folder}/")}(?:#{Regexp.escape(name)}\b|[*?\[\{]|\z)}n
      (@source.ruby_paths - [path]).any? { |other| strings(other).any? { _1.match?(said) } } ||
        (@source.template_paths + @source.data_paths).any? { @source.text(_1).b.include?(spelling.b) }
    end
  end
end
