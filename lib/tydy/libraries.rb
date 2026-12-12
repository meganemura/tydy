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
      @texts = nil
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
  end
end
