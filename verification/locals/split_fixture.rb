# frozen_string_literal: true

require_relative "../support/paths"

# Shared CLI, single-method extraction boundary and proof replay for ProductCode.
require_relative "../support/direct_shop"
require_relative "split_source"

module SplitFixture
  module_function

  #: (String source, String signature, Integer line) -> [String, String]
  def split(source, signature, line)
    Dir.mktmpdir("tydy-split") do |dir|
      Dir.mkdir("#{dir}/lib")
      Dir.mkdir("#{dir}/sig")
      File.write("#{dir}/lib/product_code.rb", source)
      File.write("#{dir}/sig/product_code.rbs", signature)
      File.write("#{dir}/Steepfile", File.read(File.join(__dir__, "../../test/fixtures/shop/Steepfile")))
      out = StringIO.new
      args = ["split-local", "lib/product_code.rb:#{line}", "segments", "--write", "--root", dir]
      status = Tydy::CLI.new(out, $stderr).run(args)
      abort out.string unless status.zero? && JSON.parse(out.string.lines.last).dig("result", "proof") == "checked"
      [File.read("#{dir}/lib/product_code.rb"), File.read("#{dir}/sig/product_code.rbs")]
    end
  end

  #: (Prism::Node node) -> String
  def read_local(node)
    DirectShop.require_shape(node.is_a?(Prism::LocalVariableReadNode) && node.depth.zero?)
    Certificate.name(node.name.to_s)
  end

  #: (String source, Symbol name, Integer count) -> untyped
  def definition(source, name, count)
    parsed = Prism.parse(source)
    classes = parsed.value.statements.body
    klass = classes.first
    DirectShop.require_shape(parsed.success? && classes.size == 1 && klass.is_a?(Prism::ClassNode) &&
                             klass.constant_path.is_a?(Prism::ConstantReadNode) && klass.name == :ProductCode &&
                             !klass.superclass && klass.body.is_a?(Prism::StatementsNode) && klass.body.body.size == count)
    method = klass.body.body.first
    DirectShop.require_shape(method.is_a?(Prism::DefNode) && !method.receiver && method.name == name &&
                             method.parameters&.compact_child_nodes&.size == 1 &&
                             method.parameters.requireds.first.is_a?(Prism::RequiredParameterNode) &&
                             method.parameters.requireds.first.name == :text && method.body.is_a?(Prism::StatementsNode))
    method
  end

  #: (String proof) -> void
  def reject_mutant(proof)
    out, err, status = Open3.capture3("lake", "env", "lean", "-DwarningAsError=true", "--stdin",
                                      stdin_data: proof, chdir: VerificationPaths::LEAN)
    abort "unexpected Lean result: #{out}#{err}" unless !status.success? && out.include?("original rewritten = true\nis false")
  end
end
