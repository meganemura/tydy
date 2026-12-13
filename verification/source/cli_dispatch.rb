# frozen_string_literal: true

# Parse the pinned RBS CLI and its resolved signatures without loading the
# command implementations. All counterexamples are edits to in-memory text.
require "digest"
require "rbs"
require_relative "../support/direct_shop"

DOMAINS = { "::String" => ".string", "::Array[::String]" => ".strings",
            "::RBS::CLI::LibraryOptions" => ".options", "top" => ".top" }.freeze

#: (bool condition) -> void
def require_shape(condition)
  raise ArgumentError, "unsupported RBS CLI evidence" unless condition
end

#: (Pathname path) -> Hash[Symbol, Array[String]]
def signatures(path)
  loader = RBS::EnvironmentLoader.new
  loader.add(path: path)
  env = RBS::Environment.from_loader(loader).resolve_type_names
  decls = env.class_decls.fetch(RBS::TypeName.parse("::RBS::CLI")).each_decl.to_a
  require_shape(decls.one?)
  contracts = {}
  decls.first.members.grep(RBS::AST::Members::MethodDefinition).each do |member|
    name = member.name
    next unless name == :run || name.to_s.start_with?("run_")
    require_shape(member.kind == :instance && !member.overloading? && member.overloads.one? && !contracts.key?(name))
    method = member.overloads.first.method_type
    fn = method.type
    require_shape(method.type_params.empty? && !method.block && !fn.has_keyword? && fn.optional_positionals.empty? &&
                  !fn.rest_positionals && fn.trailing_positionals.empty? && fn.return_type.to_s == "::Integer")
    contracts[name] = fn.required_positionals.map { DOMAINS.fetch(_1.type.to_s) }
  end
  require_shape(contracts.delete(:run) == [".strings"] && contracts.values.all? { _1.size == 2 })
  contracts
end

#: (Prism::DefNode run) -> Array[String]
def arguments(run)
  require_shape(run.parameters.slice == "args")
  body = run.body.body
  require_shape(body.size == 10 && body[1].slice == "options = LibraryOptions.new" &&
                body[7].slice == "opts.order!(args)" && body[8].slice == "command = args.shift&.to_sym")
  choice = body.last
  require_shape(choice.is_a?(Prism::CaseNode) && choice.predicate.slice == "command" &&
                choice.conditions.map { _1.conditions.map(&:slice) } == [[":version"], ["*COMMANDS"]])
  values = { args: ".remaining", options: ".options" }
  branch = choice.conditions.last.statements.body.dup
  call = branch.pop
  branch.each do |node|
    require_shape(node.is_a?(Prism::LocalVariableWriteNode) && values.key?(node.name) && node.value.is_a?(Prism::StringNode))
    values[node.name] = ".literal #{Certificate.name(node.value.unescaped)}"
  end
  require_shape(call.is_a?(Prism::CallNode) && !call.receiver && call.name == :__send__ && !call.block)
  key, *args = call.arguments.arguments
  require_shape(key.is_a?(Prism::InterpolatedSymbolNode) && key.slice == ':"run_#{command}"' && args.size == 2)
  args.map do |arg|
    require_shape(arg.is_a?(Prism::LocalVariableReadNode))
    values.fetch(arg.name)
  end
end

#: (String source, Hash[Symbol, Array[String]] contracts) -> String
def plan(source, contracts)
  tree = Prism.parse(source)
  modules = tree.value.statements.body.grep(Prism::ModuleNode)
  require_shape(tree.success? && modules.one? && modules.first.constant_path.slice == "RBS")
  classes = modules.first.body.body.grep(Prism::ClassNode)
  require_shape(classes.one? && classes.first.constant_path.slice == "CLI")
  body = classes.first.body.body
  tables = body.grep(Prism::ConstantWriteNode).select { _1.name == :COMMANDS }
  require_shape(tables.one? && tables.first.value.is_a?(Prism::ArrayNode))
  commands = tables.first.value.elements.map do |key|
    require_shape(key.is_a?(Prism::SymbolNode))
    key.unescaped
  end
  require_shape(!commands.empty? && commands.uniq == commands && !commands.include?("version"))
  methods = body.grep(Prism::DefNode).select { _1.name == :run || _1.name.to_s.start_with?("run_") }
  require_shape(methods.map(&:name).sort == ([:run] + contracts.keys).sort)
  args = arguments(methods.find { _1.name == :run })
  rows = methods.reject { _1.name == :run }.map do |m|
    params = m.parameters
    require_shape(!m.receiver && params && params.requireds == params.compact_child_nodes &&
                  params.requireds.all? { _1.is_a?(Prism::RequiredParameterNode) })
    "⟨#{Certificate.name(m.name.to_s)}, #{params.requireds.size}, (#{contracts.fetch(m.name).join(', ')})⟩"
  end
  "⟨#{Certificate.names(commands)}, [#{rows.join(', ')}], (#{args.join(', ')})⟩"
