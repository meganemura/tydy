# frozen_string_literal: true

# Follow the RBS diff command through a keyword call and a public send.
require_relative "cli_dispatch"

#: (Prism::CallNode call) -> String
def role(call)
  require_shape(call.is_a?(Prism::CallNode) && call.name == :new && !call.block)
  { "Diff" => ".driver", "RBS::Diff" => ".payload", "RBS::CLI" => ".cli" }.fetch(call.receiver.slice)
end

#: (String outer) -> [String, Array[String]]
def forwarding(outer)
  tree = Prism.parse(outer)
  methods = tree.value.breadth_first_search_all { _1.is_a?(Prism::DefNode) && _1.name == :run_diff }
  require_shape(tree.success? && methods.one? && methods.first.body.body.one?)
  wrapper = methods.first
  locals = wrapper.parameters.requireds.map(&:name)
  require_shape(locals.size == 2)
  call = wrapper.body.body.first
  require_shape(call.is_a?(Prism::CallNode) && call.name == :run && !call.block && call.arguments.arguments.one?)
  kwargs = call.arguments.arguments.first
  require_shape(kwargs.is_a?(Prism::KeywordHashNode))
  pairs = kwargs.elements.map do |pair|
    require_shape(pair.is_a?(Prism::AssocNode) && pair.key.is_a?(Prism::SymbolNode) && pair.value.is_a?(Prism::LocalVariableReadNode))
    input = %w[.remaining .options].fetch(locals.index(pair.value.name))
    "(#{Certificate.name(pair.key.unescaped)}, #{input})"
  end
  [role(call.receiver), pairs]
end

#: (Pathname root) -> [Array[String], Array[Symbol]]
def diff_contract(root)
  loader = RBS::EnvironmentLoader.new
  %w[sig/cli.rbs sig/cli/diff.rbs sig/diff.rbs].each { loader.add(path: root.join(_1)) }
  env = RBS::Environment.from_loader(loader).resolve_type_names
  driver = env.class_decls.fetch(RBS::TypeName.parse("::RBS::CLI::Diff")).each_decl.to_a
  require_shape(driver.one?)
  methods = driver.first.members.grep(RBS::AST::Members::MethodDefinition)
  require_shape(methods.map(&:name).uniq.size == methods.size &&
                methods.all? { _1.kind == :instance && !_1.visibility && !_1.overloading? && _1.overloads.one? })
  run = methods.find { _1.name == :run }.overloads.first.method_type
  fn = run.type
  require_shape(!run.block && run.type_params.empty? && fn.return_type.to_s == "::Integer" &&
                fn.each_param.to_a.size == fn.required_keywords.size && !fn.rest_keywords)
  keys = fn.required_keywords.map { |k, v| "(#{Certificate.name(k.to_s)}, #{DOMAINS.fetch(v.type.to_s)})" }
  outputs = methods.select { _1.name.to_s.start_with?("run_") }
  require_shape(outputs.all? { _1.overloads.first.method_type.to_s == "(::RBS::Diff) -> void" })
  [keys, outputs.map(&:name)]
end

#: (String outer, String inner, Array[String] keys, Array[Symbol] outputs) -> String
def route(outer, inner, keys, outputs)
  driver, pairs = forwarding(outer)
  parsed = Prism.parse(inner)
  require_shape(parsed.success?)
  body = parsed.value.statements.body
  %w[RBS CLI Diff].each do |owner|
    require_shape(body.one? && body.first.constant_path.slice == owner)
    body = body.first.body.body
  end
  require_shape(body.all? { _1.is_a?(Prism::DefNode) && !_1.receiver })
  handlers = body.select { _1.name.to_s.start_with?("run_") }
  require_shape(handlers.map(&:name).sort == outputs.sort)
  endpoints = handlers.map do |handler|
    params = handler.parameters
    require_shape(params.requireds == params.compact_child_nodes)
    "⟨.driver, #{Certificate.name(handler.name.to_s)}, #{params.requireds.size}, .payload, true⟩"
  end
  run = body.find { _1.name == :run }
  params = run.parameters
  require_shape(params.keywords == params.compact_child_nodes && params.keywords.all? { _1.is_a?(Prism::RequiredKeywordParameterNode) })
  labels = Certificate.names(params.keywords.map { _1.name.to_s })
  statements = run.body.body
  guard, assignment, *updates, send, status = statements.drop(8)
  require_shape(statements[7].slice == "opt.parse!(argv)" && guard.is_a?(Prism::UnlessNode) &&
                guard.predicate.is_a?(Prism::AndNode) && guard.predicate.left.slice == "format && type_name" && guard.statements.body.last.slice == "return 1")
  test = guard.predicate.right
  require_shape(test.name == :include? && test.arguments.slice == "format" && test.receiver.is_a?(Prism::ArrayNode))
  formats = test.receiver.elements.map do |node|
    require_shape(node.is_a?(Prism::StringNode))
    node.unescaped
  end
  require_shape(assignment.name == :diff && send.slice == 'public_send("run_#{format}", diff)' && status.slice == "0")
  payload = role(assignment.value)
  override = "none"
  updates.each do |node|
    require_shape(node.is_a?(Prism::LocalVariableWriteNode) && node.name == :format && node.value.is_a?(Prism::StringNode))
    override = "some #{Certificate.name(node.value.unescaped)}"
  end
  "⟨#{driver}, [#{pairs.join(', ')}], #{labels}, [#{keys.join(', ')}], " \
    "#{Certificate.names(formats)}, #{override}, #{payload}, [#{endpoints.join(', ')}]⟩"
