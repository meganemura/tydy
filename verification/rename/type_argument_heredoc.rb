# frozen_string_literal: true

require_relative "type_applications"

module TypeArgumentHeredoc
  module_function

  HEREDOC = <<~'RUBY'
    class Banner
      def part = "ready"
      def banner
        <<~TEXT
          #{part() # $ word
            }
        TEXT
      end
    end
  RUBY

  QUOTED = <<~'RUBY'
    class Banner
      def part = "ready"
      def banner
        "#{part() # $ word
          }\n"
      end
    end
  RUBY

  SIGNATURE = <<~RBS
    class Banner
      type word = String
      type result = word
      def part: [A] () -> String
      def banner: () -> String
    end
  RBS

  def runtime(source)
    scope = Module.new
    scope.module_eval(source)
    scope.const_get(:Banner).new.banner
  end

  def observe(source, expected)
    Dir.mktmpdir("tydy-type-argument-heredoc") do |tmp|
      dir = Pathname(tmp)
      %w[lib sig].each { dir.join(_1).mkdir }
      dir.join("Steepfile").write("target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
      ruby = dir.join("lib/items.rb")
      ruby.write(source)
      dir.join("sig/items.rbs").write(SIGNATURE)
      before = TypeApplications.observe_all(dir)
      out = StringIO.new
      code = Tydy::CLI.new(out, $stderr).run(%W[inline-type Banner::word --root #{tmp} --checker steep --write])
      raise out.string unless code.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
      after_source = ruby.read
      raise "unexpected Ruby bytes" unless after_source == expected
      raise "changed runtime result" unless runtime(source) == "ready\n" && runtime(after_source) == "ready\n"
      [before, TypeApplications.observe_all(dir)]
    end
  end

  def lean(applications)
    return "[]" if applications.empty?
    raise applications.inspect unless applications.one?
    "[" + applications.first.map { |name| "⟨[], #{name.to_json}⟩" }.join(", ") + "]"
  end

  def proof
    heredoc_before, heredoc_after = observe(HEREDOC, HEREDOC)
    quoted_before, quoted_after = observe(QUOTED, QUOTED.sub("# $ word", "# $ ::String"))
    raise "Steep unexpectedly attached the heredoc argument" unless [heredoc_before, heredoc_after] == [[], []]
    raise "unexpected quoted arguments" unless [quoted_before, quoted_after] == [[["::Banner::word"]], [["::String"]]]

    <<~LEAN
      import TypeArguments
      open TypeArguments
      def heredocBefore : List Arg := #{lean(heredoc_before)}
      def heredocAfter : List Arg := #{lean(heredoc_after)}
      def quotedBefore : List Arg := #{lean(quoted_before)}
      def quotedAfter : List Arg := #{lean(quoted_after)}
      def beforeName (n : String) := if n = "::Banner::word" then "::String" else n

      example : heredocBefore.length = heredocAfter.length ∧
          ∀ i : Nat, heredocBefore[i]?.map (read beforeName) = heredocAfter[i]?.map (read id) :=
        preserves "::Banner::word" "::String" heredocBefore heredocAfter beforeName id
          (by decide) (by intro n h; simp [beforeName, h]) (by decide)

      example : quotedBefore.length = quotedAfter.length ∧
          ∀ i : Nat, quotedBefore[i]?.map (read beforeName) = quotedAfter[i]?.map (read id) :=
        preserves "::Banner::word" "::String" quotedBefore quotedAfter beforeName id
          (by decide) (by intro n h; simp [beforeName, h]) (by decide)

      example : check "::Banner::word" "::String" quotedBefore heredocAfter = false := by decide
    LEAN
  end
end

DirectShop.replay(TypeArgumentHeredoc.proof, true)
puts "Kept the ignored heredoc comment, rewrote one attached argument, and preserved both CRuby results."
