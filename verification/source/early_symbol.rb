# frozen_string_literal: true

# Check two actual RBS validation calls. Fixed collaborators observe
# argument order up to entry to validate_type_params.
require_relative "../support/direct_shop"

module EarlySymbol
  module_function

  PATH = "lib/rbs/cli/validate.rb"
  SIG = "sig/cli/validate.rbs"

  def files
    root = Pathname(Gem.loaded_specs.fetch("rbs").full_gem_path)
    source = root.join(PATH).binread
    sig = root.join(SIG).binread
    abort "unexpected validator" unless Digest::SHA256.hexdigest(source) ==
      "ea8268cd340484c4807e19b662c357a6396af8212f5594da6b99ff5a867d781e"
    abort "unexpected signature" unless Digest::SHA256.hexdigest(sig) ==
      "2c118b3a7b51bd40a73fd871432961474241ef842073d17f2b3aff44dfad1a62"
    [source, sig]
  end

  def edit(root, *args)
    io = StringIO.new
    status = Tydy::CLI.new(io, $stderr).run([*args, "--root", root.to_s, "--checker", "steep", "--write"])
    result = JSON.parse(io.string.lines.last).fetch("result")
    abort io.string unless status.zero? && result.values_at("verdict", "proof") == %w[written checked]
  end

  def round_trip(source, sig, line)
    Dir.mktmpdir("validator") do |dir|
      root = Pathname(dir)
      ruby = root.join(PATH)
      signature = root.join(SIG)
      [ruby, signature].each { _1.dirname.mkpath }
      ruby.binwrite(source)
      signature.binwrite(sig)
      root.join("Steepfile").write("target :lib do\n  library 'rbs', 'logger', 'prism'\n  check 'lib'\nend\n")
      edit(root, "extract-local", "#{PATH}:#{line}", ":type_params", "component")
      changed = ruby.binread
      expected = source.lines
      expected[line - 1] = expected.fetch(line - 1).sub(":type_params", "component")
      expected.insert(line - 4, "          component = :type_params\n")
      abort "unexpected extraction" unless changed == expected.join && signature.binread == sig
      edit(root, "inline-local", "#{PATH}:#{line - 3}")
      abort "failed round trip" unless ruby.binread == source && signature.binread == sig
      changed
    end
  end

  def proof(code, line, insertion: line - 3, literal: ":type_params")
    tree = Prism.parse(code)
    assignment = tree.value.breadth_first_search do |node|
      node.is_a?(Prism::LocalVariableWriteNode) && node.location.start_line == insertion
    end
    call = tree.value.breadth_first_search do |node|
      node.is_a?(Prism::CallNode) && node.location.start_line == line + 1 && node.name == :aref
    end
    read = call.arguments.arguments.first
    unless tree.success? && assignment.value.is_a?(Prism::SymbolNode) && assignment.value.slice == literal &&
           call.safe_navigation? && call.arguments.arguments.one? && read.is_a?(Prism::LocalVariableReadNode) &&
           read.name == assignment.name
      abort "unexpected symbol binding"
    end
    <<~LEAN
      namespace Site#{line}
      def locals : BlockLocal.Binding := ⟨#{assignment.depth}, #{read.depth}⟩
      theorem binding : BlockLocal.check locals = true := by decide
      theorem unchanged {V R S E B A : Type} (env : Nat → V) (symbol : V) (s : S)
          (earlier : S → Result S E (Option R)) (send : R → V → S → Result S E (Option B))
          (finish : Option B → S → Result S E A) :
          let saved := BlockLocal.store locals env symbol
          (∀ k, saved (k + 1) = env (k + 1)) ∧
          step (receiverFirst s (literal symbol) send earlier) finish =
          step (argumentFirst s (literal (saved locals.readDepth)) send earlier) finish :=
        preserves locals binding env symbol s earlier send finish
      end Site#{line}
    LEAN
  end

  def driver(code)
    mod = Module.new
    mod.module_eval(code)
    mod::RBS.const_set(:BaseError, RBS::BaseError)
    mod::RBS.define_singleton_method(:logger) { RBS.logger }
    mod::RBS::CLI::Validate
  end

  def observe(klass, method, mode)
    trace = []
    params = []
    name = RBS::TypeName.parse("::Shop")
    token = Object.new
    location = Object.new
    location.define_singleton_method(:aref) do |key|
      trace << :aref
      abort "changed location key" unless key.equal?(:type_params)
      raise ArgumentError if mode == :aref
      token unless mode == :absent
    end
    decl = Object.new
    decl.define_singleton_method(:type_params) do
      trace << :params
      raise ArgumentError if mode == :params
      params
    end
    decl.define_singleton_method(:location) do
      trace << :location
      raise ArgumentError if mode == :location
      location unless mode == :nil
    end
    entry = Object.new
    entry.define_singleton_method(:decl) { trace << :decl; decl }
    env = Object.new
    env.define_singleton_method(:interface_decls) { { name => entry } }
    env.define_singleton_method(:type_alias_decls) { { name => entry } }
    builder = Object.new
    builder.define_singleton_method(:build_interface) { |_| builder }
    builder.define_singleton_method(:each_type) {}
    builder.define_singleton_method(:expand_alias1) { |_| nil }
    validator = Object.new
    validator.define_singleton_method(:validate_type_alias) { |entry:| nil }
    validator.define_singleton_method(:validate_type) { |_, context:| nil }
    validator.define_singleton_method(:validate_type_params) do |actual, type_name:, location:|
      trace << :validate
      expected = mode == :present ? token : nil
      abort "changed argument" unless params.equal?(actual) && name.equal?(type_name) && expected.equal?(location)
      throw :reached, :returned
    end
    instance = klass.allocate
    instance.instance_variable_set(:@env, env)
    instance.instance_variable_set(:@builder, builder)
    instance.instance_variable_set(:@validator, validator)
    result = catch(:reached) { instance.send(method) }
    [result, trace]
  rescue ArgumentError
    [:raised, trace]
  end

  def run
    source, sig = files
    original = driver(source)
    evidence = +"import EarlySymbol\nopen Receiver SafeNavigation EarlySymbol\n"
    { 238 => :validate_interface, 299 => :validate_type_alias }.each do |line, method|
      changed = round_trip(source, sig, line)
      evidence << proof(changed, line)
      edited = driver(changed)
      {
        present: [:returned, %i[decl params decl location aref validate]],
        absent: [:returned, %i[decl params decl location aref validate]],
        nil: [:returned, %i[decl params decl location validate]],
        params: [:raised, %i[decl params]],
        location: [:raised, %i[decl params decl location]],
        aref: [:raised, %i[decl params decl location aref]]
      }.each do |mode, expected|
        [original, edited].each do |klass|
          actual = observe(klass, method, mode)
          abort "unexpected #{method} #{mode} trace: #{actual}" unless actual == expected
        end
      end
    end
    DirectShop.replay(evidence, true)
    evidence
  end
end

if $PROGRAM_NAME == __FILE__
  abort "usage: early_symbol.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
  proof = EarlySymbol.run
  puts ARGV.empty? ? "Restored two RBS validation calls. Compared twelve pairs of argument identities, traces and exceptions." : proof
end
