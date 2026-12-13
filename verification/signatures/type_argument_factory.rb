# frozen_string_literal: true

require_relative "type_applications"

module FactoryTypeArguments
  module_function

  CASES = {
    ordinary: ["Data.define(\n      pick(:label) # $ field\n    )", nil, []],
    absolute: ["::Data.define(\n      pick(:label) # $ field\n    )", nil, []],
    struct: ["Struct.new(\n      pick(:label), # $ field\n      keyword_init: true\n    )", nil, []],
    qualified: ["Lib::Data.define(\n      pick(:label), # $ field\n      pick(:other)\n    )", ":label", ["::Probe::field"]],
    opener: ["Data.define( # $ untyped\n      pick(:label) # $ field\n    )", ":label", %w[untyped ::Probe::field]],
    assertion: ["Data.define(\n      pick(:label) # $ field\n    ) #: untyped", ":label", ["::Probe::field"]],
    block: ["Data.define(\n      pick(:label) # $ field\n    ) do\n      Probe.new.pick(:member) # $ field\n    end", ":member", ["::Probe::field"]]
  }.freeze

  SIGNATURE = <<~RBS
    module Lib
      class Data = ::Data
    end
    class Probe
      type field = Symbol
      type kept = field
      def pick: [A] (Symbol) -> Symbol
      def build: () -> untyped
    end
  RBS

  def sites(text)
    env = RBS::Environment.new
    factory = Steep::AST::Types::Factory.new(builder: RBS::DefinitionBuilder.new(env: env))
    source = Steep::Source.parse(text, path: Pathname("lib/items.rb"), factory: factory)
    result = []
    walk = lambda do |node|
      next unless node.is_a?(Parser::AST::Node)
      if node.type == :tapp
        call, annotation = node.children
        call = call.children.first if %i[block numblock itblock].include?(call.type)
        selector = call.location.selector
        result << [annotation.line, selector.line, selector.column]
      end
      node.children.each { walk.call(_1) }
    end
    walk.call(source.node)
    result
  end

  def runtime(text)
    scope = Module.new
    scope.module_eval(text)
    structure = scope.const_get(:Probe).new.build
    contents = structure.members.to_h { |name| [name, name.to_s] }
    [structure.members, structure.new(**contents).to_h]
  end

  def observe(dir)
    arguments = TypeApplications.observe_all(dir)
    raise arguments.inspect unless arguments.all?(&:one?)
    arguments.flatten
  end

  def run(name, body, label, expected_before)
    Dir.mktmpdir("tydy-factory-type-argument") do |tmp|
      dir = Pathname(tmp)
      %w[lib sig].each { dir.join(_1).mkdir }
      dir.join("Steepfile").write("target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
      ruby = dir.join("lib/items.rb")
      source = <<~RUBY.sub("BODY", body)
        module Lib
          Data = ::Data
        end
        class Probe
          def pick(value) = value
          def build
            BODY
          end
        end
      RUBY
      ruby.write(source)
      dir.join("sig/items.rbs").write(SIGNATURE)
      args_before = observe(dir)
      out = StringIO.new
      code = Tydy::CLI.new(out, $stderr).run(%W[inline-type Probe::field --root #{tmp} --checker steep --write])
      raise out.string unless code.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
      after = ruby.read
      argument_line = label && source.lines.find { _1.include?("pick(#{label})") }
      expected = argument_line ? source.sub(argument_line, argument_line.sub("# $ field", "# $ ::Symbol")) : source
      raise name.to_s unless after == expected && runtime(after) == runtime(source) && args_before == expected_before
      args_after = observe(dir)
      raise args_after.inspect unless args_after == expected_before.map { _1 == "::Probe::field" ? "::Symbol" : _1 }
      moved = if name == :qualified
        after.sub(", # $ ::Symbol\n", ",\n").sub("pick(:other)", "pick(:other) # $ ::Symbol")
      end
      [sites(source), sites(after), args_before, args_after, moved && sites(moved)]
    end
  end

  def lean_sites(sites)
    "[" + sites.map { |row| "(#{row.join(', ')})" }.join(", ") + "]"
  end

  def lean_args(args)
    "[" + args.map { |name| "⟨[], #{name.to_json}⟩" }.join(", ") + "]"
  end

  def proof
    proof = +<<~LEAN
      import TypeArguments
      open TypeArguments
      def beforeName (n : String) := if n = "::Probe::field" then "::Symbol" else n
    LEAN
    CASES.each do |name, (body, label, expected_before)|
      before, after, args_before, args_after, moved = run(name, body, label, expected_before)
      proof << <<~LEAN
        namespace #{name.to_s.capitalize}
        def before : List (Nat × Nat × Nat) := #{lean_sites(before)}
        def after : List (Nat × Nat × Nat) := #{lean_sites(after)}
        def argsBefore : List Arg := #{lean_args(args_before)}
        def argsAfter : List Arg := #{lean_args(args_after)}
        example : before = after := by decide
        example : argsBefore.length = argsAfter.length ∧
            ∀ i : Nat, argsBefore[i]?.map (read beforeName) = argsAfter[i]?.map (read id) :=
          preserves "::Probe::field" "::Symbol" argsBefore argsAfter beforeName id
            (by decide) (by intro n h; simp [beforeName, h]) (by decide)
      LEAN
      if moved
        proof << <<~LEAN
          def moved : List (Nat × Nat × Nat) := #{lean_sites(moved)}
          example : moved.length = before.length ∧ moved ≠ before := by decide
        LEAN
      end
      proof << "end #{name.to_s.capitalize}\n"
    end
    proof
  end
end

DirectShop.replay(FactoryTypeArguments.proof, true)
puts "Checked seven factory layouts and detected a type argument moved to another call."
