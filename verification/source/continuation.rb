# frozen_string_literal: true

# Replay the byte range returned by RBS on the real input, including
# comment markers absent from the payload seen by the parser.
require_relative "../signatures/inline_bound"

module Continuation
  module_function

  CASES = [
    ["#: [X <\n    #   tea] () -> X?", "[X < tea] () -> X?"],
    ["# @rbs return: Array[\n    #\n    #   tea]?", "() -> Array[tea]?"],
    ["#: () -> {\r\n    #   tag: \"🍵\", tea: tea}?", '() -> {tag: "🍵", tea: tea}?']
  ].freeze

  def selected(method)
    return method.type_params.first.upper_bound_type if method.type_params.one?
    in_return(method.type.return_type)
  end

  def in_return(optional)
    type = optional.type
    type.is_a?(RBS::Types::Record) ? type.fields.fetch(:tea) : type.args.fetch(0)
  end

  def observe(dir, original)
    type = InlineBound.method_type(InlineBound.regenerated(dir, original))
    selected(type).name.to_s
  end

  def experiment(dir, annotation, method_type, i)
    %w[lib sig].each { dir.join(_1).mkdir }
    dir.join("Steepfile").write("target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
    code = "# rbs_inline: enabled\nmodule Lib\n  class Kept\n    #{annotation}\n    def value = nil\n  end\nend\n"
    sig = "type tea = Integer\nmodule Lib\n  type tea = String\n  class Kept\n    def value: #{method_type}\n  end\nend\n"
    path = "lib/items.rb"
    dir.join(path).write(code)
    dir.join("sig/items.rbs").write(sig)
    raise unless observe(dir, true) == "::Lib::tea"
    loc, group = Tydy::Source.new(dir.to_s, [path]).comment_groups(path).last
    payload = group.delete_prefix("#: ").delete_prefix("# @rbs return: ")
    base = loc.start_offset + group.bytesize - payload.bytesize
    reference = if payload.include?("->")
                  selected(RBS::Parser.parse_method_type(payload, require_eof: true))
                else
                  in_return(RBS::Parser.parse_type(payload, require_eof: true))
                end
    token = reference.location
    pos = token.start_pos
    raise unless token.source == "tea" && payload[pos, 3] == "tea"
    chunks = code.byteslice(base..).to_s[0, pos].split("#", -1)
    raise unless chunks.size >= 2 && chunks.join(" ") == payload[0, pos]
    out = StringIO.new
    status = Tydy::CLI.new(out, $stderr).run(%W[inline-type Lib::tea --write --root #{dir}])
    raise out.string unless status.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
    result = dir.join(path).read
    raise unless result == code.sub(/tea(?!:)/, "(::String)") && observe(dir, false) == "::String"
    dir.join(path).write(code)
    raise unless observe(dir, false) == "::tea"
    first = code.byteslice(0, base)
    tail = code[(first.length + pos + 3)..]
    <<~LEAN
      namespace Case#{i}
      def base := #{first.to_json}
      def pieces := #{chunks[0...-1].to_json}
      def last := #{chunks.last.to_json}
      def rest := #{tail.to_json}
      def projection := #{payload[(pos + 3)..].to_json}
      def code := #{payload.to_json}
      def input := #{code.to_json}
      def output := #{result.to_json}
      example : replace (bytes input) (#{base} + offset code #{pos})
          (#{base} + offset code #{pos} + 3) "(::String)" = bytes output := by
        have original : input = base ++ join "#" pieces last ++ "tea" ++ rest := by decide +kernel
        have edited : output = base ++ join "#" pieces last ++ "(::String)" ++ rest := by decide +kernel
        have parsed : code = join " " pieces last ++ "tea" ++ projection := by decide +kernel
        rw [original, edited, parsed]
        exact splice_alias base pieces last "tea" rest projection "(::String)"
      end Case#{i}
    LEAN
  end

  def run
    proof = +"import Continuation\nopen Continuation SignatureBytes\n"
    CASES.each_with_index do |args, i|
      proof << Dir.mktmpdir { |d| experiment(Pathname(d), *args, i) }
    end
    DirectShop.replay(proof, true)
    proof
  end
end

abort "usage: continuation.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
proof = Continuation.run
puts ARGV.empty? ? "Checked three multiline edits and their regenerated signatures." : proof
