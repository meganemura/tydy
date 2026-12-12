# frozen_string_literal: true

# Count planner decisions only. No checker, file changes or Ruby execution.
require_relative "../../lib/tydy"
require "json"

roots = { "tydy" => File.expand_path("../../lib", __dir__) }
%w[rbs steep].each do |name|
  gem = Gem.loaded_specs.fetch(name)
  roots[gem.full_name] = File.join(gem.full_gem_path, "lib")
end
roots.each do |label, root|
  files = Dir.glob("**/*.rb", base: root).sort
  source = Tydy::Source.new(root, files)
  calls = files.flat_map do |path|
    tree = source.tree(path)
    abort "cannot parse #{path}" unless tree.success?
    tree.value.breadth_first_search_all { _1.is_a?(Prism::IndexOrWriteNode) }.map do |index|
      receiver = index.receiver
      plan = Tydy::ExtractLocal.new(source, path, receiver.location.start_line,
                                    text: receiver.slice, name: "saved_context_cache")
      plan.ok? ? receiver.type : :refused
    end
  end
  puts JSON.generate(corpus: label, files: files.size, sites: calls.size,
                     planned: calls.size - calls.count(:refused), decisions: calls.tally)
end
