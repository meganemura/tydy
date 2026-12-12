# frozen_string_literal: true

# Compare the planner with and without the symbol allowance. No writes.
require_relative "../../lib/tydy"
require "json"

baseline = Class.new(Tydy::ExtractLocal) do
  def safe_symbol_argument?(*)
    false
  end
end

roots = { "tydy" => File.expand_path("../../lib", __dir__) }
%w[rbs steep].each do |name|
  gem = Gem.loaded_specs.fetch(name)
  roots[gem.full_name] = File.join(gem.full_gem_path, "lib")
end
roots.each do |label, root|
  files = Dir.glob("**/*.rb", base: root).sort
  source = Tydy::Source.new(root, files)
  decisions = []
  files.each do |path|
    tree = source.tree(path)
    abort "cannot parse #{path}" unless tree.success?
    calls = tree.value.breadth_first_search_all { _1.is_a?(Prism::CallNode) && _1.safe_navigation? }
    calls.each do |call|
      Array(call.arguments&.arguments).each do |arg|
        next unless arg.is_a?(Prism::SymbolNode) && arg.slice.match?(/\A:[A-Za-z_]\w*\z/)
        before, after = [baseline, Tydy::ExtractLocal].map do |planner|
          planner.new(source, path, arg.location.start_line, text: arg.slice, name: "component").ok?
        end
        decisions << { path: path, line: arg.location.start_line, before: before, after: after }
      end
    end
  end
  added = decisions.select { !_1[:before] && _1[:after] }
  puts JSON.generate(corpus: label, files: files.size, sites: decisions.size,
                     gained: added.size, lost: decisions.count { _1[:before] && !_1[:after] }, edits: added)
end
