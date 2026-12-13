# frozen_string_literal: true

# Project only the two Diff constants involved in the constructor proof.
# The only executed files belong to the installed, trusted bundle.
require_relative "cli_diff"

module CliStartup
  module_function

  ENTRY = "exe/rbs"
  LIB = "lib/rbs.rb"
  CLI = "lib/rbs/cli.rb"
  DRIVER = "lib/rbs/cli/diff.rb"
  PAYLOAD = "lib/rbs/diff.rb"

  def sources
    root, cli, _, driver, = diff_files
    files = { CLI => cli, DRIVER => driver }
    {
      ENTRY => "709d65f8458240291b04af0c86f79501622f7b8cb2b26ce3fa2a85711f0669d8",
      LIB => "2918b42b8648b2f2b54796504aaf70bac2a344e2959218970036b1e2bfa16f60",
      PAYLOAD => "603f7a99a54bac183732c2998f57e23001255679871917865f801a1a20c69146"
    }.each do |path, digest|
      files[path] = root.join(path).read
      abort "unexpected #{path}" unless Digest::SHA256.hexdigest(files[path]) == digest
    end
    [root, files]
  end

  def observe(root)
    out, err, status = Open3.capture3(RbConfig.ruby, "-e", <<~'PROBE', root.realpath.to_s)
      abort "preloaded RBS" if defined?(RBS)
      require "rbs"
      require "rbs/cli"
      abort "wrong bundle" unless File.realpath(Gem.loaded_specs.fetch("rbs").full_gem_path) == ARGV.first

      snapshot = lambda do
        [RBS, RBS::CLI].map do |owner|
          path, line = owner.const_source_location(:Diff, false)
          prefix = ARGV.first + "/"
          abort "outside bundle" unless path && File.realpath(path).start_with?(prefix)
          [File.realpath(path).delete_prefix(prefix), line, owner.autoload?(:Diff, false)]
        end
      end
      before = snapshot.call
      abort "unexpected payload autoload" if RBS.autoload?(:Diff, false)
      payload = RBS::Diff
      driver = RBS::CLI::Diff
      after = snapshot.call
      abort "unexpected identity" unless payload.equal?(RBS::Diff) && !payload.equal?(driver)
      clear = [RBS, RBS::CLI, driver].none? { _1.const_defined?(:RBS, false) } && Object.const_get(:RBS, false).equal?(RBS)
      puts JSON.generate([before, after, clear])
    PROBE
    abort err unless status.success?
    JSON.parse(out)
  end

  def literal(text)
    require_shape(text.is_a?(String) && text.match?(%r{\A[a-z_/]+(?:\.rb)?\z}))
    text.dump
  end

  def slot(file, line, feature = nil)
    require_shape(line.is_a?(Integer) && line.positive?)
    site = "⟨#{literal(file)}, #{line}⟩"
    feature ? ".pending #{site} #{literal(feature)}" : ".loaded #{site}"
  end

  def frame(snapshot)
    require_shape(snapshot.size == 2)
    "⟨#{snapshot.map { slot(*_1) }.join(', ')}⟩"
  end

  def body(files, path)
    parsed = Prism.parse(files.fetch(path))
    require_shape(parsed.success?)
    parsed.value.statements.body
  end

  def nested(nodes, name)
    matches = nodes.select { _1.respond_to?(:constant_path) && _1.constant_path.slice == name }
    require_shape(matches.one?)
    matches.first
  end

  def requires(nodes)
    nodes.grep(Prism::CallNode).filter_map do |call|
      next unless call.name == :require
      arg = call.arguments.arguments.first
      require_shape(!call.receiver && arg.is_a?(Prism::StringNode))
      arg.unescaped
    end
  end

  def input(files, observation)
    before, after, clear = observation
    require_shape([true, false].include?(clear))
    main = nested(body(files, PAYLOAD), "RBS")
    klass = nested(main.body.body, "Diff")
    outer = nested(body(files, CLI), "RBS")
    cli = nested(outer.body.body, "CLI")
    registrations = cli.body.body.grep(Prism::CallNode).select { _1.name == :autoload && _1.arguments.arguments.first.slice == ":Diff" }
    require_shape(registrations.one?)
    call = registrations.first
    feature = call.arguments.arguments.last.unescaped
    events = requires(body(files, ENTRY)).flat_map do |name|
      case name
      when "rbs"
        requires(body(files, LIB)).filter_map do |lib|
          "⟨.rbs, #{slot(PAYLOAD, klass.location.start_line)}⟩" if lib == "rbs/diff"
        end
      when "rbs/cli"
        ["⟨.cli, #{slot(CLI, call.location.start_line, feature)}⟩"]
      else raise "unexpected entry point dependency"
      end
    end
    namespace = nested(body(files, DRIVER), "RBS")
    driver = nested(nested(namespace.body.body, "CLI").body.body, "Diff")
    run = driver.body.body.grep(Prism::DefNode).find { _1.name == :run }
    assignments = run.body.body.grep(Prism::LocalVariableWriteNode).select { _1.name == :diff }
    require_shape(assignments.one? && assignments.first.value.name == :new)
    receiver = assignments.first.value.receiver.slice
    require_shape(["RBS::Diff", "Diff"].include?(receiver))
    definition = "⟨.cli, #{slot(DRIVER, driver.location.start_line)}⟩"
    "⟨[#{events.join(', ')}], #{literal(DRIVER.delete_prefix('lib/').delete_suffix('.rb'))}, " \
      "#{definition}, #{frame(before)}, #{frame(after)}, #{receiver == 'RBS::Diff'}, #{clear}⟩"
  end

  def proof
    root, files = sources
    observation = observe(root)
    text = <<~LEAN
      import CliStartup
      open CliStartup
      def observed : Input := #{input(files, observation)}
      theorem startup : check observed = true := by decide
      theorem first_read {V S E : Type} (value : Site → V) (fallback : S → Receiver.Result S E V) (s : S) :
          read (resolve observed) value fallback s = (.ok (value payload), s) :=
        initial observed startup value fallback s
      theorem remaining_condition {V S E : Type} (value : Site → V) (fallback : S → Receiver.Result S E V)
          (m : Receiver.Model V S E) (env : String → V) (s : S) (lookup : S → V)
          (start : m.atom (.const "RBS::Diff") s = read (resolve observed) value fallback s)
          (pureRead : CliConstructor.PureLookup m lookup) :
          CliConstructor.Stable m env s lookup ↔
            ∀ v t, Receiver.eval m env s CliConstructor.compute = (.ok v, t) → lookup t = value payload :=
        remaining observed startup value fallback m env s lookup start pureRead
      example : check { observed with definition := { observed.definition with owner := .rbs } } = false := by decide
      example : check { observed with clearNesting := false } = false := by decide
    LEAN
    [
      [LIB, 'require "rbs/diff"', 'require "other"'],
      [CLI, "autoload :Diff, 'rbs/cli/diff'", "autoload :Diff, 'rbs/diff'"],
      [DRIVER, "diff = RBS::Diff.new(", "diff = Diff.new("]
    ].each do |file, from, to|
      changed = files.fetch(file).sub(from, to)
      require_shape(changed != files[file])
      text << "example : check #{input(files.merge(file => changed), observation)} = false := by decide\n"
    end
    text
  end
end

abort "usage: cli_startup.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
proof = CliStartup.proof
DirectShop.replay(proof, true)
puts ARGV.empty? ? "Matched eager payload and separate driver autoload in fresh CRuby. Rejected five changes." : proof
