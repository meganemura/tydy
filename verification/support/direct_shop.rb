# frozen_string_literal: true

require_relative "../support/paths"

require "open3"
require "stringio"
require "tmpdir"
require_relative "../../lib/tydy"
require_relative "certificate"

# Both experiments accept just Item#total and a direct Cart#bill call.
module DirectShop
  module_function

  #: (bool condition) -> void
  def require_shape(condition)
    raise ArgumentError, "unsupported shop fixture" unless condition
  end

  # Restrict both sides to one declaration per class and fixed positional
  # parameters. There is no default expression or implicit block in the model.
  #: (Prism::ClassNode klass, Symbol name, Integer arity) -> untyped
  def definition(klass, name, arity)
    require_shape(klass.body.is_a?(Prism::StatementsNode) && klass.body.body.size == 1)
    method = klass.body.body.first
    require_shape(method.is_a?(Prism::DefNode) && method.receiver.nil? && method.name == name)
    require_shape(method.body.is_a?(Prism::StatementsNode) && method.body.body.size == 1)
    params = method.parameters
    require_shape(params.is_a?(Prism::ParametersNode) && params.requireds.size == arity &&
                  params.compact_child_nodes.size == arity && params.requireds.all? { _1.is_a?(Prism::RequiredParameterNode) })
    names = params.requireds.map(&:name)
    require_shape(names.uniq == names)
    [names, method.body.body.first]
  end

  #: (String source, String signature, Symbol target, Integer arity, String argument_type) -> untyped
  def extract(source, signature, target, arity, argument_type)
    parsed = Prism.parse(source)
    require_shape(parsed.success?)
    classes = parsed.value.statements.body
    require_shape(classes.all? { _1.is_a?(Prism::ClassNode) && _1.constant_path.is_a?(Prism::ConstantReadNode) && !_1.superclass })
    require_shape(classes.map(&:name) == %i[Item Cart])
    params, body = definition(classes.first, target, arity)
    caller_params, call = definition(classes.last, :bill, 2)
    require_shape(call.is_a?(Prism::CallNode) && call.receiver.is_a?(Prism::LocalVariableReadNode) &&
                  call.receiver.depth.zero? && call.receiver.name == caller_params.first && call.name == target &&
                  call.call_operator == "." && !call.safe_navigation? && !call.block && call.arguments&.arguments&.size == arity)

    # Match the whole function type. Optional, rest and keyword parameters,
    # blocks, additional overloads and a stale return type all fail here.
    types = params.map { "Integer #{_1}" }.join(", ")
    expected = ["(#{types}) -> Integer",
                "(Item #{caller_params.first}, #{argument_type} #{caller_params.last}) -> Integer"]
    decls = RBS::Parser.parse_signature(signature).last
    require_shape(decls.all? { _1.is_a?(RBS::AST::Declarations::Class) && !_1.super_class && _1.type_params.empty? })
    require_shape(decls.map { _1.name.to_s } == %w[Item Cart])
    decls.each_with_index do |klass, i|
      member = klass.members.first
      require_shape(klass.members.size == 1 && member.is_a?(RBS::AST::Members::MethodDefinition) &&
                    member.kind == :instance && member.name == [target, :bill][i] && !member.visibility &&
                    !member.overloading? && member.overloads.size == 1 && member.overloads.first.method_type.to_s == expected[i])
    end
    [params, body, caller_params, call]
  end

  #: (String source, String signature) -> [String, String]
  def rename(source, signature)
    Dir.mktmpdir("tydy-direct") do |dir|
      Dir.mkdir("#{dir}/lib")
      Dir.mkdir("#{dir}/sig")
      File.write("#{dir}/lib/shop.rb", source)
      File.write("#{dir}/sig/shop.rbs", signature)
      File.write("#{dir}/Steepfile", File.read(File.join(__dir__, "../../test/fixtures/shop/Steepfile")))
      out = StringIO.new
      args = ["rename", "Item#total", "price_total", "--write", "--root", dir, "--checker", "steep"]
      status = Tydy::CLI.new(out, $stderr).run(args)
      abort out.string unless status.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
      [File.read("#{dir}/lib/shop.rb"), File.read("#{dir}/sig/shop.rbs")]
    end
  end

  #: (String old, String new_name) -> String
  def batch(old, new_name)
    <<~LEAN
      def batch : Batch where
        oldName := "total"
        newName := "price_total"
        family := ["Item"]
        inventory := [⟨"Cart#bill", ["Item"]⟩]
        rbs := [⟨"Cart#bill", ["Item"]⟩]
        paths := [⟨"Cart#bill", #{old}, #{new_name}, [⟨"Item", [#{old}], [#{new_name}]⟩]⟩]
    LEAN
  end

  # Probe experiments use the real planner and verify that a refusal
  # leaves the Ruby and RBS byte-for-byte intact.
  #: (String source, String signature, Array[String] command, String? refusal, ?checker: Array[String]) -> [String, String]
  def ticket_edit(source, signature, command, refusal, checker: %w[--checker steep])
    Dir.mktmpdir("ticket") do |dir|
      %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
      FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
      ruby = File.join(dir, "lib/ticket.rb")
      rbs = File.join(dir, "sig/ticket.rbs")
      File.write(ruby, source)
      File.write(rbs, signature)
      out = StringIO.new
      status = Tydy::CLI.new(out, $stderr).run([*command, "--write", "--root", dir, *checker])
      result = JSON.parse(out.string.lines.last).fetch("result")
      actual = File.read(ruby)
      if refusal
        abort out.string unless status == 1 && result["verdict"] == "refused" && out.string.include?(refusal)
        abort "refusal edited files" unless source == actual && signature == File.read(rbs)
      else
        abort out.string unless status.zero? && result.values_at("verdict", "proof") == %w[written checked]
      end
      [actual, File.read(rbs)]
    end
  end

  # Both fixtures start with Ticket#label reading @title on line 3.
  # Unsafe candidates are rebuilt for comparison only in these fixtures.
  #: (String code, String sig, bool extract, String? refusal) -> String
  def private_title(code, sig, extract, refusal)
    if extract
      cmd = %w[extract lib/ticket.rb:3 title]
      proposed = code.sub("    @title", "    title\n  end\n\n  private def title\n    @title")
      signature = "private def title: () -> (::String | nil)"
    else
      cmd = %w[encapsulate Ticket @title]
      proposed = code.gsub("@title", "title").sub(/end\n\z/, "\n  private\n\n  def title\n    @title\n  end\nend\n")
      signature = "private def title: () -> ::String?"
    end
    actual, rbs = ticket_edit(code, sig, cmd, refusal)
    unless refusal
      abort "unexpected edit" unless actual == proposed && rbs.include?(signature)
      abort "other declarations changed" unless rbs.lines.reject { _1.include?(signature) }.join == sig
    end
    refusal ? proposed : actual
  end

  def check_lean(proof)
    Open3.capture3("lake", "env", "lean", "-DwarningAsError=true", "--stdin",
                   stdin_data: proof, chdir: VerificationPaths::LEAN)
  end

  # Replay both the genuine proof and the mutated proofs. A setup failure
  # must never count as a rejected rename.
  #: (String proof, bool accepted) -> void
  def replay(proof, accepted)
    out, err, status = check_lean(proof)
    return if accepted && status.success?
    return if !accepted && !status.success? && out.include?("check batch original rewritten = true\nis false")

    abort "unexpected Lean result:\n#{out}#{err}"
  end
end
