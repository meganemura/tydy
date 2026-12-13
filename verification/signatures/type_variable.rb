# frozen_string_literal: true

# Compare the AST for each overload with the type DefinitionBuilder
# assigns to the same result. A nil body satisfies both versions.
require_relative "../support/direct_shop"

module TypeVariable
  module_function

  # Class binder, singleton method, method signature
  CASES = [
    [false, false, "[New] () -> Gone?"],
    [true, false, "() -> Gone?"],
    [false, false, "[New] () -> ::Lib::Gone?"],
    [true, true, "() -> Gone?"],
    [false, true, "[New] () -> Gone?"],
    [false, false, "[New] () -> Gone? | () -> Gone?"],
    [false, false, "() -> Gone? | [New] () -> Gone?"],
    [false, false, "[New] () -> [New, Gone]?"]
  ].freeze

  def occurrences(method_type)
    optional = method_type.type.return_type
    raise unless optional.is_a?(RBS::Types::Optional)
    node = optional.type
    node.is_a?(RBS::Types::Tuple) ? node.types : [node]
  end

  def binding(node, owner, method, instance)
    case node
    when RBS::Types::ClassInstance
      raise unless node.args.empty? && node.name.absolute?
      ".className #{node.name.to_s.to_json}"
    when RBS::Types::Variable
      return ".methodParam #{node.name.to_s.to_json}" if method.include?(node.name)
      raise unless instance && owner.include?(node.name)
      ".ownerParam #{node.name.to_s.to_json}"
    else
      raise "unsupported result"
    end
  end

  def observe(dir)
    raw = RBS::Parser.parse_signature(dir.join("sig/items.rbs").read).last
    klass = raw.fetch(0).members.fetch(1)
    owner = klass.type_params.map(&:name)
    member = klass.members.fetch(0)
    instance = member.kind == :instance
    loader = RBS::EnvironmentLoader.new
    loader.add(path: dir.join("sig"))
    builder = RBS::DefinitionBuilder.new(env: RBS::Environment.from_loader(loader).resolve_type_names)
    key = RBS::TypeName.parse("::Lib::Kept")
    definition = instance ? builder.build_instance(key) : builder.build_singleton(key)
    types = definition.methods.fetch(:value).method_types
    raise unless types.size == member.overloads.size
    member.overloads.each_with_index.flat_map do |overload, i|
      method = overload.method_type.type_params.map(&:name)
      # The fixtures use distinct binders, so the observed variable
      # has a unique declaration independently of lookup priority.
      raise if instance && !(owner & method).empty?
      scope = "⟨#{owner.to_json}, #{method.to_json}, #{instance}⟩"
      written = occurrences(overload.method_type)
      resolved = occurrences(types.fetch(i))
      raise unless written.size == resolved.size && !written.empty?
      written.zip(resolved).map do |token, result|
        [scope, token.location.source, binding(result, owner, method, instance)]
      end
    end
  end

  def experiment(dir, generic, singleton, signature)
    %w[lib sig].each { dir.join(_1).mkdir }
    dir.join("Steepfile").write("target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
    ruby = dir.join("lib/items.rb")
    sig = dir.join("sig/items.rbs")
    name = singleton ? "self.value" : "value"
    source = "module Lib\n  class Gone\n  end\n  class Kept\n    def #{name} = nil\n  end\nend\n"
    consumer = source.sub(" = nil", ": #{signature}").sub("Kept", generic ? "Kept[New]" : "Kept")
    ruby.write(source)
    sig.write(consumer)
    before = observe(dir)
    out = StringIO.new
    status = Tydy::CLI.new(out, $stderr).run(%W[class Lib::Gone New --write --root #{dir} --checker steep])
    raise out.string unless status.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
    raise unless ruby.read == source.sub("class Gone", "class New")
    actual = observe(dir)
    bare = consumer.gsub("::Lib::Gone", "Gone").gsub("Gone", "New")
    raise unless sig.read.gsub("::Lib::New", "New") == bare
    sig.write(bare)
    control = observe(dir)
    raise unless before.size == actual.size && actual.size == control.size
    before.zip(actual, control)
  end

  def run
    proof = +"import TypeVariable\nopen TypeVariable\n"
    CASES.each do |args|
      rows = Dir.mktmpdir { |tmp| experiment(Pathname(tmp), *args) }
      rows.each do |original, actual, control|
        scope, source, result = original
        raise unless scope == actual.first && scope == control.first && control[1] == "New"
        if source == "New"
          raise unless original == actual && original == control
          proof << "example : resolve #{scope} \"New\" \"::Lib::New\" false = #{result} := by decide\n"
          next
        else
          raise unless %w[Gone ::Lib::Gone].include?(source) && result == '.className "::Lib::Gone"'
          raise unless %w[New ::Lib::New].include?(actual[1])
          proof << <<~LEAN
            example : resolve #{scope} "New" "::Lib::New" #{actual[1] == "::Lib::New"} = #{actual[2]} ∧
                (#{actual[2]} : Binding) = .className "::Lib::New" :=
              replay #{scope} "New" "::Lib::New" #{source == "::Lib::Gone"} #{actual[1] == "::Lib::New"}
                _ (by decide) (by decide)
          LEAN
        end
        proof << <<~LEAN
          example : resolve #{scope} "New" "::Lib::New" false = #{control[2]} := by decide
        LEAN
      end
    end
    DirectShop.replay(proof, true)
    proof
  end
end

abort "usage: type_variable.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
proof = TypeVariable.run
puts ARGV.empty? ? "Checked eight class renames, including two overload orders and an existing variable." : proof
