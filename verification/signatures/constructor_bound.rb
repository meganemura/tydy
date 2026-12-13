# frozen_string_literal: true

# Compare the method and the constructor that RBS actually publishes.
require_relative "../support/direct_shop"

module ConstructorBound
  module_function

  PATH = "sig/items.rbs"

  def fixture(mode, role, ref)
    owner = mode == :child || mode == :introduced ? "Pair" : "Pair[A]"
    name = mode == :alias || mode == :ordinary ? :setup : :initialize
    params = "[A, B #{role} #{ref}] (A, B) -> void"
    source = +"class #{owner}\n  def #{name}: #{params}\n"
    source << "  alias initialize setup\n" if mode == :alias
    source << "  def initialize: #{params}\n" if mode == :ordinary
    source << "end\n"
    source << "class Child[A] < Pair\nend\n" if mode == :child
    source << "class Child[P] < Pair\nend\n" if mode == :introduced
    [source, name, owner == "Pair" ? "::Child" : "::Pair"]
  end

  # The declared method has two slots. The constructor also binds
  # its class parameter first. Discard the spelling of fresh names.
  def site(method, owner)
    raise unless method.method_types.one?
    signature = method.method_types.first
    names = signature.type_param_names
    raise unless names.uniq == names && names.size == (owner ? 3 : 2)
    args = signature.type.required_positionals.map(&:type)
    raise unless args.all? { _1.is_a?(RBS::Types::Variable) } && args.map(&:name) == names.last(2)
    if owner
      result = signature.type.return_type
      raise unless result.name.to_s == owner && result.args.one? && result.args.first.name == names.first
    end
    param = signature.type_params.last
    raise unless [param.upper_bound_type, param.lower_bound_type].compact.one?
    root = param.upper_bound_type || param.lower_bound_type
    depth = 0
    while root.is_a?(RBS::Types::ClassInstance) && root.name.to_s == "::Array" && root.args.one?
      depth += 1
      root = root.args.first
    end
    raise unless root.is_a?(RBS::Types::Variable)
    index = names.index(root.name)
    raise unless index && index < names.size - 1
    [names.size, param.upper_bound_type ? :upper : :lower, depth, index]
  end

  def observe(dir, name, owner)
    loader = RBS::EnvironmentLoader.new
    loader.add(path: dir.join("sig"))
    env = RBS::Environment.from_loader(loader).resolve_type_names
    builder = RBS::DefinitionBuilder.new(env: env)
    declared = builder.build_instance(RBS::TypeName.parse("::Pair")).methods.fetch(name)
    published = builder.build_singleton(RBS::TypeName.parse(owner)).methods.fetch(:new)
    [site(declared, nil), site(published, owner)]
  end

  def claim(before, after)
    n, role, depth, a = before
    raise unless before.take(3) == after.take(3)
    b = after.last
    yes = a == b
    <<~LEAN
      example : #{yes ? "" : "¬ "}(∀ input : Fin #{n} → Domain,
          accepts .#{role} #{depth} #{n - 1} #{a} input ↔ accepts .#{role} #{depth} #{n - 1} #{b} input) := by
        rw [same_iff _ _ _ _ _ (by decide) (by decide)] <;> decide
    LEAN
  end

  def check(dir, mode, role, ref)
    %w[lib sig].each { dir.join(_1).mkdir }
    dir.join("Steepfile").write("target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
    source, name, owner = fixture(mode, role, ref)
    dir.join("lib/items.rb").write("class Pair\n  def #{name}(a,b)\n  end\nend\n")
    file = dir.join(PATH)
    file.write(source)
    before = observe(dir, name, owner)
    first = source.lines[1].index("[") + 2
    out = StringIO.new
    status = Tydy::CLI.new(out, $stderr).run(%W[rename-type-param #{PATH}:2:#{first} P --root #{dir} --write])
    rows = out.string.lines.map { JSON.parse(_1) }
    proposed = source.lines
    edits = rows.filter_map { _1["edit"] }
    raise unless edits.size == 3
    edits.reverse_each do |e|
      i = e.fetch("column") - 1
      raise unless e["path"] == PATH && e["line"] == 2 && proposed[1][i] == "A" && e["text"] == "P"
      proposed[1][i] = "P"
    end
    changed = mode != :ordinary && ref == "A"
    verdict = rows.last.dig("result", "verdict")
    if changed
      raise out.string unless status == 1 && verdict == "refused" && file.read == source
      raise unless rows.any? { _1.dig("blocker", "reason")&.include?("#{owner}.new") }
      file.write(proposed.join) # Observe the refused proposal only in the disposable copy.
    else
      raise out.string unless status.zero? && verdict == "written" && file.read == proposed.join
    end
    after = observe(dir, name, owner)
    raise unless before.first == after.first && (before.last != after.last) == changed
    before.zip(after).map { claim(*_1) }.join
  end

  def run
    proof = +"import ConstructorBound\nopen ConstructorBound\n"
    cases = [:direct, :child, :introduced, :alias, :ordinary].map { [_1, "<", "A"] }
    cases += [[:direct, ">", "A"], [:direct, "<", "Array[A]"], [:direct, ">", "Array[A]"]]
    cases.each { |args| proof << Dir.mktmpdir { |d| check(Pathname(d), *args) } }
    DirectShop.replay(proof, true)
    proof
  end
end

abort "usage: constructor_bound.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
proof = ConstructorBound.run
puts ARGV.empty? ? "Checked eight method renames. Five changed a generated constructor bound." : proof
