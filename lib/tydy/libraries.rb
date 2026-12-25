# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # The source of the gems the project runs with, where a library may call
  # a method of the project by name: an optional hook it looks for with
  # `respond_to?(:name)` and calls, which no type checker sees. tydy runs
  # in the project's bundle, so the gems Bundler loaded are the project's.
  module Libraries
    # The forms that look a method up by its name at run time.
    DYNAMIC = %w[respond_to? send public_send __send__ try try! method public_method].freeze #: Array[String]
    # The forms that reach a private method too.
    PRIVATE = %w[send __send__ method].freeze #: Array[String]

    # @rbs self.@dirs: Array[String]?
    # @rbs self.@texts: Hash[String, String]?

    # The root of each gem the process loaded, but tydy's own.
    def self.dirs #: Array[String]
      @dirs ||= Gem.loaded_specs.values.map { _1.full_gem_path }.reject { _1 == File.expand_path("../..", __dir__) }.uniq
    end

    # nil goes back to the gems the process loaded.
    # @rbs dirs: Array[String]?
    def self.dirs=(dirs) #: Array[String]?
      @texts = @everything = @spelled = @patterns = @definers = nil
      @dirs = dirs
    end

    # Each place a library names the method by a symbol that one of the
    # dynamic forms reads, as [gem folder, file, line].
    # @rbs name: String
    # @rbs private: bool
    def self.lookups(name, private: false) #: Array[[String, String, Integer]]
      dynamic = /(?<![A-Za-z0-9_])(?:#{(private ? PRIVATE : DYNAMIC).map { Regexp.escape(_1) }.join("|")})\(?\s*:#{Regexp.escape(name)}(?![A-Za-z0-9_?!])/
      found = [] #: Array[[String, String, Integer]]
      texts.each do |file, text|
        next unless text.include?(name)
        text.each_line.with_index(1) { |l, i| found << [gem_of(file), file, i] if l.match?(dynamic) }
      end
      found
    end

    # @rbs file: String
    def self.gem_of(file) #: String
      File.basename(dirs.find { file.start_with?(_1 + "/") } || File.dirname(file))
    end

    def self.texts #: Hash[String, String]
      @texts ||= dirs.flat_map { |dir| Dir.glob("{lib,app}/**/*.rb", base: dir).map { File.join(dir, _1) } }.to_h do |file|
        text = File.binread(file)
        [file, text.force_encoding(Encoding::UTF_8).valid_encoding? ? text : ""]
      rescue SystemCallError
        [file, ""]
      end
    end

    # @rbs self.@everything: Hash[String, String]?
    # @rbs self.@spelled: Hash[String, String?]?
    # @rbs self.@patterns: Array[String]?
    # @rbs self.@definers: Hash[String, bool]?

    # The folders of a gem that no program loads.
    ASIDE = %w[test tests spec specs features doc docs examples example samples benchmark benchmarks node_modules sig-deps website].freeze #: Array[String]
    # Files of a gem that hold no Ruby name.
    NO_CODE = Spellings::PROSE - %w[.rbs] + %w[.js .ts .html .htm .xml .gz .zip .gem .pem .crt .o .mjs .cjs .tsx .java .jar] #: Array[String]

    # Why the gems of this process may not be all the project runs with, or
    # nil. A word that no gem spells is known only from every gem.
    # @rbs root: String
    def self.bundle_problem(root) #: String?
      lock = File.join(root, "Gemfile.lock")
      unless File.file?(lock)
        return File.file?(File.join(root, "Gemfile")) ? "the project has no Gemfile.lock, so its gems are not known" : nil
      end
      # Bundler sets the variable for a process that runs in a bundle.
      file = ENV["BUNDLE_GEMFILE"].to_s
      ours = file.end_with?("gems.rb") ? file.sub(/rb\z/, "locked") : file + ".lock"
      return "tydy does not run in the project's bundle, so what its gems spell is not known" unless File.file?(ours) && File.binread(ours) == File.binread(lock)
      return if %i[without only].all? { Array(Bundler.settings[_1]).empty? }
      "the bundle leaves out a group of gems, so what they spell is not known"
    end

    # The first file of a gem or of Ruby itself that spells the name, or
    # its stem as a value: a library that has a method of the name, or calls
    # one by it, spells it somewhere. Ruby's own methods in C are words of its
    # binaries.
    # @rbs name: String
    def self.spelled(name) #: String?
      known = @spelled ||= {} #: Hash[String, String?]
      return known[name] if known.key?(name)
      stem = name.sub(/[?!=]\z/, "")
      word = /(?<![A-Za-z0-9_])#{Regexp.escape(name)}(?![A-Za-z0-9_#{"?!" unless name.match?(/[?!]\z/)}])/n
      value = /(?<!:):#{Regexp.escape(stem)}(?![\w?!])|["']#{Regexp.escape(stem)}["']/n
      found = everything.find do |file, text|
        next false unless text.include?(stem) && (text.match?(word) || (stem != name && text.match?(value)))
        # A signature's comments are prose.
        next text.each_line.any? { !_1.match?(/\A\s*#/n) && (_1.match?(word) || _1.match?(value)) } if file.end_with?(".rbs")
        file.end_with?(".rb") ? named?(text, name, word, stem == name ? nil : value) : true
      end
      known[name] = found && "#{found.first} spells #{name}"
    end

    # Whether a library has a method of the name whose body defines a method
    # by a name that is no literal, itself or through a method of its file.
    # @rbs name: String
    def self.definer?(name) #: bool
      known = @definers ||= {} #: Hash[String, bool]
      return known.fetch(name) if known.key?(name)
      written = /\bdef (?:self\.)?#{Regexp.escape(name)}(?![\w?!])/n
      known[name] = everything.any? do |file, text|
        next false unless file.end_with?(".rb") && text.include?(name) && text.match?(written)
        bodies = {} #: Hash[Symbol, Array[Prism::DefNode]]
        Prism.parse(text).value.breadth_first_search do |node|
          (bodies[node.name] ||= []) << node if node.is_a?(Prism::DefNode)
          false
        end
        defines?(name.to_sym, bodies, [])
      end
    end

    # @rbs name: Symbol
    # @rbs bodies: Hash[Symbol, Array[Prism::DefNode]]
    # @rbs seen: Array[Symbol]
    def self.defines?(name, bodies, seen) #: bool
      return false if seen.include?(name)
      seen << name
      (bodies[name] || []).any? do |body|
        !body.breadth_first_search do |node|
          next false unless node.is_a?(Prism::CallNode)
          args = Array(node.arguments&.arguments)
          called = node.name
          if Definers::SENDS.include?(called) && (first = args.first).is_a?(Prism::SymbolNode)
            called = first.unescaped.to_sym
            args = args.drop(1)
          end
          next true if (Definers::HELD.include?(called.to_s) || Definers::CLOSED.include?(called) || called == :eval) && args.any? && !args.first.is_a?(Prism::SymbolNode)
          node.receiver.nil? && defines?(called, bodies, seen)
        end.nil?
      end
    end

    # Whether a file spells the word as more than a local or in a comment.
    # @rbs text: String
    # @rbs name: String
    # @rbs word: Regexp
    # @rbs value: Regexp?
    def self.named?(text, name, word, value) #: bool
      tree = Prism.parse(text)
      return true unless tree.success?
      mere = Spellings.mere_words(tree, name)
      return true if text.to_enum(:scan, word).any? { !mere.include?(Regexp.last_match&.begin(0)) }
      return false unless value
      comments = tree.comments.map(&:location)
      text.to_enum(:scan, value).any? { at = Regexp.last_match&.begin(0).to_i; comments.none? { |c| c.start_offset <= at && at < c.end_offset } }
    end

    # The names the libraries put together, as Spellings.patterns_in gives them.
    def self.patterns #: Array[String]
      @patterns ||= everything.flat_map { |file, text| file.end_with?(".rb") ? Spellings.patterns_in(text) : [] }.uniq
    end

    # Every file of the gems, of Ruby's library and its signatures, and
    # Ruby's own binary, as bytes.
    def self.everything #: Hash[String, String]
      @everything ||= begin
        config = RbConfig::CONFIG
        files = dirs.flat_map { |dir| Dir.glob("**/*", base: dir).reject { |f| ASIDE.include?(f[/\A[^\/]+(?=\/)/]) || f.include?("node_modules/") }.map { File.join(dir, _1) } }
        files += Dir.glob("#{config["rubylibdir"]}/**/*").reject { _1.include?("/gems/") }
        files << RbConfig.ruby << File.join(config["libdir"].to_s, config["LIBRUBY_SO"].to_s)
        files.uniq.reject { NO_CODE.include?(File.extname(_1).downcase) }.select { File.file?(_1) }.to_h { [_1, File.binread(_1)] }
      end
    end
  end
end
