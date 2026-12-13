# frozen_string_literal: true

# Counts how far the Lean models reach and which tydy commands they back, and
# prints one JSON line for the history on the metrics branch.
# It reads files only: it builds no Lean and runs no refactoring. Whether the
# models build and their replays pass comes in as --lean-build.
require "json"
require "yaml"
require "time"

module Metrics
  VERIFICATION = File.expand_path("..", __dir__)
  COMMANDS = File.join(__dir__, "commands")
  # Steps a Lean model has reached, weakest first. A certificate is a Lean
  # file that a Ruby replay writes from a real tydy run and that imports the
  # model, so the model is checked against a real edit, not only proved.
  STAGES = %w[modeled certified].freeze
  # Steps a command has reached, weakest first: no model, a model, a model
  # that a replay certifies.
  COMMAND_STAGES = %w[open modeled certified].freeze
  # Entry points of the Lake project, not models of a refactoring.
  ENTRY_POINTS = %w[Main Audit].freeze

  def self.lean(root = VERIFICATION)
    # The Lake project has moved (verification/rename/, then verification/lean/).
    lakefile = Dir[File.join(root, "**", "lakefile.toml")].min
    return nil unless lakefile
    dir = File.dirname(lakefile)
    files = Dir[File.join(dir, "*.lean")].sort
    models = files.reject { ENTRY_POINTS.include?(File.basename(_1, ".lean")) }
    scripts = Dir[File.join(root, "**", "*.rb")].reject { _1.start_with?(__dir__) }.map { File.read(_1, encoding: "UTF-8") }
    main = File.join(dir, "Main.lean")
    # The rename-check executable reads a real rename and checks it against
    # what Main imports, so a script that runs it certifies those models.
    checked = File.exist?(main) && scripts.any? { _1.include?("rename-check") } ? imports(File.read(main, encoding: "UTF-8")) : []
    stages = models.to_h do |path|
      name = File.basename(path, ".lean")
      certified = checked.include?(name) || scripts.any? { _1.match?(/\bimport #{name}\b/) }
      [name, certified ? "certified" : "modeled"]
    end
    bodies = files.map { File.read(_1, encoding: "UTF-8") }
    {
      models: models.size,
      theorems: bodies.sum { _1.scan(/^\s*(?:private\s+|protected\s+)?(?:theorem|lemma)\s/).size },
      sorry: bodies.sum { _1.scan(/\bsorry\b/).size },
      axioms: bodies.sum { _1.scan(/^\s*axiom\s/).size },
      stages: STAGES.to_h { |stage| [stage, stages.count { _2 == stage }] },
      by_model: stages
    }
  end

  def self.imports(text)
    text.scan(/^import ([A-Z]\w*)$/).flatten
  end

  def self.commands(lean_stages, dir = COMMANDS)
    rows = Dir[File.join(dir, "*.yml")].sort.map do |path|
      spec = YAML.safe_load_file(path)
      models = Array(spec["lean"])
      missing = models - lean_stages.keys
      raise "#{path}: no Lean model #{missing.first}" unless missing.empty?
      stage = if models.empty? then "open"
              elsif models.any? { lean_stages[_1] == "certified" } then "certified"
              else "modeled"
              end
      { command: spec.fetch("command"), writes: spec.fetch("writes", true), proof: spec.fetch("proof", "checked"),
        models:, stage: }
    end
    writing = rows.select { _1[:writes] }
    linked = rows.flat_map { _1[:models] }.uniq
    {
      catalog: rows.size,
      writes: writing.size,
      stages: COMMAND_STAGES.to_h { |stage| [stage, writing.count { _1[:stage] == stage }] },
      # The CLI's own verdict, which is separate from the Lean models.
      proven: writing.count { _1[:proof] == "proven" },
      # Models that no command names yet, such as the CLI parser's.
      unlinked: (lean_stages.keys - linked).size,
      by_command: rows.to_h { [_1[:command], _1.slice(:stage, :proof, :models)] }
    }
  end

  def self.line(commit: nil, at: Time.now.utc, versions: {}, lean_build: nil, root: VERIFICATION, commands: COMMANDS)
    lean = lean(root)
    {
      at: at.iso8601,
      tydy: commit,
      versions:,
      # Whether check.sh built the models and ran their replays on this run.
      lean: lean && lean.except(:by_model).merge(build: lean_build),
      # A command file needs its models to exist, and an old commit has
      # neither, so the backfill leaves this null.
      commands: lean && commands && self.commands(lean.fetch(:by_model), commands).except(:by_command)
    }
  end
end

if $PROGRAM_NAME == __FILE__
  require "optparse"
  options = { versions: {} }
  parser = OptionParser.new do |o|
    o.banner = "Usage: ruby verification/metrics/measure.rb [--commit SHA] [--version KEY=VALUE]... [--lean-build pass|fail] [--detail]"
    o.on("--commit SHA") { options[:commit] = _1 }
    o.on("--version KEY=VALUE") { |pair| key, value = pair.split("=", 2); options[:versions][key] = value }
    o.on("--lean-build RESULT", %w[pass fail]) { options[:lean_build] = _1 }
    o.on("--detail") { options[:detail] = true }
  end
  parser.parse!
  if options[:detail]
    lean = Metrics.lean
    puts JSON.pretty_generate(lean:, commands: Metrics.commands(lean.fetch(:by_model)))
  else
    puts JSON.generate(Metrics.line(commit: options[:commit], versions: options[:versions], lean_build: options[:lean_build]))
  end
end