end

#: () -> [Pathname, String, Hash[Symbol, Array[String]], String, Array[String], Array[Symbol]]
def diff_files
  root, source, contracts = cli_files
  {
    "lib/rbs/cli/diff.rb" => "5db1fc44e1b33f4b3d8768769f68d0c3a73f67c6239e50fa2f1d03218e335824",
    "sig/cli/diff.rbs" => "486a153de8b1956ce20edd84dd36735730a9df77d2a20747b9953deadeb83033",
    "sig/diff.rbs" => "f166afedc8e7767c29a52d16509cf9f331fc98922b64364692782abddd01cd15"
  }.each { |path, digest| abort "unexpected #{path}" unless Digest::SHA256.file(root.join(path)).hexdigest == digest }
  inner = root.join("lib/rbs/cli/diff.rb").read
  keys, outputs = diff_contract(root)
  [root, source, contracts, inner, keys, outputs]
end

#: (String source, Hash[Symbol, Array[String]] contracts, String inner, Array[String] keys, Array[Symbol] outputs) -> String
def diff_proof(source, contracts, inner, keys, outputs)
  <<~LEAN
    import CliDiff
    open CliDispatch CliDiff
    def cli : Plan := #{plan(source, contracts)}
    def route : Route := #{route(source, inner, keys, outputs)}
    theorem route_checked : checkRoute cli route = true := by decide
    def outer : Handler := ⟨"run_diff", 2, (.strings, .options)⟩
    theorem forwarded_values (rest : List String) (id : Nat) :
        (bindKeywords route rest id).Perm [("argv", .strings rest), ("library_options", .options id)] :=
      (forwarded cli route route_checked outer (by decide) rfl rest id).2.2.2.2
    theorem accepted_keywords (rest : List String) (id : Nat) (key : String) (value : Value)
        (supplied : (key, value) ∈ bindKeywords route rest id) :
        key ∈ route.parameters ∧ ∃ d, (key, d) ∈ route.signature ∧ Accepts d value :=
      keywords_accepted cli route route_checked rest id key value supplied
    theorem handler (format : String) (allowed : format ∈ route.formats) (e : Endpoint)
        (covered : e ∈ candidates route format) :
        e.owner = .driver ∧ e.name = "run_" ++ format ∧ e.visible = true ∧
        e.arity = 1 ∧ e.input = .payload ∧ route.payload = .payload :=
      (resolved cli route route_checked format allowed).2.2 e covered
  LEAN
end

if $PROGRAM_NAME == __FILE__
  abort "usage: cli_diff.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
  _, source, contracts, inner, keys, outputs = diff_files
  proof = diff_proof(source, contracts, inner, keys, outputs)
  keywords = "argv: argv, library_options: library_options"
  site = 'public_send("run_#{format}", diff)'
  [
    [source.sub(keywords, "library_options: library_options, argv: argv"), inner, true],
    [source.sub(keywords, "argv: argv"), inner, false],
    [source.sub(keywords, "argv: argv, argv: library_options"), inner, false],
    [source.sub(keywords, "argv: library_options, library_options: argv"), inner, false],
    [source.sub("Diff.new(stdout:", "RBS::CLI.new(stdout:"), inner, false],
    [source, inner.sub("RBS::Diff.new(", "Diff.new("), false],
    [source, inner.sub('["markdown", "diff"]', '["markdown", "diff", "other"]'), false],
    [source, inner.sub(site, "format = \"diff\"\n        #{site}"), false]
  ].each do |outer, nested, safe|
    abort "missing mutation" if outer == source && nested == inner
    proof << "example : checkRoute cli #{route(outer, nested, keys, outputs)} = #{safe} := by decide\n"
  end
  DirectShop.replay(proof, true)
  puts ARGV == ["--emit"] ? proof : "Checked both diff formats. Preserved keyword reordering. Refused seven changes to binding, owner or dispatch."
end
