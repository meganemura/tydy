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
    # @rbs self.@engines: Hash[String, Array[String]?]?
    # @rbs self.@names: Hash[String, bool]?

    # The root of each gem the process loaded, but tydy's own.
    def self.dirs #: Array[String]
      @dirs ||= Gem.loaded_specs.values.map { _1.full_gem_path }.reject { _1 == File.expand_path("../..", __dir__) }.uniq
    end

    # nil goes back to the gems the process loaded.
    # @rbs dirs: Array[String]?
    def self.dirs=(dirs) #: Array[String]?
      @texts = nil
      @engines = nil
      @names = nil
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

    # The names that Rails may give a mounted engine: its class's, and the one
    # that the file of the class writes or takes from its namespace. nil where
    # no gem holds the class under that name, or where a name there is made at
    # run time. Each is the name of a class in lower case with underscores.
    # @rbs engine: String -- the class as the routes write it
    def self.engine_names(engine) #: Array[String]?
      known = @engines ||= {} #: Hash[String, Array[String]?]
      known.key?(engine) ? known[engine] : known[engine] = read_engine_names(engine)
    end

    # @rbs engine: String
    def self.read_engine_names(engine) #: Array[String]?
      *outer, last = engine.split("::")
      opened = /^\s*class\s+(?:\w+::)*#{last}\s*<\s*(?:::)?Rails::Engine\b/
      files = texts.values.select { |text| text.match?(opened) && outer.all? { |name| text.match?(/\b#{name}\b/) } }
      return if files.empty?
      names = files.flat_map do |text|
        text.scan(/\b(engine_name|railtie_name|isolate_namespace)\b(?:\s*\(?\s*(?:[:"']([a-z]\w*)["']?|((?:::)?[A-Z][\w:]*))\s*\)?\s*$)?/).map do |call, written, mod|
          return if written.nil? && mod.nil? || (mod && call != "isolate_namespace")
          written || mod
        end
      end
      [engine, *names].compact.uniq.map { _1.delete_prefix("::").gsub(/(?<=[a-z\d])(?=[A-Z])/, "_").gsub("::", "_").downcase }
    end

    # Whether a gem or a file of Ruby's own library writes the constant, as a
    # class, a module, or a value.
    # @rbs constant: String -- the last part of its name
    def self.names?(constant) #: bool
      known = @names ||= {} #: Hash[String, bool]
      return known.fetch(constant) if known.key?(constant)
      written = /\b(?:class|module)\s+(?:::)?(?:\w+::)*#{constant}\b|\b#{constant}\s*=(?!=)|:#{constant}\b|["']#{constant}["']/
      own = RbConfig::CONFIG.fetch("rubylibdir")
      known[constant] = texts.each_value.any? { _1.match?(written) } ||
        Dir.glob("**/*.rb", base: own).any? { |path| File.binread(File.join(own, path)).match?(/#{written.source}/n) }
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
  end
end
