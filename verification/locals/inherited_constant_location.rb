# frozen_string_literal: true

# Replay extract-local and inline-local against an inherited
# `::Tray.const_source_location(:MARKER)` query. The CLI may write only
# when the receiver declares nothing and its one superclass, opened
# earlier in the same file, holds the only declaration. Prepended and
# included modules, autoload and const_set are refused, and CRuby shows
# why. Lean recomputes the selected declaration and its line from the
# bytes and rejects a wrong declaration or a missing observation.
require_relative "../support/direct_shop"

module InheritedConstantLocation
  module_function

  FILE = "lib/ticket.rb"
  LEAN_FILE = "ConstantLocationShop.lean"
  # The strings stay unfrozen: each declaration is a distinct object, so
  # identity shows which one const_get selected while the values are equal.
  MIXIN = <<~'RUBY'
    module Mixin
      MARKER = String.new("same")
    end
  RUBY
  USE = <<~'RUBY'.gsub(/^/, "  ")
    def use(value) = value
    def value
      use(1)
    end
  RUBY
  IDENTIFY = "cannot identify the declaration for const_source_location in lib/ticket.rb"
  MOVES = "const_source_location in lib/ticket.rb can observe a moved source line"
  QUERY = "  def position = ::Tray.const_source_location(:MARKER)\n"

  # name => [Ruby source, refusal (nil when written), owner CRuby reports, line change of a forced edit]
  CASES = {
    inherited: [<<~RUBY, nil, "Parent", 0],
      class Parent # 🍵
        MARKER = String.new("same")
      end
      class Tray < Parent
      #{USE}#{QUERY}end
    RUBY
    inherited_moved: [<<~RUBY, MOVES, "Parent", 1],
      class Parent # 🍵
      #{USE}  MARKER = String.new("same")
      end
      class Tray < Parent
      #{QUERY}end
    RUBY
    receiver_own: [<<~RUBY, nil, "Tray", 0],
      class Parent # 🍵
        def use(value) = value
      end
      class Tray < Parent
        MARKER = String.new("same")
      #{QUERY}end
      class Parent
        def value
          use(1)
        end
        MARKER = String.new("same")
      end
    RUBY
    receiver_own_moved: [<<~RUBY, MOVES, "Tray", 1],
      class Parent # 🍵
        MARKER = String.new("same")
      end
      class Tray < Parent
      #{USE}  MARKER = String.new("same")
      #{QUERY}end
    RUBY
    receiver_own_included: [<<~RUBY, IDENTIFY, "Tray", 0],
      #{MIXIN}class Parent # 🍵
        def use(value) = value
      end
      class Tray < Parent
        include Mixin
        MARKER = String.new("same")
      #{QUERY}end
      class Parent
        def value
          use(1)
        end
        MARKER = String.new("same")
      end
    RUBY
    prepended: [<<~RUBY, IDENTIFY, "Parent", 1],
      #{MIXIN}class Parent # 🍵
        prepend Mixin
      #{USE}  MARKER = String.new("same")
      end
      class Tray < Parent
      #{QUERY}end
    RUBY
    prepended_control: [<<~RUBY, IDENTIFY, "Parent", 0],
      #{MIXIN}class Parent # 🍵
        prepend Mixin
        MARKER = String.new("same")
      #{USE}end
      class Tray < Parent
      #{QUERY}end
    RUBY
    included: [<<~RUBY, IDENTIFY, "Mixin", 0],
      #{MIXIN}class Parent # 🍵
        MARKER = String.new("same")
      end
      class Tray < Parent
        include Mixin
      #{USE}#{QUERY}end
    RUBY
    reopened: [<<~RUBY, IDENTIFY, "Parent", 0],
      class Parent # 🍵
        MARKER = String.new("same")
      end
      class Tray < Parent
      #{USE}#{QUERY}end
      class Tray
      end
    RUBY
    autoloaded: [<<~RUBY, IDENTIFY, "autoload", 1],
      class Parent # 🍵
        MARKER = String.new("same")
      end
      class Tray < Parent
      #{USE}#{QUERY}end
      Tray.autoload(:MARKER, "lib/missing_marker")
    RUBY
    rebound: [<<~RUBY, IDENTIFY, "const_set", 1]
      class Parent # 🍵
        MARKER = String.new("same")
      end
      class Tray < Parent
      #{USE}#{QUERY}end
      Tray.const_set(:MARKER, String.new("same"))
    RUBY
  }.freeze

  def signature(source)
    mixin = source.start_with?("module Mixin") ? "module Mixin\n  MARKER: String\nend\n" : ""
    use = "  def use: (Integer) -> Integer\n  def value: () -> Integer\n"
    parent_uses = source.scan(/class Parent.*?^end/m).join.include?("def use")
    tray_marker = source.scan(/class Tray.*?^end/m).join.include?("MARKER =") ? "  MARKER: String\n" : ""
    mixin + "class Parent\n  MARKER: String\n#{parent_uses ? use : ''}end\n" \
      "class Tray < Parent\n#{tray_marker}#{parent_uses ? '' : use}  def position: () -> [String, Integer]?\nend\n"
  end

  # Direct `NAME = ...` statements in top-level class and module bodies.
  def declarations(text)
    tree = Prism.parse(text)
    raise tree.errors.inspect unless tree.success?
    tree.value.statements.body.flat_map do |node|
      next [] unless node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
      Array(node.body&.body).filter_map do |statement|
        next unless statement.is_a?(Prism::ConstantWriteNode) && statement.name == :MARKER
        { owner: node.constant_path.slice, offset: statement.name_loc.start_offset, line: statement.name_loc.start_line }
      end
    end
  end

  # The owner of the declaration on a reported line, or the call that bound it.
  def site(text, line)
    found = declarations(text).select { _1[:line] == line }.map { _1[:owner] }
    calls = Prism.parse(text).value.statements.body.grep(Prism::CallNode).select { _1.location.start_line == line }
    found += calls.map { _1.name.to_s }
    raise "source line did not identify a unique declaration" unless found.one?
    found.first
  end

  def observe(text)
    program = <<~'RUBY'
      eval(STDIN.read, TOPLEVEL_BINDING, "lib/ticket.rb", 1)
      location = Tray.new.position
      ancestors = Tray.ancestors.take_while { _1 != Object }.map(&:name)
      selected = begin
        value = Tray.const_get(:MARKER)
        ancestors.find { Object.const_get(_1).const_defined?(:MARKER, false) && Object.const_get(_1)::MARKER.equal?(value) }
      rescue LoadError
        "unloaded"
      end
      puts JSON.generate([Tray.new.value, location, ancestors, selected])
    RUBY
    output, error, status = Open3.capture3(Gem.ruby, "-rjson", "-e", program, stdin_data: text)
    raise error unless status.success?
    value, location, ancestors, selected = JSON.parse(output)
    raise "unexpected Ruby result" unless value == 1 && location&.first == FILE
    { owner: site(text, location.last), line: location.last, ancestors:, selected: }
  end

  def replacement(text, span, content)
    { kept_before: text.byteslice(0...span.begin), inserted: content, suffix: text.byteslice(span.end..) }
  end

  def written(step)
    step.values_at(:kept_before, :inserted, :suffix).join
  end

  # The same two replacements extract-local plans, applied by hand so a
  # refused edit can still be observed.
  def forced(source)
    call = Prism.parse(source).value.breadth_first_search { _1.is_a?(Prism::CallNode) && _1.name == :use }
    argument = call.arguments.arguments.fetch(0).location
    intermediate = written(replacement(source, argument.start_offset...argument.end_offset, "saved"))
    offset = source.byteslice(0...call.location.start_offset).b.rindex("\n") + 1
    [written(replacement(intermediate, offset...offset, "    saved = 1\n")), argument.start_line]
  end

  def experiment(name, source, refusal, owner, delta)
    sig = signature(source)
    candidate, line = forced(source)
    args = ["extract-local", "#{FILE}:#{line}", "1", "saved"]
    checker = (path = ENV["SCARP"] || ENV["TYDY_TEST_CHECKER"]) ? ["--checker", path] : []
    actual, after_sig = DirectShop.ticket_edit(source, sig, args, refusal, checker:)
    raise "unexpected Ruby or RBS bytes" unless actual == (refusal ? source : candidate) && after_sig == sig
    unless refusal
      restored, = DirectShop.ticket_edit(actual, sig, ["inline-local", "#{FILE}:#{line}"], nil, checker:)
      raise "inverse did not recover the Ruby" unless restored == source
    end
    before, after = [source, candidate].map { observe(_1) }
    raise "#{name}: CRuby reported #{before[:owner]}" unless before[:owner] == owner && after[:owner] == owner
    raise "#{name}: unexpected line change" unless after[:line] - before[:line] == delta
    raise "#{name}: ancestry changed" unless before[:ancestors] == after[:ancestors]
    { name:, source:, candidate:, before:, after: }
  end

  def term(text) = "bytes #{text.to_json}"

  def decl(row) = "⟨#{row[:owner].to_json}, \"MARKER\", #{FILE.to_json}, #{row[:offset]}⟩"

  def side(text, chosen, observed)
    inventory = declarations(text).map { decl(_1) }.join(", ")
    observation = observed ? "some (#{FILE.to_json}, #{observed})" : "none"
    "{ inventory := [#{inventory}], files := fun _ => #{term(text)}, chosen := #{chosen}, observed := #{observation} }"
  end

  def chosen(text, owner) = decl(declarations(text).find { _1[:owner] == owner })

  # A claim that a bad input passes the checker. `decide` must refute it.
  def claim(name, order, before, after)
    "theorem #{name} : check #{order.to_json} \"MARKER\" (#{before}) (#{after}) = true := by decide\n"
  end

  def certificate(records)
    inherited = records.fetch(:inherited)
    source, candidate = inherited.values_at(:source, :candidate)
    order = inherited.dig(:before, :ancestors)
    raise "the source and CRuby disagree on the ancestry" unless order == %w[Tray Parent]
    b = side(source, chosen(source, "Parent"), inherited.dig(:before, :line))
    a = side(candidate, chosen(candidate, "Parent"), inherited.dig(:after, :line))

    own = records.fetch(:receiver_own)
    own_s, own_c = own.values_at(:source, :candidate)
    own_order = own.dig(:before, :ancestors)
    raise "the source and CRuby disagree on the receiver-own ancestry" unless own_order == %w[Tray Parent]
    own_b = side(own_s, chosen(own_s, "Tray"), own.dig(:before, :line))
    own_a = side(own_c, chosen(own_c, "Tray"), own.dig(:after, :line))
    <<~LEAN
      -- Generated by verification/locals/inherited_constant_location.rb --emit-lean.
      import ConstantLocation

      namespace ConstantLocationShop
      open ConstantLocation
      set_option maxRecDepth 8000

      def bytes (text : String) : List UInt8 := text.toUTF8.data.toList
      def order : List String := #{order.to_json}
      def before : Side := #{b}
      def after : Side := #{a}

      theorem inherited_order : select order "MARKER" before.inventory = select ["Parent"] "MARKER" before.inventory := by decide
      theorem accepted : check order "MARKER" before after = true := by decide
      theorem preserves : before.observed = after.observed := (preserved order "MARKER" before after accepted).1
      theorem no_observation : agrees order "MARKER" { before with observed := none } = false :=
        missing order "MARKER" _ rfl

      def receiver_own_before : Side := #{own_b}
      def receiver_own_after : Side := #{own_a}

      theorem receiver_own_order : select order "MARKER" receiver_own_before.inventory = some receiver_own_before.chosen := by decide
      theorem receiver_own_accepted : check order "MARKER" receiver_own_before receiver_own_after = true := by decide
      theorem receiver_own_preserves : receiver_own_before.observed = receiver_own_after.observed :=
        (preserved order "MARKER" receiver_own_before receiver_own_after receiver_own_accepted).1

      end ConstantLocationShop
    LEAN
  end

  # Inputs the checker must refuse: a missing observation, a declaration
  # other than the selected one, a moved line, and the prepend layouts where
  # the ancestry selects Mixin but CRuby's location names Parent.
  def rejected(records)
    inherited, moved, own, own_moved = records.values_at(:inherited, :inherited_moved, :receiver_own, :receiver_own_moved)
    s, c = inherited.values_at(:source, :candidate)
    forged = "{ (#{chosen(s, 'Parent')} : Decl) with offset := 0 }"
    claims = [
      claim("missing_after", %w[Tray Parent], side(s, chosen(s, "Parent"), inherited.dig(:before, :line)), side(c, chosen(c, "Parent"), nil)),
      claim("wrong_declaration", %w[Tray Parent], side(s, forged, 1), side(s, forged, 1)),
      claim("moved", %w[Tray Parent], side(moved[:source], chosen(moved[:source], "Parent"), moved.dig(:before, :line)),
            side(moved[:candidate], chosen(moved[:candidate], "Parent"), moved.dig(:after, :line))),
      claim("receiver_own_moved", %w[Tray Parent], side(own_moved[:source], chosen(own_moved[:source], "Tray"), own_moved.dig(:before, :line)),
            side(own_moved[:candidate], chosen(own_moved[:candidate], "Tray"), own_moved.dig(:after, :line))),
      claim("receiver_own_wrong_owner", %w[Tray Parent], side(own[:source], chosen(own[:source], "Parent"), own.dig(:before, :line)),
            side(own[:candidate], chosen(own[:candidate], "Parent"), own.dig(:after, :line)))
    ]
    records.values_at(:prepended, :prepended_control).each do |record|
      s, c = record.values_at(:source, :candidate)
      order = record.dig(:before, :ancestors)
      raise "prepend did not reorder the ancestors" unless order == %w[Tray Mixin Parent]
      raise "const_get did not select the prepended module" unless record.dig(:before, :selected) == "Mixin"
      %w[Mixin Parent].each do |owner|
        claims << claim("#{record[:name]}_#{owner.downcase}", order,
                        side(s, chosen(s, owner), record.dig(:before, :line)), side(c, chosen(c, owner), record.dig(:after, :line)))
      end
    end
    claims
  end

  LEAN_HEADER = <<~LEAN
    import ConstantLocation
    open ConstantLocation
    set_option maxRecDepth 8000
    def bytes (text : String) : List UInt8 := text.toUTF8.data.toList
  LEAN
