# frozen_string_literal: true

# Exercise both local commands and compare the effect traces of the
# fixed Ruby snippets, including the refused edits from before the fix.
require_relative "../support/direct_shop"

module SafeNavigation
  module_function

  SIGNATURE = <<~RBS
    class TeaLabel
      @events: Array[Symbol]
      @fails: bool
      def initialize: (Array[Symbol] events, bool fails) -> void
      def test: (String? str) -> bool?
      def probe: () -> String
      def wrap: (String text) -> String
      def lookup: (String? str) -> String?
    end
  RBS

  def program(body)
    <<~CODE
      class TeaLabel
        def test(str)
          #{body}
        end
        def initialize(events, fails)
          @events = events
          @fails = fails
        end
        def probe
          @events << :probe
          raise ArgumentError if @fails
          "Tea"
        end
        def wrap(text)
          @events << :wrap
          text
        end
        def lookup(str)
          @events << :lookup
          raise ArgumentError if @fails
          str
        end
      end
    CODE
  end

  def observe(source, input, fails)
    mod = Module.new
    mod.module_eval(source)
    events = []
    result = begin
      mod::TeaLabel.new(events, fails).test(input)
    rescue ArgumentError
      :raised
    end
    [result, events]
  end

  def check(root, expression, call, receiver: false)
    path = File.join(root, "lib/tea_label.rb")
    direct = program(call)
    extracted = program("chosen = #{expression}\n    #{call.sub(expression, 'chosen')}")
    site = "lib/tea_label.rb:3"
    [
      [["extract-local", site, expression, "chosen"], direct, extracted],
      [["inline-local", site], extracted, direct]
    ].each do |args, original, proposed|
      File.write(path, original)
      io = StringIO.new
      status = Tydy::CLI.new(io, $stderr).run([*args, "--root", root, "--checker", "steep", "--write"])
      rows = io.string.lines.map { JSON.parse(_1) }
      result = rows.last.fetch("result")
      if receiver
        abort io.string unless status.zero? && result.values_at("verdict", "proof") == %w[written checked]
        abort "unexpected receiver edit" unless File.read(path) == proposed
      else
        abort io.string unless status == 1 && result["verdict"] == "refused" &&
                               rows.any? { _1.dig("blocker", "reason")&.include?("&. may skip") }
        abort "changed guarded argument" unless File.read(path) == original
      end
    end

    [nil, "Tea"].product([false, true]).each do |input, fails|
      left = observe(direct, input, fails)
      right = observe(extracted, input, fails)
      if receiver
        expected = fails ? :raised : input&.include?("Tea")
        abort "receiver changed" unless left == right && left == [expected, [:lookup]]
      elsif input.nil?
        abort "argument was not skipped" unless left == [nil, []] && right == [fails ? :raised : nil, [:probe]]
      else
        events = !fails && call.include?("wrap") ? [:probe, :wrap] : [:probe]
        abort "non-nil call changed" unless left == right && left == [fails ? :raised : !call.include?("upcase"), events]
      end
    end
  end
end

Dir.mktmpdir("navigation") do |root|
  %w[lib sig].each { Dir.mkdir(File.join(root, _1)) }
  FileUtils.cp(File.expand_path("../../test/fixtures/shop/Steepfile", __dir__), root)
  File.write(File.join(root, "sig/tea_label.rbs"), SafeNavigation::SIGNATURE)
  ["probe", "probe.upcase", "wrap((probe))"].each do |argument|
    SafeNavigation.check(root, "probe", "str&.include?(#{argument})")
  end
  SafeNavigation.check(root, "lookup(str)", '(lookup(str))&.include?("Tea")', receiver: true)
end
puts "Refused six guard crossings. Preserved both receiver edits. Compared sixteen pairs of CRuby outcomes and traces."
