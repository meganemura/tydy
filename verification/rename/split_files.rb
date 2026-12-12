# frozen_string_literal: true

# Exercise the disk verifier on a real split, an unrelated method and inert hostile inputs.
require_relative "check_split"
require_relative "split_fixture"

#: (String dir, String target, Array[String] files) -> Array[String]
def write_pair(dir, target, files)
  paths = %w[before.rb before.rbs after.rb after.rbs].zip(files).map do |label, contents|
    path = File.join(dir, label)
    File.binwrite(path, contents)
    path
  end
  [target, *paths]
end

#: (Array[String] args, Integer code) -> String
def cli(args, code)
  out, err, status = Open3.capture3(RbConfig.ruby, File.join(__dir__, "check_split.rb"), *args)
  abort "CLI exit #{status.exitstatus}: #{out}#{err}" unless status.exitstatus == code
  out
end

#: (String dir, String target, Array[String] files) -> void
def verified(dir, target, files)
  args = write_pair(dir, target, files)
  verdict = JSON.parse(cli(args, 0))
  abort "invalid verdict" unless verdict.values_at("status", "target") == ["verified", target]
  proof = cli(["--certificate", *args], 0)
  abort "missing input hashes" unless files.all? { proof.include?(Digest::SHA256.hexdigest(_1)) }
  DirectShop.replay(proof, true)
  abort "input files changed" unless args.drop(1).map { File.binread(_1) } == files
end

#: (Array[String] args, untyped error, String reason) -> void
def rejected(args, error, reason)
  CheckSplit.check(args)
  abort "expected rejection: #{reason}"
rescue error => e
  abort "unexpected reason #{e.message}" unless e.message.include?(reason)
end

Dir.mktmpdir("split-files") do |dir|
  fixture = File.expand_path("../../test/fixtures/shop", __dir__)
  original = File.read("#{fixture}/lib/product_code.rb")
  signature = File.read("#{fixture}/sig/product_code.rbs")
  rewritten, updated = SplitFixture.split(original, signature, 7)
  target = "ProductCode#describe"
  verified(dir, target, [original, signature, rewritten, updated])
  stale = rewritten.sub("segments.last", "parts.last")
  args = write_pair(dir, target, [original, signature, stale, updated])
  verdict = JSON.parse(cli(args, 1))
  abort "missed stale read" unless verdict["status"] == "failed" && verdict["reason"].include?("reaching assignment")
  {
    rewritten.sub("count = 2", "count = 3") => "outside",
    rewritten.sub('join("/")', 'join("-")') => "only the selected local",
    original => "exactly one"
  }.each do |bad, reason|
    rejected(write_pair(dir, target, [original, signature, bad, updated]), CheckSplit::Failed, reason)
  end
  rejected(write_pair(dir, target, [original, signature, rewritten, updated + "\n"]), CheckSplit::Failed, "RBS changed")

  target = "Label#trim"
  original = <<~CODE
    class Label
      def trim(value)
        word = value
        word = word.strip
        word.upcase
      end
    end
  CODE
  signature = "class Label\n  def trim: (String value) -> String\nend\n"
  rewritten = original.sub("word = word.strip", "clean = word.strip").sub("word.upcase", "clean.upcase")
  verified(dir, target, [original, signature, rewritten, signature])

  # Long names cause Lean to wrap its diagnostic in the middle of the proposition.
  long_name = "v" * 48
  pair = [original, signature, rewritten.sub("clean.upcase", "word.upcase"), signature]
  args = write_pair(dir, target, pair.map { _1.gsub("value", long_name) })
  rejected(args, CheckSplit::Failed, "reaching assignment")

  marker = File.join(dir, "should-not-exist")
  bad = {
    "File.write(#{marker.dump}, 'ran')\n" + rewritten => "top-level",
    "# frozen_string_literal: true\n" + rewritten => "magic comments",
    "# coding=us-ascii\n" + rewritten => "magic comments",
    rewritten + "__END__\nignored\n" => "__END__",
    rewritten.sub("word.strip", "word.strip { File.write(#{marker.dump}, 'ran') }") => "block",
    rewritten.sub("word.strip", "binding") => "ordinary send",
    rewritten.sub("word.strip", "word.send(:strip)") => "supported method",
    rewritten.sub("word.strip", "word&.strip") => "safe navigation",
    rewritten.sub("word.strip", 'word.split("x\\n#eval 1")') => "string literal",
    rewritten.sub("word.strip", 'word.split("#{value}")') => "string literal",
    rewritten.sub("word.strip", "word." + "strip." * 4 + "strip") => "four calls",
    rewritten.sub("clean.upcase", "clean.pop if clean.empty?\n" * 16 + "clean.upcase") => "one guarded effect"
  }
  bad.each do |ruby, reason|
    rejected(write_pair(dir, target, [original, signature, ruby, signature]), SplitSource::Unsupported, reason)
  end
  abort "executed supplied Ruby" if File.exist?(marker)
  invalid = signature.sub("String value", "untyped")
  rejected(write_pair(dir, target, [original, invalid, rewritten, invalid]), SplitSource::Unsupported, "RBS method")
  args = write_pair(dir, target, [original, signature, rewritten, signature])
  args[-1] = File.join(dir, "missing.rbs")
  abort "missing input" unless JSON.parse(cli(args, 2))["status"] == "unsupported"
  abort "unsafe target" unless JSON.parse(cli(["--certificate", "Label#trim\n#eval 1", *args.drop(1)], 2))["status"] == "unsupported"
end
puts "Verified both disk splits and replayed their proofs. Rejected stale reads, extra edits and unsupported inputs."