end

abort "usage: inherited_constant_location.rb [--emit-lean]" unless [[], ["--emit-lean"]].include?(ARGV)
records = InheritedConstantLocation::CASES.to_h do |name, args|
  [name, InheritedConstantLocation.experiment(name, *args)]
end
proof = InheritedConstantLocation.certificate(records)
if ARGV == ["--emit-lean"]
  print proof
  exit
end
abort "stale #{InheritedConstantLocation::LEAN_FILE}" unless proof == File.read(File.join(VerificationPaths::LEAN, InheritedConstantLocation::LEAN_FILE))
out, err, status = DirectShop.check_lean(proof)
abort "certificate failed:\n#{out}#{err}" unless status.success?
claims = InheritedConstantLocation.rejected(records)
claims.each do |claim|
  out, err, status = DirectShop.check_lean(InheritedConstantLocation::LEAN_HEADER + claim)
  abort "Lean accepted a bad input:\n#{claim}" if status.success?
  abort "unexpected Lean failure:\n#{out}#{err}" unless out.include?("is false")
end
written = InheritedConstantLocation::CASES.count { |_, c| c[1].nil? }
refused = InheritedConstantLocation::CASES.count { |_, c| c[1] }
puts "Wrote #{written} inherited constant queries that keep their locations, refused #{refused} layouts, and Lean rejected #{claims.size} bad inputs."
