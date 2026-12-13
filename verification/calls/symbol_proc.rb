# frozen_string_literal: true

require_relative "../support/direct_shop"

module SymbolProcReplay
  module_function

  SOURCE = <<~RUBY
    class Ticket
      def initialize(label, events)
        @label = label
        @events = events
      end

      def measure(suffix = "")
        @events << [@label, suffix]
        raise "burned" if @label == "burned"
        @label + suffix
      end
    end

    class Tray
      def labels(tickets)
        tickets.map(&:measure)
      end
    end
  RUBY

  SIGNATURE = <<~RBS
    class Ticket
      @label: String
      @events: Array[[String, String]]
      def initialize: (String, Array[[String, String]]) -> void
      def measure: (?String) -> String
    end

    class Tray
      def labels: (Array[Ticket]) -> Array[String]
    end
  RBS

  def rewrite
    line = SOURCE.lines.index { _1.include?("tickets.map") } + 1
    Dir.mktmpdir("tydy-symbol-proc") do |dir|
      %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
      path = File.join(dir, "lib/items.rb")
      File.write(path, SOURCE)
      File.write(File.join(dir, "sig/items.rbs"), SIGNATURE)
      FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
      out = StringIO.new
      status = Tydy::CLI.new(out, $stderr).run(%W[block lib/items.rb:#{line} measure --root #{dir} --checker steep --write])
      raise out.string unless status.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
      after = File.read(path)
      raise "unexpected block edit" unless after == SOURCE.sub("map(&:measure)", "map { _1.measure }")
      after
    end
  end

  def observe(source, labels)
    scope = Module.new
    scope.module_eval(source)
    trace = []
    tickets = labels.map { scope.const_get(:Ticket).new(_1, trace) }
    result = begin
      scope.const_get(:Tray).new.labels(tickets)
    rescue RuntimeError => error
      raise unless error.message == "burned"
      :burned
    end
    [result, trace]
  end

  def extra_argument
    scope = Module.new
    scope.module_eval(SOURCE)
    [[:measure.to_proc, ["tea!", [["tea", "!"]]]],
     [proc { _1.measure }, ["tea", [["tea", ""]]]]].each do |call, expected|
      trace = []
      target = scope.const_get(:Ticket).new("tea", trace)
      actual = [call.call(target, "!"), trace]
      raise actual.inspect unless actual == expected
    end
  end

  def protected_control
    source = <<~RUBY
      class Ticket
        protected def measure = :protected
        public
        def labels = [self].map(&:measure)
      end
    RUBY
    signature = <<~RBS
      class Ticket
        def measure: () -> Symbol
        def labels: () -> Array[Symbol]
      end
    RBS
    verify_protected(source, signature)
  end

  def protected_alias_control
    source = <<~RUBY
      class Ticket
        protected def source = :protected
        public
        alias earlier source
        alias_method :measure, "earlier"
        public :source
        def labels = [self].map(&:measure)
      end
    RUBY
    signature = <<~RBS
      class Ticket
        def source: () -> Symbol
        alias earlier source
        alias measure earlier
        def labels: () -> Array[Symbol]
      end
    RBS
    verify_protected(source, signature) do |klass|
      raise "source should be public" unless klass.public_method_defined?(:source)
      raise "the alias should still be protected" unless klass.protected_method_defined?(:measure)
    end
  end

  def verify_protected(source, signature)
    original = Module.new
    original.module_eval(source)
    yield original.const_get(:Ticket) if block_given?
    begin
      original.const_get(:Ticket).new.labels
      raise "symbol proc reached a protected method"
    rescue NoMethodError => error
      raise unless error.name == :measure
    end
    expanded = Module.new
    expanded.module_eval(source.sub("map(&:measure)", "map { _1.measure }"))
    raise "unexpected explicit protected call" unless expanded.const_get(:Ticket).new.labels == [:protected]

    Dir.mktmpdir("tydy-protected-symbol") do |dir|
      %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
      path = File.join(dir, "lib/items.rb")
      File.write(path, source)
      File.write(File.join(dir, "sig/items.rbs"), signature)
      FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
      out = StringIO.new
      line = source.lines.index { _1.include?("map") } + 1
      status = Tydy::CLI.new(out, $stderr).run(%W[block lib/items.rb:#{line} measure --root #{dir} --checker steep --write])
      raise out.string unless status == 1 && JSON.parse(out.string.lines.last).dig("result", "verdict") == "refused"
      raise "refusal changed the file" unless File.read(path) == source
    end
  end

  def overridden_converter_control
    source = <<~RUBY
      class Symbol
        def to_proc = ->(*) { "overridden" }
      end

      class Basket
        def sizes(names)
          names.map(&:size)
        end
      end
    RUBY
    signature = <<~RBS
      class Basket
        def sizes: (Array[String]) -> Array[Integer]
      end
    RBS
    after = source.sub("map(&:size)", "map { _1.size }")
    [source, after].zip([["overridden"], [3]]).each do |code, expected|
      program = code + 'puts JSON.generate(Basket.new.sizes(["tea"]))'
      out, err, status = Open3.capture3(Gem.ruby, "-rjson", "-e", program)
      raise err unless status.success?
      raise out unless JSON.parse(out) == expected
    end
    Dir.mktmpdir("tydy-symbol-converter") do |dir|
      %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
      path = File.join(dir, "lib/items.rb")
      File.write(path, source)
      File.write(File.join(dir, "sig/items.rbs"), signature)
      FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
      out = StringIO.new
      status = Tydy::CLI.new(out, $stderr).run(%W[block lib/items.rb:7 size --root #{dir} --checker steep --write])
      rows = out.string.lines.map { JSON.parse(_1) }
      raise out.string unless status == 1 &&
        rows.any? { _1.dig("blocker", "reason") == "Symbol#to_proc may change at lib/items.rb:2" }
      raise "refusal changed the file" unless File.read(path) == source
    end
  end

  def lean(result, trace)
    outcome = result == :burned ? ".error \"burned\"" : ".ok #{result.to_json}"
    effects = trace.map { |label, suffix| "(#{label.to_json}, #{suffix.to_json})" }.join(", ")
    "(#{outcome}, [#{effects}])"
  end

  def proof
    after = rewrite
    extra_argument
    protected_control
    protected_alias_control
    overridden_converter_control
    examples = [[], ["tea", "🍵"], ["tea", "burned", "untouched"]].map do |labels|
      before_result, before_trace = observe(SOURCE, labels)
      after_result, after_trace = observe(after, labels)
      values = labels.map { [_1] }.to_json
      <<~LEAN
        example : run symbolic dispatch "missing" [] #{values} = #{lean(before_result, before_trace)} := by rfl
        example : run (expanded "nil") dispatch "missing" [] #{values} = #{lean(after_result, after_trace)} := by rfl
        example : run symbolic dispatch "missing" [] #{values} =
          run (expanded "nil") dispatch "missing" [] #{values} :=
          run_agrees "nil" dispatch "missing" #{values} (by decide) []
      LEAN
    end
    <<~LEAN + examples.join
      import SymbolProc
      open SymbolProc

      def dispatch (message : Send String) (trace : List (String × String)) :
          Receiver.Result (List (String × String)) String String :=
        let suffix := message.arguments.headD ""
        (if message.receiver = "burned" then .error "burned" else .ok (message.receiver ++ suffix),
          trace ++ [(message.receiver, suffix)])

      example : run symbolic dispatch "missing" [] [["tea", "!"]] = (.ok ["tea!"], [("tea", "!")]) := by rfl
      example : run (expanded "nil") dispatch "missing" [] [["tea", "!"]] = (.ok ["tea"], [("tea", "")]) := by rfl

      def publicDispatch (_ : Send String) (_ : Unit) : Receiver.Result Unit String String :=
        (.error "protected", ())
      def directDispatch (_ : Send String) (_ : Unit) : Receiver.Result Unit String String :=
        (.ok "protected", ())

      def wasPublic (name : String) := name != "source"
      def withEarlier := Receiver.bind wasPublic "earlier" (wasPublic "source")
      def withMeasure := Receiver.bind withEarlier "measure" (withEarlier "earlier")

      example : Receiver.bind withMeasure "source" true "source" = true := by decide
      example : Receiver.bind withMeasure "source" true "measure" = false :=
        alias_visibility_retained withEarlier "source" "measure" (by decide) true

      def overriddenConverter (_ : Send String) (_ : Unit) : Receiver.Result Unit String String :=
        (.ok "overridden", ())
      def explicitSize (message : Send String) (_ : Unit) : Receiver.Result Unit String String :=
        (.ok (toString message.receiver.length), ())

      theorem overriddenResult :
          run symbolic overriddenConverter "missing" () [["tea"]] = (.ok ["overridden"], ()) := rfl
      theorem explicitResult :
          run (expanded "nil") explicitSize "missing" () [["tea"]] = (.ok ["3"], ()) := rfl
      example : run symbolic overriddenConverter "missing" () [["tea"]] ≠
          run (expanded "nil") explicitSize "missing" () [["tea"]] := by
        rw [overriddenResult, explicitResult]
        simp

      example : symbolic ["self"] = expanded "nil" ["self"] := rfl
      example : run symbolic publicDispatch "missing" () [["self"]] ≠
          run (expanded "nil") directDispatch "missing" () [["self"]] := by intro h; cases h
    LEAN
  end
end

abort "usage: symbol_proc.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
proof = SymbolProcReplay.proof
DirectShop.replay(proof, true)
puts ARGV.empty? ? "Matched three CRuby return/effect traces and distinguished extra arguments, protected dispatch and a replaced symbol converter." : proof
