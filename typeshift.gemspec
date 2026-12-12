# frozen_string_literal: true

require_relative "lib/typeshift/version"

Gem::Specification.new do |spec|
  spec.name = "typeshift"
  spec.version = Typeshift::VERSION
  spec.authors = ["meganemura"]
  spec.summary = "Refactor Ruby the way the RBS types prove: rename a method at every call that reaches it, or refuse with the reason."
  spec.homepage = "https://github.com/meganemura/typeshift"
  spec.license = "MIT"
  spec.metadata = {
    "source_code_uri" => spec.homepage,
    "changelog_uri" => "#{spec.homepage}/blob/main/CHANGELOG.md",
    "bug_tracker_uri" => "#{spec.homepage}/issues",
    "rubygems_mfa_required" => "true"
  }
  spec.required_ruby_version = ">= 3.3.0"
  spec.files = Dir["lib/**/*.rb", "sig/**/*.rbs", "exe/*", "docs/calls.md", "README.md", "README.ja.md", "LICENSE", "CHANGELOG.md"]
  spec.bindir = "exe"
  spec.executables = ["typeshift"]
  # No runtime dependency: rbs and prism come with the type checker the
  # project already runs, and steep is required only for `--checker steep`.
end