end

#: () -> [Pathname, String, Hash[Symbol, Array[String]]]
def cli_files
  spec = Gem.loaded_specs.fetch("rbs")
  root = Pathname(spec.full_gem_path)
  ruby = root.join("lib/rbs/cli.rb")
  sig = root.join("sig/cli.rbs")
  abort "unexpected CLI sources" unless spec.version.to_s == "4.3.0" &&
    Digest::SHA256.file(ruby).hexdigest == "8ffd2bce36ebb95b61f3c9162350cc06911a942883b26084a5d3fb713937ab2a" &&
    Digest::SHA256.file(sig).hexdigest == "8d3d2ab80064b78e51a1db80de0c7fdcbe540c9f6a15030dc3e05cb3c08b8c5b"
  source = ruby.read
  contracts = signatures(sig)
  [root, source, contracts]
end

if $PROGRAM_NAME == __FILE__
  abort "usage: cli_dispatch.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
  _, source, contracts = cli_files
  proof = <<~LEAN
    import CliDispatch
    open CliDispatch
    def cli : Plan := #{plan(source, contracts)}
    theorem cli_checked : check cli = true := by decide
    theorem cli_accepts : Spec cli := (check_iff cli).mp cli_checked
    theorem dispatch_accepts (cmd : String) (selected : cmd ∈ cli.commands)
        (h : Handler) (covered : h ∈ cli.handlers) (target : h.name = "run_" ++ cmd)
        (rest : List String) (id : Nat) :
        h.arity = 2 ∧ Calls h.params (.strings rest, .options id) :=
      dispatch cli cli_checked cmd selected h covered target rest id
    example : cli.commands.length = 16 ∧ cli.handlers.length = 17 := by decide
    -- A second runtime candidate with a different contract would invalidate
    -- the result even though the direct definition itself still passes.
    example : check { cli with handlers := cli.handlers ++ [⟨"run_ast", 2, (.string, .top)⟩] } = false := by decide
  LEAN

  send_site = '__send__ :"run_#{command}", args, options'
  [
    ["extra", source.sub("COMMANDS = [", "COMMANDS = [:prototype_file, "), true],
    ["swapped", source.sub(send_site, '__send__ :"run_#{command}", options, args'), true],
    ["reassigned", source.sub(send_site, "options = \"wrong\"\n        #{send_site}"), true],
    ["missing", source.sub("COMMANDS = [", "COMMANDS = [:absent, "), false],
    ["arity", source.sub("def run_ast(args, options)", "def run_ast(args)"), false]
  ].each do |name, mutant, same_shape|
    abort "missing mutation" if source == mutant
    proof << "def #{name} : Plan := #{plan(mutant, contracts)}\n"
    proof << "example : shape #{name} = #{same_shape} ∧ check #{name} = false := by decide\n"
  end
  proof << <<~LEAN
    example : targets extra "prototype_file" = [⟨"run_prototype_file", 2, (.string, .strings)⟩] := by rfl
    example (rest : List String) (id : Nat) :
        ¬ Calls (.string, .strings) (.strings rest, .options id) := by simp [Calls, Accepts]
    -- These two declarations accept top in the second slot. A static
    -- check does not prove that their bodies can use every such value.
    example : check { reassigned with commands := ["annotate", "subtract"] } = true := by decide
  LEAN
  DirectShop.replay(proof, true)
  puts ARGV == ["--emit"] ? proof : "Checked 16 CLI dispatches. Rejected five source changes and a conflicting runtime candidate."
end
