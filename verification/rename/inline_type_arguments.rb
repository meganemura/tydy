# frozen_string_literal: true

require_relative "type_applications"

module InlineTypeArguments
  module_function

  CASES = {
    detached: ["    saved = pick()\n    saved # $ String", "    pick() # $ String", false],
    multiline: ["    saved = \"tea\n\"\n    use(saved) # $ String", "    use(\"tea\n\") # $ String", false],
    outer: ["    saved = pick()\n    use(saved) # $ String", "    use(pick()) # $ String", true],
    literal: ["    saved = :tea\n    saved # $ String", "    :tea # $ String", true]
  }.freeze

  SIGNATURE = <<~RBS
    class Tray
      @events: Array[Symbol]
      def initialize: () -> void
      attr_reader events: Array[Symbol]
      def pick: [T] () -> Symbol
      def use: [T] (untyped) -> untyped
      def value: () -> untyped
    end
  RBS

  def source(body)
    <<~RUBY
      class Tray
        attr_reader :events
        def initialize
          @events = []
        end
        def pick
          @events << :pick
          :tea
        end
        def use(value)
          @events << :use
          value
        end
        def value
      #{body}
        end
      end
    RUBY
  end

  def run(text)
    scope = Module.new
    scope.module_eval(text)
    tray = scope.const_get(:Tray).new
    [tray.value, tray.events]
  end

  def experiment(body, changed, accepted)
    old = source(body)
    candidate = source(changed)
    Dir.mktmpdir("tydy-inline-type-argument") do |tmp|
      dir = Pathname(tmp)
      %w[lib sig].each { dir.join(_1).mkdir }
      dir.join("Steepfile").write("target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
      ruby = dir.join("lib/items.rb")
      ruby.write(old)
      dir.join("sig/items.rbs").write(SIGNATURE)
      before = TypeApplications.observe_all(dir)
      line = old.lines.index { _1.include?("saved =") } + 1
      out = StringIO.new
      code = Tydy::CLI.new(out, $stderr).run(%W[inline-local lib/items.rb:#{line} --root #{tmp} --checker steep --write])
      if accepted
        raise out.string unless code.zero? && ruby.read == candidate
      else
        rows = out.string.lines.map { JSON.parse(_1) }
        raise out.string unless code == 1 && ruby.read == old &&
          rows.any? { _1.dig("blocker", "reason") == "inlining could change where explicit type arguments attach" }
        ruby.write(candidate)
      end
      after = TypeApplications.observe_all(dir)
      raise [before, after].inspect unless (before == after) == accepted
      raise "changed CRuby return or effects" unless run(old) == run(candidate)
      [before, after]
    end
  end

  def args(applications)
    return "[]" if applications.empty?
    raise applications.inspect unless applications == [["::String"]]
    '[⟨[], "::String"⟩]'
  end

  def proof
    proof = +"import TypeArguments\nopen TypeArguments\n"
    CASES.each do |name, (body, changed, accepted)|
      before, after = experiment(body, changed, accepted)
      proof << <<~LEAN
        namespace #{name.to_s.capitalize}
        def before : List Arg := #{args(before)}
        def after : List Arg := #{args(after)}
        example : check "unused" "unused" before after = #{accepted} := by decide
        end #{name.to_s.capitalize}
      LEAN
    end
    proof
  end
end

DirectShop.replay(InlineTypeArguments.proof, true)
puts "Checked four local inlining layouts and refused introducing or detaching a type argument."
