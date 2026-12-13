# frozen_string_literal: true

# Compare the value or exception and the prefix of effects on each exit.
require_relative "../support/direct_shop"

SIGNATURE = <<~RBS.freeze #: String
  class Tea
    NAME: String
  end
  class Ticket
    @log: Array[Symbol]
    def left: () -> singleton(Tea)
    def right: () -> singleton(Tea)
    def pair: (String a, String b) -> String
    def run: () -> String
    def log: () -> Array[Symbol]
  end
RBS

#: (String body, String args, bool raises) -> String
def program(body, args, raises)
  <<~CODE
    class Tea
      NAME = "tea"
    end
    class Ticket
      def left
        @log << :left
        Tea
      end
      def right
        @log << :right
        #{raises ? "raise ArgumentError" : "Tea"}
      end
      def pair(a, b)
        #{body}
      end
      def run
        @log = []
        pair(#{args})
      end
      def log
        @log
      end
    end
  CODE
end

#: (String source) -> [String | singleton(ArgumentError), Array[Symbol]]
def observe(source)
  shop = Module.new
  shop.module_eval(source)
  ticket = shop::Ticket.new
  begin
    [ticket.run, ticket.log]
  rescue ArgumentError
    [ArgumentError, ticket.log]
  end
end

# Mutants are hand-written to test what a refused edit would have changed.
#: (String action, Array[untyped] before, Array[untyped] after, ?raises: bool, ?args: String) -> void
def verify(action, before, after, raises: false, args: "left::NAME, right::NAME")
  original = program(action == "inline" ? "a + a" : "a", args, raises)
  x, y = args.split(", ")
  call = "pair(#{args})"
  command, mutant = case action
  when "reorder"
    [%w[reorder Ticket#pair b,a], original.sub("pair(a, b)", "pair(b, a)").sub(call, "pair(#{y}, #{x})")]
  when "drop"
    [%w[drop Ticket#pair b], original.sub("pair(a, b)", "pair(a)").sub(call, "pair(#{x})")]
  when "inline"
    [%w[inline Ticket#pair], original.sub(call, "#{x} + #{x}")]
  end
  abort "unexpected #{action} observations" unless observe(original) == before && observe(mutant) == after

  Dir.mktmpdir("arguments") do |dir|
    %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
    ruby = File.join(dir, "lib/ticket.rb")
    rbs = File.join(dir, "sig/ticket.rbs")
    File.write(ruby, original)
    File.write(rbs, SIGNATURE)
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
    out = StringIO.new
    status = Tydy::CLI.new(out, $stderr).run([*command, "--write", "--root", dir, "--checker", "steep"])
    result = JSON.parse(out.string.lines.last).fetch("result")
    if before == after
      abort out.string unless status.zero? && result.values_at("verdict", "proof") == %w[written checked]
      abort "unexpected rewrite" unless File.read(ruby) == mutant && File.read(rbs) != SIGNATURE
    else
      abort out.string unless status == 1 && result["verdict"] == "refused"
      abort "refusal edited files" unless File.read(ruby) == original && File.read(rbs) == SIGNATURE
    end
  end
end

verify("reorder", ["tea", %i[left right]], ["tea", %i[right left]])
verify("reorder", [ArgumentError, %i[left right]], [ArgumentError, [:right]], raises: true)
verify("drop", [ArgumentError, %i[left right]], ["tea", [:left]], raises: true)
verify("inline", ["teatea", %i[left right]], ["teatea", %i[left left]])
verify("reorder", [ArgumentError, [:right]], [ArgumentError, [:right]], args: 'right::NAME, "Jam"', raises: true)
verify("drop", ["tea", [:left]], ["tea", [:left]], args: "left::NAME, Tea::NAME")
puts "Refused four changes in evaluation order or count. Preserved two controls, including a raising argument."
