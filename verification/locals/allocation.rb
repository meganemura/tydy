# frozen_string_literal: true

# Contrast one mutable literal allocation with re-evaluating the literal at every read.
require_relative "../support/direct_shop"

#: (String source) -> untyped
def observe(source)
  shop = Module.new
  shop.module_eval(source)
  value = shop::Label.new.create
  value.is_a?(Array) ? value.first.equal?(value.last) : value
end

#: (String body, String type, untyped original, untyped expanded, ?String header) -> void
def check_literal(body, type, original, expanded, header = "")
  source = header + <<~CODE
    class Label
      def create
        text = "Tea"
        #{body}
      end
    end
  CODE
  signature = "class Label\n  def create: () -> #{type}\nend\n"
  duplicated = source.sub("    text = \"Tea\"\n", "").gsub(/\btext\b/, '"Tea"')
  command = ["inline-local", "lib/label.rb:#{3 + header.lines.size}"]
  verify(command, source, duplicated, signature, signature, original, expanded, "text")
end

#: (String body, String type, untyped original, untyped expanded, ?frozen: bool) -> void
def check_argument(body, type, original, expanded, frozen: false)
  source = <<~CODE
    # frozen_string_literal: #{frozen}
    class Label
      def pair(text)
        #{body}
      end
      def create
        pair("Tea")
      end
    end
  CODE
  signature = "class Label\n  def pair: (String) -> #{type}\n  def create: () -> #{type}\nend\n"
  duplicated = source.sub("  def pair(text)\n    #{body}\n  end\n", "")
                     .sub('pair("Tea")', body.gsub(/\btext\b/, '"Tea"'))
  updated = signature.lines.reject { _1.include?("def pair:") }.join
  verify(["inline", "Label#pair"], source, duplicated, signature, updated, original, expanded, "argument 1")
end

#: (Array[String] command, String source, String duplicated, String signature, String updated, untyped original, untyped expanded, String name) -> void
def verify(command, source, duplicated, signature, updated, original, expanded, name)
  abort "unexpected original result" unless observe(source) == original
  abort "unexpected inline result" unless observe(duplicated) == expanded

  Dir.mktmpdir("label") do |dir|
    %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
    ruby = File.join(dir, "lib/label.rb")
    rbs = File.join(dir, "sig/label.rbs")
    File.write(ruby, source)
    File.write(rbs, signature)
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
    out = StringIO.new
    args = [*command, "--write", "--root", dir, "--checker", "steep"]
    status = Tydy::CLI.new(out, $stderr).run(args)
    rows = out.string.lines.map { JSON.parse(_1) }
    result = rows.last.fetch("result")
    abort "unexpected RBS" unless File.read(rbs) == (original == expanded ? updated : signature)
    if original == expanded
      abort out.string unless status.zero? && result.values_at("verdict", "proof") == %w[written checked]
      abort "incorrect rewrite" unless File.read(ruby) == duplicated && observe(File.read(ruby)) == original
    else
      reason = "inlining #{name} may create a different string at each read"
      abort out.string unless status == 1 && result["verdict"] == "refused" &&
                              rows.any? { _1.dig("blocker", "reason") == reason }
      abort "refused edit changed source" unless File.read(ruby) == source
    end
  end
end

check_literal("text << \"!\"\n    text", "String", "Tea!", "Tea")
check_literal("text.equal?(text)", "bool", true, false, "# frozen_string_literal: false\n")
check_literal("[1, 2].map { text }", "Array[String]", true, false)
check_literal("text.upcase", "String", "TEA", "TEA")
check_literal("text.equal?(text)", "bool", true, true, "# frozen_string_literal: true\n")
puts "Refused three changed string allocations. Preserved the immediate and frozen controls."

check_argument("text.equal?(text)", "bool", true, false)
check_argument('(text << "!") + text', "String", "Tea!Tea!", "Tea!Tea")
check_argument("Array.new(2) { text }.uniq(&:object_id).length", "Integer", 1, 2)
check_argument("text.upcase", "String", "TEA", "TEA")
check_argument("text.equal?(text)", "bool", true, true, frozen: true)
puts "Refused three argument expansions. Preserved the single use and frozen argument."
