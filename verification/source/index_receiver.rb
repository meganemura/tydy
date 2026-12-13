# frozen_string_literal: true

# Test the actual RBS cache receiver. Only the pinned original and its
# exact one-local rewrite can reach the independent CRuby probes.
require_relative "../support/direct_shop"

module IndexReceiver
  module_function

  FILE = "lib/rbs/resolver/type_name_resolver.rb"
  SIG = "sig/resolver/type_name_resolver.rbs"
  LOCAL = "saved_context_cache"

  def edit(dir, *args)
    io = StringIO.new
    status = Tydy::CLI.new(io, $stderr).run([*args, "--root", dir, "--checker", "steep", "--write"])
    result = JSON.parse(io.string.lines.last).fetch("result")
    abort io.string unless status.zero? && result.values_at("verdict", "proof") == %w[written checked]
  end

  def files
    root = Pathname(Gem.loaded_specs.fetch("rbs").full_gem_path)
    original = root.join(FILE).binread
    sig = root.join(SIG).binread
    abort "unexpected resolver" unless Digest::SHA256.hexdigest(original) ==
      "16d3db69542ca86754708d4fed2a6d0a714f4bbc147f397781f1e6965e7e5772"
    abort "unexpected signature" unless Digest::SHA256.hexdigest(sig) ==
      "b1eb28db23a5b57f298c429ac4c005191175b3e2a9f2ccd6c738662da9c19d14"
    Dir.mktmpdir("resolver") do |dir|
      ruby = Pathname(dir).join(FILE)
      rbs = Pathname(dir).join(SIG)
      [ruby, rbs].each { _1.dirname.mkpath }
      ruby.binwrite(original)
      rbs.binwrite(sig)
      File.write(File.join(dir, "Steepfile"), "target :lib do\n  library 'rbs'\n  check 'lib'\nend\n")
      edit(dir, "extract-local", "#{FILE}:33", "cache", LOCAL)
      changed = ruby.binread
      expected = original.sub("inner = cache[context]", "#{LOCAL} = cache\n        inner = #{LOCAL}[context]")
      abort "unexpected extraction" unless changed != original && changed == expected && rbs.binread == sig
      edit(dir, "inline-local", "#{FILE}:33")
      abort "failed round trip" unless ruby.binread == original && rbs.binread == sig
      [original, changed]
    end
  end

  def proof(changed)
    tree = Prism.parse(changed)
    methods = tree.value.breadth_first_search_all { _1.is_a?(Prism::DefNode) && _1.name == :try_cache }
    abort "unexpected method" unless tree.success? && methods.one?
    temp, target = methods.first.body.body
    index = target.value
    key = index.arguments.arguments.fetch(0)
    unless temp.is_a?(Prism::LocalVariableWriteNode) && temp.value.slice == "cache" &&
           target.is_a?(Prism::LocalVariableWriteNode) && index.is_a?(Prism::IndexOrWriteNode) &&
           index.receiver.is_a?(Prism::LocalVariableReadNode) && key.is_a?(Prism::LocalVariableReadNode) &&
           index.arguments.arguments.one? && index.value.slice == "{}"
      abort "unexpected indexed assignment"
    end
    assigned, used, key_name, local = [temp, index.receiver, key, target].map { Certificate.name(_1.name.to_s) }
    <<~LEAN
      import IndexReceiver
      open Receiver IndexReceiver
      def edit : Edit := ⟨#{assigned}, #{used}, #{key_name}, some #{local}⟩
      theorem receiver_checked : check edit = true := by decide
      theorem both_forms {V S E A : Type} (m : Model V S E) (truthy : V → Bool)
          (rhs receive : S → Result S E V) (env : Env V) (s : S)
          (next : Env V → V → S → Result S E A) (hidden : Hidden edit next) :
          direct m truthy rhs edit next receive env s = saved m truthy rhs edit next receive env s :=
        preserves m truthy rhs edit next receive env s receiver_checked hidden
      example : check { edit with used := "other" } = false := by decide
      example : check { edit with assigned := edit.key, used := edit.key } = false := by decide
    LEAN
  end

  def observe(klass, mode)
    events = []
    key = [nil, RBS::TypeName.parse("::Shop")]
    name = RBS::TypeName.parse("Tea")
    answer = RBS::TypeName.parse("::Tea")
    table = {}
    table[key] = { name => [answer, []] } if mode == :hit
    table.define_singleton_method(:[]) do |arg|
      abort "changed index" unless arg.equal?(key)
      events << :read
      raise ArgumentError if mode == :read
      super(arg)
    end
    table.define_singleton_method(:[]=) do |arg, value|
      abort "changed index" unless arg.equal?(key)
      events << :write
      raise ArgumentError if mode == :write
      super(arg, value)
      :ignored
    end
    resolver = klass.new(Set.new, {})
    resolver.define_singleton_method(:cache) do
      events << :receiver
      raise ArgumentError if mode == :receiver
      table
    end
    result = begin
      entry = resolver.send(:try_cache, name, key) do
        events << :yield
        raise ArgumentError if mode == :yield
        answer
      end
      abort "lost cached value" unless entry.first.equal?(answer) && table.fetch(key).fetch(name).equal?(entry)
      :matched
    rescue ArgumentError
      :raised
    end
    [events, result]
  end

  def run
    sources = files
    evidence = proof(sources.last)
    DirectShop.replay(evidence, true)
    classes = sources.map do |code|
      mod = Module.new
      mod.module_eval(code)
      mod::RBS::Resolver::TypeNameResolver
    end
    {
      hit: [%i[receiver read], :matched],
      miss: [%i[receiver read write yield], :matched],
      receiver: [%i[receiver], :raised],
      read: [%i[receiver read], :raised],
      write: [%i[receiver read write], :raised],
      yield: [%i[receiver read write yield], :raised]
    }.each do |mode, expected|
      abort "unexpected #{mode} trace" unless classes.all? { observe(_1, mode) == expected }
    end
    evidence
  end
end

abort "usage: index_receiver.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
proof = IndexReceiver.run
puts ARGV.empty? ? "Restored the RBS resolver. Matched a cache hit, miss and four exceptional traces." : proof
