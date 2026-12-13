# frozen_string_literal: true

require_relative "../support/paths"

# Read source as data. Only the generated proposition goes to Lean, never a supplied file.
require "digest"
require "json"
require "open3"
require_relative "split_source"

module CheckSplit
  class Failed < StandardError; end
  class ToolError < StandardError; end

  Unsupported = SplitSource::Unsupported #: singleton(SplitSource::Unsupported)
  module_function

  #: (String path, String label) -> String
  def read(path, label)
    raise Unsupported, "#{label}: regular file required" unless File.file?(path)
    bytes = File.binread(path, 32_769)
    unless bytes && bytes.bytesize <= 32_768 && bytes.ascii_only? && !bytes.include?("\0")
      raise Unsupported, "#{label}: expected up to 32 KiB of nonempty ASCII source"
    end
    bytes.force_encoding(Encoding::UTF_8)
  rescue SystemCallError
    raise Unsupported, "#{label}: could not read file"
  end

  #: (String source, String klass, String name, ?assertion: bool) -> untyped
  def definition(source, klass, name, assertion: false)
    parsed = Prism.parse(source)
    raise Unsupported, "Ruby syntax error" unless parsed.success?
    # Some encoding directives (e.g. coding=us-ascii) are absent from magic_comments.
    comments = parsed.comments.reject { assertion && _1.slice == "#: String" }
    if parsed.data_loc || !parsed.magic_comments.empty? || comments.any? { _1.slice.match?(/[=:]|\A#!/) }
      raise Unsupported, "magic comments and __END__ are unsupported"
    end
    declarations = parsed.value.statements.body
    owner = declarations.first
    unless declarations.one? && owner.is_a?(Prism::ClassNode) && !owner.superclass &&
           owner.constant_path.is_a?(Prism::ConstantReadNode) && owner.name.to_s == klass &&
           owner.body.is_a?(Prism::StatementsNode)
      raise Unsupported, "expected one top-level class #{klass} without a superclass"
    end
    methods = owner.body.body
    unless methods.all? { _1.is_a?(Prism::DefNode) && !_1.receiver } && methods.map(&:name).uniq.size == methods.size
      raise Unsupported, "expected distinct instance method definitions only"
    end
    method = methods.find { _1.name.to_s == name }
    params = method&.parameters
    unless params&.compact_child_nodes&.size == 1 && params.requireds.first.is_a?(Prism::RequiredParameterNode) &&
           method.body.is_a?(Prism::StatementsNode)
      raise Unsupported, "expected #{name} with one required positional parameter and a plain body"
    end
    [method, SplitSource.program(method.body)]
  end

  #: (String source, String klass, String name, Symbol param) -> void
  def signature(source, klass, name, param)
    _, directives, declarations = RBS::Parser.parse_signature(source)
    owner = declarations.first
    unless directives.empty? && declarations.one? && owner.is_a?(RBS::AST::Declarations::Class) &&
           owner.name.to_s == klass && owner.type_params.empty? && !owner.super_class &&
           owner.members.all? { _1.is_a?(RBS::AST::Members::MethodDefinition) && _1.kind == :instance }
      raise Unsupported, "expected one RBS class #{klass} with instance methods"
    end
    matches = owner.members.select { _1.name.to_s == name }
    member = matches.first
    types = ["(String) -> String", "(String #{param}) -> String"]
    unless matches.one? && !member.visibility && !member.overloading? && member.overloads.one? &&
           types.include?(member.overloads.first.method_type.to_s)
      raise Unsupported, "expected one RBS method def #{name}: (String) -> String"
    end
  rescue RBS::ParsingError, SystemStackError
    raise Unsupported, "RBS syntax error"
  end

  #: (String before, String after, Prism::DefNode left, Prism::DefNode right) -> void
  def same_context(before, after, left, right)
    a = left.body.location
    b = right.body.location
    unless before.byteslice(0...a.start_offset) == after.byteslice(0...b.start_offset) &&
           before.byteslice(a.end_offset..) == after.byteslice(b.end_offset..)
      raise Failed, "source outside the selected body changed"
    end
  end

  # Undo only local tokens in the parsed after tree, never strings, comments or other methods.
  # Lean checks whether those edits actually preserved every reaching assignment.
  #: (String before, String after, Prism::DefNode left, Prism::DefNode right) -> untyped
  def edit(before, after, left, right)
    same_context(before, after, left, right)
    writes = [left, right].map { _1.body.body.grep(Prism::LocalVariableWriteNode) }
    differences = writes.first.zip(writes.last).reject { |x, y| x.name == y&.name }
    unless writes.first.size == writes.last.size && differences.one?
      raise Failed, "expected exactly one changed assignment destination"
    end
    from, to = differences.first
    if from.name == left.parameters.requireds.first.name || writes.first.count { _1.name == from.name } < 2 ||
       left.locals.include?(to.name)
      raise Failed, "line #{to.location.start_line}: split a repeated local assignment into a fresh name"
    end
    locations = [to.name_loc]
    queue = [right.body]
    until queue.empty?
      node = queue.pop
      locations << node.location if node.is_a?(Prism::LocalVariableReadNode) && node.name == to.name
      queue.concat(node.compact_child_nodes)
    end
    restored = after.dup
    locations.sort_by(&:start_offset).reverse_each do |loc|
      restored[loc.start_offset...loc.end_offset] = from.name.to_s
    end
    raise Failed, "only the selected local and its reads may change" unless restored == before
    { from: from.name, to: to.name, line: to.location.start_line }
  end

  #: (String proof) -> untyped
  def replay(proof)
    Open3.capture3("lake", "env", "lean", "-DwarningAsError=true", "--stdin",
                   stdin_data: proof, chdir: VerificationPaths::LEAN)
  end

  #: (Array[String] args, Array[String] labels, String script) -> untyped
  def inputs(args, labels, script)
    target, *paths = args
    unless paths.size == labels.size && target.ascii_only? && /\A[A-Z][A-Za-z0-9_]{0,47}#[a-z_][A-Za-z0-9_]{0,47}\z/.match?(target)
      raise Unsupported, "usage: #{script} [--certificate] Class#method #{labels.join(' ')}"
    end
    files = paths.zip(labels).map { |file, label| read(file, label) }
    hashes = labels.zip(files).map { |label, file| "-- #{label} SHA256 #{Digest::SHA256.hexdigest(file)}" }
    [target, files, "-- #{target}\n#{hashes.join("\n")}\n"]
  end

  #: (String proof, String reason) { () -> String } -> void
  def prove(proof, reason)
    out, err, status = replay(proof)
    return if status.success?
    # Tactic diagnostics wrap long parameter names. Require a positive proof of rejection.
    raise Failed, reason if replay(yield).last.success?
    warn out, err
    raise ToolError, "Lean could not replay the proof. Run lake build in verification/lean"
  end

  #: (Array[String] args) -> untyped
  def check(args)
    target, files, header = inputs(args, %w[before.rb before.rbs after.rb after.rbs], "check_split.rb")
    klass, name = target.split("#")
    before, rbs, after, updated = files
    raise Failed, "RBS changed during a local split" unless rbs == updated
    left, original = definition(before, klass, name)
    right, rewritten = definition(after, klass, name)
    param = left.parameters.requireds.first.name
    signature(rbs, klass, name, param)
    change = edit(before, after, left, right)
    proof = header + SplitSource.render(original, rewritten, "SplitProof", param)
    reason = "check reads of #{change[:from]} and #{change[:to]} around line #{change[:line]}: reaching assignment changed"
    prove(proof, reason) { SplitSource.render(original, rewritten, "SplitProof", param, reject: true) }
    [{ status: "verified", target: target, **change }, proof]
  end

  #: () { (Array[String]) -> untyped } -> void
  def main
    certificate = ARGV.first == "--certificate"
    ARGV.shift if certificate
    result, proof = yield ARGV
    puts(certificate ? proof : JSON.generate(result))
  rescue Failed => error
    puts JSON.generate(status: "failed", reason: error.message)
    exit 1
  rescue Unsupported => error
    puts JSON.generate(status: "unsupported", reason: error.message)
    exit 2
  rescue SystemCallError, ToolError => error
    puts JSON.generate(status: "error", reason: error.message)
    exit 3
  end
end

CheckSplit.main { CheckSplit.check(_1) } if $PROGRAM_NAME == __FILE__
