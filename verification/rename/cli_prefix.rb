# frozen_string_literal: true

# Private experiment for selector_roundtrip.rb. Only the pinned original
# and exact internally generated edit can run. The verifier never calls it.
require_relative "direct_shop"

module CliPrefix
  module_function

  CHILD = <<~'PROBE'
    require "digest"
    require "tmpdir"
    require "rbs"
    require "rbs/cli"

    version, setup = ARGV
    bytes = STDIN.binmode.read
    expected = {
      "original" => "5db1fc44e1b33f4b3d8768769f68d0c3a73f67c6239e50fa2f1d03218e335824",
      "extracted" => "22548f92235192895661027b4f8161cced188e609997ea82ad24022e84df6c3b"
    }
    abort "unexpected test fixture" unless Digest::SHA256.hexdigest(bytes) == expected.fetch(version)
    Dir.mktmpdir("driver") do |dir|
      path = File.join(dir, "diff.rb")
      File.binwrite(path, bytes)
      abort "unexpected autoload" unless RBS::CLI.autoload?(:Diff, false) == "rbs/cli/diff"
      RBS::CLI.send(:remove_const, :Diff)
      load path
    end

    module SwitchPrefix
      def start_with?(*args)
        if self == "Foo" && args == ["::"]
          old = RBS.send(:remove_const, :Diff)
          RBS.const_set(:Diff, Class.new(old))
        end
        super
      end
    end

    driver = RBS::CLI::Diff.new
    options = RBS::CLI::LibraryOptions.new
    text = String.new("Foo")
    case setup
    when "singleton" then text.singleton_class.prepend(SwitchPrefix)
    when "prepended" then String.prepend(SwitchPrefix)
    when "ordinary" then nil
    else abort "unknown probe"
    end
    original = RBS::Diff
    parsed = name = owner = stable = nil
    trace = TracePoint.new(:call, :c_call, :return) do |tp|
      if tp.event == :call && tp.self.equal?(RBS::TypeName) && tp.method_id == :parse
        abort "unexpected parse" if parsed || !RBS::Diff.equal?(original)
        parsed = tp.binding.local_variable_get(:string)
        abort "unexpected value" unless parsed.instance_of?(String) && parsed == text
      elsif parsed && tp.self.equal?(parsed) && tp.method_id == :start_with? && tp.event != :return
        owner ||= { SwitchPrefix => "hook", String => "string" }.fetch(tp.defined_class)
      elsif tp.event == :return && tp.defined_class == RBS::TypeName && tp.method_id == :absolute!
        name = tp.return_value
        stable = RBS::Diff.equal?(original)
      elsif tp.event == :call && tp.defined_class == original && tp.method_id == :initialize
        abort "wrong argument" unless name && name.equal?(tp.binding.local_variable_get(:type_name))
        abort "unexpected receiver" unless [original, RBS::Diff].include?(tp.self.class)
        throw :sample, [!parsed.equal?(text), owner, name.to_s, stable, tp.self.class.equal?(original)]
      end
    end
    sample = catch(:sample) do
      trace.enable { driver.run(argv: ["--format", "diff", "--type-name", text], library_options: options) }
      abort "missing constructor"
    end
    puts JSON.generate(sample)
  PROBE

  def sample(code, version, setup)
    out, err, status = Open3.capture3(RbConfig.ruby, "-e", CHILD, version, setup, stdin_data: code)
    abort err unless status.success?
    copied, owner, name, stable, original = JSON.parse(out)
    abort "unexpected driver observation" unless [copied, stable, original].all? { [true, false].include?(_1) } &&
                                                  %w[hook string].include?(owner) && name == "::Foo"
    "⟨#{copied}, .#{owner}, #{name.dump}, #{stable}, #{original}⟩"
  end

  def replay(before, after)
    proof = +"import CliPrefix\nopen CliPrefix\n"
    %w[ordinary singleton prepended].each do |setup|
      a = sample(before, "original", setup)
      b = sample(after, "extracted", setup)
      proof << <<~LEAN
        namespace #{setup.capitalize}
        def direct : Sample := #{a}
        def extracted : Sample := #{b}
        theorem consistent : check .#{setup} direct extracted = true := by decide
        example : direct.copied = true ∧ direct.stable = #{setup != "prepended"} := by decide
        example : check .#{setup} direct { extracted with originalReceiver := !extracted.originalReceiver } = false := by decide
        end #{setup.capitalize}
      LEAN
    end
    proof << <<~LEAN
      example : Singleton.direct.owner = .string ∧ first .singleton false = .hook := by decide
      example : check .prepended Ordinary.direct Prepended.extracted = false := by decide
      theorem changed : Prepended.direct.name = Prepended.extracted.name ∧
          Prepended.direct.originalReceiver ≠ Prepended.extracted.originalReceiver := by decide

      -- A model matching this successful run fails the universal constructor test.
      open Receiver CliConstructor
      theorem counterexample {V S E : Type}
          (m : Model V S E) (env : String → V) (s t : S) (lookup : S → V)
          (pureRead : PureLookup m lookup) (value : V)
          (success : eval m env s compute = (.ok value, t))
          (matchesRun : lookup s = lookup t ↔ Prepended.direct.stable = true) :
          ¬ ∀ ctor, observe m env s ctor .direct =
            observe m env s ctor (.saved "absolute_name" "absolute_name") := by
        rw [criterion_iff _ _ _ Prepended.consistent m env s t lookup pureRead value success matchesRun]
        exact changed.2
    LEAN
    DirectShop.replay(proof, true)
    proof
  end
end
