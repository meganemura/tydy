# frozen_string_literal: true

# Observe the evaluation of the parent independently of its string constant.
require_relative "../support/direct_shop"

SIGNATURE = <<~RBS.freeze #: String
  class Product
    VALUE: String
  end
  class Label
    @events: Array[Symbol]
    def provider: () -> singleton(Product)
    def value: () -> String
    def create: () -> Array[Symbol]
  end
RBS

#: (String body) -> String
def program(body)
  <<~CODE
    class Product
      VALUE = "Tea"
    end
    class Label
      def provider
        @events << :provider
        Product
      end
      def value
        @events << :value
        "Jam"
      end
      def create
        @events = []
        #{body}
        @events
      end
    end
  CODE
end

#: (String source) -> Array[Symbol]
def observe(source)
  shop = Module.new
  shop.module_eval(source)
  shop::Label.new.create
end

#: (String before, String after, Array[Symbol] trace, Array[Symbol] changed, ?extract: bool) -> void
def verify(before, after, trace, changed, extract: false)
  original = program(before)
  proposed = program(after)
  abort "unexpected trace" unless observe(original) == trace && observe(proposed) == changed
  Dir.mktmpdir("parent") do |dir|
    %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
    ruby = File.join(dir, "lib/label.rb")
    rbs = File.join(dir, "sig/label.rbs")
    File.write(ruby, original)
    File.write(rbs, SIGNATURE)
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
    line = original.lines.index { _1.strip == before.lines.first.strip } + 1
    at = "lib/label.rb:#{line}"
    command = extract ? ["extract-local", at, "value", "text"] : ["inline-local", at]
    out = StringIO.new
    status = Tydy::CLI.new(out, $stderr).run([*command, "--write", "--root", dir, "--checker", "steep"])
    result = JSON.parse(out.string.lines.last).fetch("result")
    abort "signature changed" unless File.read(rbs) == SIGNATURE
    if trace == changed
      abort out.string unless status.zero? && result.values_at("verdict", "proof") == %w[written checked]
      abort "unexpected rewrite" unless File.read(ruby) == proposed
    else
      abort out.string unless status == 1 && result.values_at("verdict", "edits") == ["refused", 0]
      abort "refusal changed source" unless File.read(ruby) == original
    end
  end
end

%w[provider::VALUE Product::VALUE].each do |path|
  events = path.start_with?("provider") ? [:provider] : []
  verify("text = #{path}\n    text + text", "#{path} + #{path}", events, events * 2)
  assigned = "text = value\n    #{path} + text"
  moved = "#{path} + value"
  verify(assigned, moved, [:value] + events, events + [:value])
  verify(moved, assigned, events + [:value], [:value] + events, extract: true)
end
verify("text = provider::VALUE\n    text.upcase", "provider::VALUE.upcase", [:provider], [:provider])
puts "Refused duplication and both reorderings. Preserved three static paths and an immediate receiver."
