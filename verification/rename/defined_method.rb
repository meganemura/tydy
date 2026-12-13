# frozen_string_literal: true

# A normal call can survive a rename while defined? silently changes.
require_relative "../support/direct_shop"

#: (String source) -> [Array[String], String, String?, String]
def observe(source)
  shop = Module.new
  shop.module_eval(source)
  ticket = shop::Ticket.new
  sends = []
  hook = TracePoint.new(:call) { |e| sends << e.method_id.to_s if e.self.equal?(ticket) }
  result = hook.enable { ticket.run }
  abort "probe executed a method" unless sends == ["run"]
  sends.clear
  abort "ordinary call changed result" unless hook.enable { ticket.use } == "tea"
  methods = shop::Ticket.public_instance_methods(false).map(&:to_s).sort
  [methods, sends.fetch(1), result, Certificate.probes(source).fetch(0)]
end

#: (String query, String? before, String? after) -> String
def verify(query, before, after)
  code = <<~CODE
    class Ticket
      def pair(name)
        name
      end
      def use
        pair("tea")
      end
      def other(name)
        name
      end
      def run
        defined?(#{query}("tea"))
      end
    end
  CODE
  signature = <<~RBS
    class Ticket
      def pair: (String) -> String
      def use: () -> String
      def other: (String) -> String
      def run: () -> String?
    end
  RBS
  expanded = code.sub("def pair", "def title").sub('pair("tea")', 'title("tea")')
  Dir.mktmpdir("defined") do |dir|
    %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
    ruby = File.join(dir, "lib/ticket.rb")
    rbs = File.join(dir, "sig/ticket.rbs")
    File.write(ruby, code)
    File.write(rbs, signature)
    out = StringIO.new
    args = ["rename", "Ticket#pair", "title", "--write", "--root", dir, "--checker", "steep"]
    status = Tydy::CLI.new(out, $stderr).run(args)
    result = JSON.parse(out.string.lines.last).fetch("result")
    actual = File.read(ruby)
    safe = before == after
    if safe
      abort out.string unless status.zero? && result.values_at("verdict", "proof") == %w[written proven]
      abort "unexpected edits" unless actual == expanded && File.read(rbs) == signature.sub("def pair", "def title")
    else
      abort out.string unless status == 1 && result["verdict"] == "refused" && !result.key?("proof")
      abort "refusal edited files" unless actual == code && File.read(rbs) == signature
    end

    old, first, a, probe = observe(code)
    current, last, b, observed = observe(safe ? actual : expanded)
    abort "unexpected availability" unless [a, b, probe, observed] == [before, after, query, query]
    # Even the unsafe expansion satisfies the ordinary dispatch and edit
    # certificate. Replay availability as a separate observation.
    <<~LEAN
      namespace Probe_#{query}
      def c : Case := ⟨"pair", "title", ["Ticket"], #{Certificate.name(first)}, #{Certificate.name(last)},
        [⟨"Ticket", #{Certificate.names(old)}, #{Certificate.names(current)}⟩]⟩
      def query := #{Certificate.name(probe)}
      example : checkEdits c = true := by decide
      example : probesClear c.oldName c.newName [query] = #{safe} := by decide
      example : available Frame.before query c.chain = #{!a.nil?} := by decide
      example : available Frame.after query c.chain = #{!b.nil?} := by decide
      end Probe_#{query}
    LEAN
  end
end

proofs = [verify("pair", "method", nil), verify("title", nil, "method"),
          verify("other", "method", "method"), verify("missing", nil, nil)]
DirectShop.replay("import Rename\nopen Rename\n" + proofs.join, true)
puts "Refused two changed availability checks despite matching sends. Preserved two unrelated probes."
