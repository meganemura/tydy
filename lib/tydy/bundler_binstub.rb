# frozen_string_literal: true
# rbs_inline: enabled

require "digest"

module Tydy
  # The `bin/bundle` that Bundler wrote into the project. It hands on any
  # exception that its own blocks raise, and a person has read them: they only
  # activate Bundler and load its version, before any code of the project runs.
  # So no exception of a call of the project's comes through it. A file that
  # differs from what Bundler wrote in more than its comments is read as any
  # other Ruby is.
  module BundlerBinstub
    # What each form of the file gives, as Bundler 2.0 to 2.6 wrote it. Later
    # ones write none. Read the template `Executable.bundler` of a Bundler
    # before you add a row.
    DIGESTS = [
      "8d533502b230ca51fe0c1286c0a3e981b29f5a553c331b8c43de99f083efc943", # 2.0.1 to 2.0.2
      "9bbcd178ffef7ae93c8100d567dbf82c387a837277ed2d08b05336b0676a5644", # 2.1.0 to 2.2.11
      "3bbd78b594e77ac2da5888869352ed705e4420ca56376d0391559337161a456a", # 2.2.33
      "ecbd9cc364f61a466b9a578a3b5cc893ac11ad42d8e65dc1bc2174ce398e499b", # 2.3.0 to 2.3.10
      "3036db1ec01cfabba77beeef909b0ad67f73986e7998f971e415d41b59a9ad91", # 2.3.27
      "ebc5a29b7649726bf0bee4646cd2883fc524df9479aae05ea423814a6ce5dbd6", # 2.4.0
      "546d1877ba3cc66ae4b62c07b1a02dfa3c1cbf6411afc92eea96538f57ce1b89", # 2.4.10 to 2.4.22
      "c48bf5dab4846c99a3c3d0420f81153cc8fe95ac80a71c63f533b64f684d68a9", # 2.5.0 to 2.6.9
    ].freeze #: Array[String]
    # What Bundler fills in: the path of the Gemfile, and the command to load.
    GEMFILE = %r{"[\w./-]+", (?:__dir__|__FILE__)} #: Regexp
    COMMAND = /Gem\.bin_path\("[\w.-]+", "[\w.-]+"\)/ #: Regexp

    # @rbs text: String
    def self.written?(text) = text.b.start_with?("#!") && DIGESTS.include?(digest(text)) #: bool

    # @rbs text: String
    def self.digest(text) #: String
      lines = text.b.lines.map(&:strip).reject { _1.empty? || _1.start_with?("#") }
      Digest::SHA256.hexdigest(lines.join("\n").gsub(GEMFILE) { _1[/__\w+__/].to_s }.gsub(COMMAND, "command"))
    end
  end
end
