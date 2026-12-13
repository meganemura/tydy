# frozen_string_literal: true

require_relative "../support/paths"

# Run the two real edits on a shop copy. CRuby probes only execute this trusted fixture.
require_relative "../support/direct_shop"
require_relative "check_inline"

#: (String dir, String command, String verdict) -> void
def apply_edit(dir, command, verdict)
  out = StringIO.new
  args = [command, "lib/price_tag.rb:4", "--write", "--root", dir, "--checker", "steep"]
  status = Tydy::CLI.new(out, $stderr).run(args)
  result = JSON.parse(out.string.lines.last).fetch("result")
  abort out.string unless result.fetch("verdict") == verdict
  if verdict == "written"
    abort out.string unless status.zero? && result["proof"] == "checked"
  else
    abort out.string unless status == 1
  end
end

#: (String source, ?Symbol? failure) -> untyped
def observe(source, failure = nil)
  shop = Module.new
  shop.module_eval(source)
  label = shop::PriceTag.new
  input = +" tea "
  log = []
  # Instrument each returned receiver too, to catch an incorrect second send.
  watch = lambda do |word|
    %i[strip upcase].each do |name|
      word.define_singleton_method(name) do
        log << [name, dup]
        raise ArgumentError if name == failure
        watch.call(super())
      end
    end
    word
  end
  result = begin
    label.print_label(watch.call(input))
  rescue ArgumentError => error
    error.class
  end
  abort "probe changed value" unless failure || result == label.print_label(" tea ")
  [result, log]
end

#: (Array[String] args, String reason) -> void
def refused(args, reason)
  CheckInline.check(args)
  abort "accepted mutation: #{reason}"
rescue CheckSplit::Failed => error
  abort error.message unless error.message.include?(reason)
end

Dir.mktmpdir("price-tag") do |dir|
  %w[Steepfile lib/price_tag.rb sig/price_tag.rbs].each do |path|
    FileUtils.mkdir_p(File.dirname(File.join(dir, path)))
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop", path), File.join(dir, path))
  end
  paths = %w[lib/price_tag.rb sig/price_tag.rbs].map { File.join(dir, _1) }
  files = paths.map { File.binread(_1) }
  apply_edit(dir, "inline-local", "refused")
  abort "refusal wrote files" unless files == paths.map { File.binread(_1) }
  %w[drop-assertion inline-local].each do |command|
    apply_edit(dir, command, "written")
    files.concat(paths.map { File.binread(_1) })
  end
  args = ["PriceTag#print_label"]
  files.each_with_index do |file, index|
    args << File.join(dir, "stage_#{index}.#{index.even? ? 'rb' : 'rbs'}")
    File.binwrite(args.last, file)
  end
  _, proof = CheckInline.check(args)
  if ARGV == ["--certificate"]
    print proof
    exit
  end
  abort "unknown option" unless ARGV.empty?
  abort "stale PriceTag.lean" unless proof == File.read(File.join(VerificationPaths::LEAN, "PriceTag.lean"))
  out, err, status = Open3.capture3(RbConfig.ruby, File.join(__dir__, "check_inline.rb"), args.first, *args.last(4))
  abort "standalone inline failed: #{out}#{err}" unless status.success? && JSON.parse(out)["stages"] == 2
  trace = [[:strip, " tea "], [:upcase, "tea"]]
  files.each_slice(2) do |source, _|
    abort "wrong call order" unless observe(source) == ["TEA", trace]
    abort "continued after strip" unless observe(source, :strip) == [ArgumentError, trace.take(1)]
    abort "lost upcase exception" unless observe(source, :upcase) == [ArgumentError, trace]
  end
  swapped = files[4].sub("strip.upcase", "upcase.strip")
  abort "wrong swapped trace" unless observe(swapped) == ["TEA", [[:upcase, " tea "], [:strip, " TEA "]]]
  [swapped, files[4].sub("strip.upcase", "upcase"), files[4].sub("strip.upcase", "strip.strip.upcase")].each do |mutant|
    File.binwrite(args[5], mutant)
    refused(args, "same calls in order")
  end
  File.binwrite(args[5], files[4].sub("class PriceTag", "\nclass PriceTag"))
  refused(args, "outside")
  File.binwrite(args[5], files[4])
  File.binwrite(args[3], files[2].sub("strip", "upcase"))
  refused(args, "only the trailing")
  File.binwrite(args[3], files[2].sub("text.upcase", "label.upcase"))
  refused([args.first, *args.last(4)], "one immediate read")
  File.binwrite(args[3], files[2])
  File.binwrite(args[4], files[3].sub("String", "untyped"))
  refused(args, "RBS changed")
  puts "Preserved PriceTag through both edits. Rejected a stale read, three call mutations and three extra edits."
end
