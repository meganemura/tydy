# frozen_string_literal: true

require_relative "lib/tydy/version"

Gem::Specification.new do |spec|
  spec.name = "tydy"
  spec.version = Tydy::VERSION
  spec.authors = ["meganemura"]
  spec.summary = "Refactor Ruby code and RBS signatures together."
  spec.description = "Lean 4 proofs show when a method rename preserves dispatch in a model of Ruby. tydy refactors Ruby code and RBS signatures together."
  spec.homepage = "https://github.com/meganemura/tydy"
  spec.license = "MIT"
  spec.metadata = {
    "source_code_uri" => spec.homepage,
    "changelog_uri" => "#{spec.homepage}/blob/main/CHANGELOG.md",
    "bug_tracker_uri" => "#{spec.homepage}/issues",
    "rubygems_mfa_required" => "true"
  }
  spec.required_ruby_version = ">= 3.3.0"
  spec.files = Dir["lib/**/*.rb", "sig/manifest.yaml", "sig/**/*.rbs", "exe/*", "docs/calls.md", "README.md", "README.ja.md", "LICENSE", "CHANGELOG.md"]
  spec.bindir = "exe"
  spec.executables = ["tydy"]
  # No runtime dependency: rbs and prism come with the type checker the
  # project already runs, and steep is required only for `--checker steep`.
end
