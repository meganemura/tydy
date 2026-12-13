# frozen_string_literal: true

require_relative "../support/direct_shop"

module InlineCommentReplay
  module_function

  SOURCE = <<~'RUBY'
    # rbs_inline: enabled
    class Old
      class Tag
      end
    end

    class Client
      # Example #: Old
      def label = "注文 #: Old"

      def note
        <<~TEXT
          # @rbs return: Old?
        TEXT
      end

      # @rbs return: Old?
      def missing = nil

      # @rbs return: ({ Old: Integer } | "label Old" | :Old | Old)
      def typed_label = "label Old"

      # @rbs return: Old::Tag?
      def nested = nil

      def trailing = ("🍵"; nil) #: Old?
    end
  RUBY
  SIGNATURE = <<~RBS
    class Old
      class Tag
      end
    end

    class Client
      def label: () -> String
      def note: () -> String
      def missing: () -> Old?
      def typed_label: () -> ({ Old: Integer } | "label Old" | :Old | Old)
      def nested: () -> Old::Tag?
      def trailing: () -> nil
    end
  RBS

  def ranges(locations)
    locations.map { "⟨#{_1.start_offset}, #{_1.end_offset}⟩" }.join(", ")
  end

  def observe(source)
    container = Module.new
    container.module_eval(source)
    client = container.const_get(:Client, false).new
    [client.label.bytes, client.note.bytes, client.typed_label.bytes]
  end

  def proof
    Dir.mktmpdir("tydy-inline-comment") do |dir|
      root = Pathname(dir)
      root.join("lib").mkpath
      root.join("sig").mkpath
      FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), root)
      path = "lib/items.rb"
      root.join(path).write(SOURCE)
      root.join("sig/items.rbs").write(SIGNATURE)
      calls = Tydy::Calls.check(dir, command: ["steep"])
      source = Tydy::Source.new(dir, calls.ruby_paths)
      hierarchy = Tydy::Hierarchy.load(calls, dir)
      plan = Tydy::RenameClass.new(calls, source, hierarchy, old: "Old", new: "New")
      raise plan.blockers.inspect unless plan.ok?
      edits = plan.edits.select { _1.path == path && _1.why == "comment" }
      raise "expected four annotation edits" unless edits.size == 4
      parsed = Prism.parse(SOURCE)
      annotations = parsed.comments.map(&:location).select do |location|
        ['# @rbs return: Old?', '# @rbs return: ({ Old: Integer } | "label Old" | :Old | Old)',
         '# @rbs return: Old::Tag?', '#: Old?'].include?(location.slice)
      end
      literals = parsed.value.breadth_first_search_all { _1.is_a?(Prism::StringNode) }.map(&:content_loc)
      raise "unexpected source ranges" unless annotations.size == 4 && literals.size == 4
      typed = annotations.find { _1.slice.include?("label Old") }
      names = annotations.map { _1.start_offset + _1.slice.b.rindex("Old") }
      names_lean = names.map { "⟨#{_1}, #{_1 + 3}⟩" }.join(", ")
      literal_name = typed.start_offset + typed.slice.b.index("label Old") + "label ".bytesize
      record_key = typed.start_offset + typed.slice.b.index("Old:")
      fake = literals.find { _1.slice.include?("注文") }
      position = fake.start_offset + fake.slice.bytesize - "Old".bytesize
      edits_lean = edits.map { "⟨#{_1.from}, #{_1.to}⟩" }.join(", ")
      out = StringIO.new
      status = Tydy::CLI.new(out, $stderr).run(%W[class Old New --write --root #{dir} --checker steep])
      raise out.string unless status.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
      evidence = <<~LEAN
        import InlineComment
        open InlineComment
        def annotations : List Span := [#{ranges(annotations)}]
        def typeNames : List Span := [#{names_lean}]
        def actual : List Span := [#{edits_lean}]
        theorem accepted : check annotations actual = true := by decide
        example : check typeNames actual = true := by decide
        example : check typeNames [⟨#{literal_name}, #{literal_name + 3}⟩] = false := by decide
        example : check typeNames [⟨#{record_key}, #{record_key + 3}⟩] = false := by decide
        example : check annotations [⟨#{position}, #{position + 3}⟩] = false := by decide
        example : (#{observe(SOURCE)} : List (List Nat)) =
            #{observe(root.join(path).read)} := by decide
      LEAN
      literals.each do |location|
        evidence << <<~LEAN
          example : ∀ edit ∈ actual, Separate edit ⟨#{location.start_offset}, #{location.end_offset}⟩ :=
            protects _ _ _ accepted (by simp [annotations, Separate])
        LEAN
      end
      evidence
    end
  end
end

abort "usage: inline_comment.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
proof = InlineCommentReplay.proof
DirectShop.replay(proof, true)
puts ARGV.empty? ? "Checked four annotation edits and four Ruby literal ranges. Rejected edits to literals and a record key." : proof
