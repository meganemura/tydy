# frozen_string_literal: true

# Read syntax and name evidence only. Do not invoke the surveyed methods.
require "json"
require "open3"
require_relative "../../lib/tydy/source"

abort "usage: reflection_survey.rb [--sites]" unless [[], ["--sites"]].include?(ARGV)

#: (Tydy::Source source, Array[Prism::Node] args) -> Symbol
def flag(source, args)
  return :omitted if args.size == 1
  case source.send(:ungroup, args[1])
  when Prism::FalseNode, Prism::NilNode then :off
  when Prism::TrueNode then :on
  else :expression
  end
end

#: (Tydy::Source source, String path, Tydy::Source::Visit visit, Prism::Node argument) -> Symbol
def evidence(source, path, visit, argument)
  key = source.send(:ungroup, argument)
  case key
  when Prism::StringNode, Prism::SymbolNode then :literal
  when Prism::LocalVariableReadNode
    key.equal?(argument) && source.send(:local_method_names, path, visit, key) ? :local : :unresolved
  else :computed
  end
end

#: (String label, String root, String glob) -> Array[Hash[Symbol, untyped]]
def survey(label, root, glob)
  files = Dir.glob(glob, base: root).sort
  source = Tydy::Source.new(root, files)
  sites = []
  skipped = 0
  files.each do |path|
    abort "cannot parse #{path}" unless source.tree(path).success?
    source.each_visit(path) do |visit|
      call = visit.node
      next unless call.is_a?(Prism::CallNode) && Tydy::Source::PRIVATE_PROBES.include?(call.name)
      args = call.arguments&.arguments
      unless args && !args.empty?
        skipped += 1 # e.g. an attribute named method
        next
      end
      mode = call.name == :respond_to? ? flag(source, args) : nil
      sites << { corpus: label, path: path, line: call.location.start_line, column: call.location.start_column,
                 operation: call.name, flag: mode, form: args.first.type, evidence: evidence(source, path, visit, args.first) }
    end
  end
  flags = sites.filter_map { _1[:flag] }.tally
  candidates = sites.reject { %i[omitted off].include?(_1[:flag]) }
  puts JSON.generate(corpus: label, files: files.size, excluded_no_argument: skipped,
                     with_argument: sites.size, operations: sites.map { _1[:operation] }.tally,
                     forms: sites.map { _1[:form] }.tally, evidence: sites.map { _1[:evidence] }.tally,
                     respond_to_default: flags.fetch(:omitted, 0), respond_to_explicit: flags.except(:omitted).values.sum,
                     candidates: candidates.size, candidate_evidence: candidates.map { _1[:evidence] }.tally)
  sites.each { puts JSON.generate(_1) } if ARGV.include?("--sites")
  sites
end

survey("tydy", File.expand_path("../..", __dir__), "{lib,test}/**/*.rb")
# The snapshots below are properties of these gem releases. Revisit
# the evidence at the named source positions when changing versions.
[["rbs", "4.3.0", 134, [
  ["lib/rbs/ancestor_graph.rb", 52, :enum_for, :literal],
  ["lib/rbs/diff.rb", 14, :to_enum, :literal],
  ["lib/rbs/cli.rb", 151, :__send__, :computed],
  ["lib/rbs/cli.rb", 961, :public_send, :unresolved],
  ["lib/rbs/cli/diff.rb", 57, :public_send, :computed]
]], ["steep", "2.1.0", 67, [
  ["lib/steep/ast/types/helper.rb", 28, :enum_for, :literal],
  ["lib/steep/cli.rb", 62, :__send__, :computed],
  ["lib/steep/rake_task.rb", 42, :respond_to?, :unresolved]
]]].each do |gem, version, count, examples|
  spec = Gem.loaded_specs.fetch(gem)
  abort "expected #{gem} #{version}" unless spec.version.to_s == version
  sites = survey(spec.full_name, spec.full_gem_path, "lib/**/*.rb")
  abort "unexpected #{gem} call count" unless sites.size == count
  examples.each do |example|
    abort "missing #{example.inspect}" unless sites.one? { _1.values_at(:path, :line, :operation, :evidence) == example }
  end
end
