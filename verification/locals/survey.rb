# frozen_string_literal: true

# Count syntax candidates independently of the planner and its Steep environment.
require_relative "check_split"

#: () { () -> untyped } -> String
def reason
  yield
  "supported"
rescue SplitSource::Unsupported => error
  error.message
end

# A syntactic lead only. Blocks, repeated reads and evaluation order still need checks.
#: (Array[Prism::Node] statements) -> bool
def first_receiver?(statements)
  write, receiver = statements
  return false unless statements.size == 2 && write.is_a?(Prism::LocalVariableWriteNode)
  receiver = receiver.receiver while receiver.is_a?(Prism::CallNode)
  receiver.is_a?(Prism::LocalVariableReadNode) && receiver.name == write.name
end

#: (String dir, String signatures) -> Array[Hash[Symbol, untyped]]
def survey(dir, signatures)
  files = Dir["#{dir}/**/*.rb"].sort
  counts = { files: files.size, methods: 0, with_writes: 0, repeated: 0, names: 0, first_receiver: 0, supported_bodies: 0 }
  candidates = []
  files.each do |path|
    parsed = Prism.parse_file(path)
    abort "syntax error: #{path}" unless parsed.success?
    queue = [[parsed.value, nil]]
    until queue.empty?
      node, owner = queue.pop
      if node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
        owner = [owner, node.constant_path.slice].compact.join("::")
      end
      node.compact_child_nodes.reverse_each { queue << [_1, owner] }
      next unless node.is_a?(Prism::DefNode)
      counts[:methods] += 1
      next unless node.body.is_a?(Prism::StatementsNode)
      writes = node.body.body.grep(Prism::LocalVariableWriteNode)
      next if writes.empty?
      counts[:with_writes] += 1
      repeated = writes.map(&:name).tally.select { |_, n| n > 1 }.keys
      counts[:repeated] += 1 unless repeated.empty?
      counts[:names] += repeated.size
      receiver = first_receiver?(node.body.body)
      counts[:first_receiver] += 1 if receiver
      body = reason { SplitSource.program(node.body) }
      counts[:supported_bodies] += 1 if body == "supported"
      next if !receiver && repeated.empty? && body != "supported"

      # Report a body limitation even when the outer file already fails.
      target = "#{owner}##{node.name}"
      evidence = reason do
        ruby = CheckSplit.read(path, "Ruby")
        method, = CheckSplit.definition(ruby, owner, node.name.to_s)
        raise SplitSource::Unsupported, "different definition" unless method.location.start_offset == node.location.start_offset
        rbs = path.sub(dir, signatures).sub(/\.rb\z/, ".rbs")
        CheckSplit.signature(CheckSplit.read(rbs, "RBS"), owner, node.name.to_s, method.parameters.requireds.first.name)
      end
      candidates << { path: path, line: node.location.start_line, target: target,
                      repeated: repeated, first_receiver: receiver, body: body, evidence: evidence }
    end
  end
  puts JSON.generate(root: dir, **counts)
  candidates.each { puts JSON.generate(_1) }
  candidates
end

Dir.chdir(File.expand_path("../..", __dir__)) do
  survey("lib", "sig/generated")
  shop = survey("test/fixtures/shop/lib", "test/fixtures/shop/sig")
  catalog = shop.find { _1[:target] == "ProductCode#describe" }
  abort "lost catalog coverage" unless catalog && catalog[:repeated] == [:parts] && catalog[:evidence] == "supported"
end
