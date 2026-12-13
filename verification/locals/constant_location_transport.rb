# frozen_string_literal: true

require_relative "../support/direct_shop"

module ConstantLocationTransport
  module_function

  SOURCE = <<~'RUBY'
    class Parent # 🍵
      PARENT
    end
    class Tray < Parent
      def use(value) = value
      def value
        use(1)
      end
      LOCAL
      def position = QUERY
    end
  RUBY

  SIGNATURE = <<~RBS
    class Parent
      MARKER: Symbol
    end
    class Tray < Parent
      def use: (Integer) -> Integer
      def value: () -> Integer
      def position: () -> [String, Integer]?
    end
  RBS

  CASES = {
    default_inherited: ["Tray", nil, :parent, "Parent", 0],
    inherited_true: ["Tray", true, :parent, "Parent", 0],
    inherited_false: ["Tray", false, :parent, nil, 0],
    local_true: ["Tray", true, :local, "Tray", 1],
    local_false: ["Tray", false, :local, "Tray", 1],
    parent_false_despite_local: ["Parent", false, :local, "Parent", 0],
    late_parent_true: ["Tray", true, :late, "Parent", 1],
    late_parent_false: ["Tray", false, :late, nil, 0],
    multiline_false: ["Tray", false, :multiline, "Tray", 1]
  }.freeze

  def declarations(text)
    tree = Prism.parse(text)
    raise tree.errors.inspect unless tree.success?
    rows = tree.value.statements.body.grep(Prism::ClassNode).filter_map do |definition|
      constants = Array(definition.body&.body).select { _1.is_a?(Prism::ConstantWriteNode) && _1.name == :MARKER }
      raise "ambiguous constant assignment" if constants.size > 1
      [definition.constant_path.slice, constants.first] if constants.one?
    end
    raise "ambiguous class reopenings" unless rows.map(&:first).uniq.size == rows.size
    rows.to_h
  end

  def observe(text)
    program = <<~'RUBY'
      eval(STDIN.read, TOPLEVEL_BINDING, "lib/ticket.rb", 1)
      tray = Tray.new
      puts JSON.generate([tray.value, tray.position])
    RUBY
    output, error, status = Open3.capture3(Gem.ruby, "-rjson", "-e", program, stdin_data: text)
    raise error unless status.success?
    value, location = JSON.parse(output)
    raise "unexpected Ruby result" unless value == 1
    return unless location

    raise "unexpected filename" unless location.first == "lib/ticket.rb"
    owners = declarations(text).select { |_, node| node.name_loc.start_line == location.last }.keys
    raise "source line did not identify a unique declaration" unless owners.one?
    [owners.first, location.last]
  end

  def replacement(text, span, content)
    { kept_before: text.byteslice(0...span.begin), removed: text.byteslice(span),
      inserted: content, suffix: text.byteslice(span.end..) }
  end

  def written(step)
    step.values_at(:kept_before, :inserted, :suffix).join
  end

  def build(receiver, inherit, layout)
    parent = layout == :late ? "" : "MARKER = :parent"
    local = { local: "MARKER = :tray", multiline: "MARKER =\n    :tray" }.fetch(layout, "")
    args = inherit.nil? ? ":MARKER" : ":MARKER, #{inherit}"
    source = SOURCE.sub("PARENT", parent).sub("LOCAL", local).sub("QUERY", "::#{receiver}.const_source_location(#{args})")
    source += "class Parent\n  MARKER = :parent\nend\n" if layout == :late
    signature = local.empty? ? SIGNATURE : SIGNATURE.sub("class Tray < Parent\n", "class Tray < Parent\n  MARKER: Symbol\n")
    [source, signature]
  end

  def experiment(name, receiver, inherit, layout, owner, delta)
    source, signature = build(receiver, inherit, layout)
    call = Prism.parse(source).value.breadth_first_search { _1.is_a?(Prism::CallNode) && _1.name == :use }
    argument = call.arguments.arguments.fetch(0).location
    first = replacement(source, argument.start_offset...argument.end_offset, "saved")
    intermediate = written(first)
    insertion_offset = source.byteslice(0...call.location.start_offset).b.rindex("\n") + 1
    second = replacement(intermediate, insertion_offset...insertion_offset, "    saved = 1\n")
    candidate = written(second)

    allowed = %i[parent_false_despite_local default_inherited inherited_true].include?(name)
    args = ["extract-local", "lib/ticket.rb:#{argument.start_line}", "1", "saved"]
    actual, after_signature = DirectShop.ticket_edit(source, signature, args, allowed ? nil : "const_source_location")
    expected = allowed ? candidate : source
    raise "unexpected Ruby or RBS bytes" unless actual == expected && after_signature == signature
    if allowed
      inverse = ["inline-local", "lib/ticket.rb:#{argument.start_line}"]
      restored, final_signature = DirectShop.ticket_edit(actual, signature, inverse, nil)
      raise "inverse did not recover Ruby and RBS" unless restored == source && final_signature == signature
    end
    before, after = [source, candidate].map { observe(_1) }
    raise "unexpected constant owner" unless before&.first == owner && after&.first == owner
    raise "unexpected constant line" if owner && after.last - before.last != delta
    sources = [source, intermediate, candidate]
    if layout == :multiline
      sources.each do |text|
        node = declarations(text).fetch("Tray")
        raise "name line and initializer line should differ" unless node.name_loc.start_line < node.value.location.start_line
      end
    end

    lookup = receiver == "Tray" && inherit != false ? %w[Tray Parent] : [receiver]
    { name:, lookup:, before:, after:, declarations: sources.map { declarations(_1) }, steps: [first, second] }
  end

  def bytes_term(step)
    fields = step.values_at(:kept_before, :removed, :inserted, :suffix).map { "bytes #{_1.to_json}" }
    "⟨#{fields.join(', ')}⟩"
  end

  def site_table(definitions)
    "[" + definitions.map { |owner, node| "(#{owner.to_json}, #{node.name_loc.start_line})" }.join(", ") + "]"
  end

  def observation(value)
    value ? "some (#{value.first.to_json}, #{value.last})" : "none"
  end

  def declaration_term(owner, loc)
    "⟨⟨#{owner.to_json}, \"MARKER\"⟩, \"lib/ticket.rb\", #{loc.start_offset}, #{loc.length}⟩"
  end

  def direct_proof(before, middle, after)
    inventories = [before, middle, after].map do |definitions|
      definitions.map { |owner, node| declaration_term(owner, node.name_loc) }
    end
    <<~LEAN
      open Rbs.ConstantLocation
      def query : Query := ⟨"Parent", "MARKER"⟩
      def originalParent : Declaration := #{inventories.fetch(0).fetch(0)}
      def intermediateParent : Declaration := #{inventories.fetch(1).fetch(0)}
      def newParent : Declaration := #{inventories.fetch(2).fetch(0)}
      def beforeInventory : List Declaration := [originalParent, #{inventories.fetch(0).fetch(1)}]
      def middleInventory : List Declaration := [intermediateParent, #{inventories.fetch(1).fetch(1)}]
      def afterInventory : List Declaration := [newParent, #{inventories.fetch(2).fetch(1)}]
      def beforeFiles (_ : String) : List UInt8 := Rbs.EditTransport.before replaceArgument
      def middleFiles (_ : String) : List UInt8 := Rbs.EditTransport.after replaceArgument
      def afterFiles (_ : String) : List UInt8 := Rbs.EditTransport.after insertLocal
      example : direct beforeInventory query = direct (beforeInventory.take 1) query := by
        symm
        exact direct_ignores_unrelated (beforeInventory.take 1) (beforeInventory.drop 1) query (by decide)
      example : observe beforeInventory query beforeFiles = observe afterInventory query afterFiles := by
        calc
          observe beforeInventory query beforeFiles = observe middleInventory query middleFiles := by
            exact direct_transport_preserves_location _ _ _ _ _ replaceArgument
              originalParent intermediateParent (by decide) (by decide)
              rfl rfl rfl (by decide) (by decide)
          _ = observe afterInventory query afterFiles := by
            exact direct_transport_preserves_location _ _ _ _ _ insertLocal
              intermediateParent newParent (by decide) (by decide)
              rfl (by decide) rfl (by decide) (by decide)
    LEAN
  end

  def lean(record)
    name = record.fetch(:name).to_s.split("_").map(&:capitalize).join
    before, middle, after = record.fetch(:declarations)
    first, second = record.fetch(:steps)
    proof = +<<~LEAN
      namespace #{name}
      def replaceArgument : Replacement := #{bytes_term(first)}
      def insertLocal : Replacement := #{bytes_term(second)}
      def order : List String := #{record.fetch(:lookup).to_json}
      def originalSites : List (String × Nat) := #{site_table(before)}
      def newSites : List (String × Nat) := #{site_table(after)}
      example : after replaceArgument = Rbs.EditTransport.before insertLocal := by decide
      example : locate order originalSites = #{observation(record.fetch(:before))} := by decide
      example : locate order newSites = #{observation(record.fetch(:after))} := by decide
    LEAN
    before.each_key do |owner|
      a, b, c = [before, middle, after].map { _1.fetch(owner).name_loc }
      proof << <<~LEAN
        example : transport replaceArgument #{a.start_offset} #{a.length} = some #{b.start_offset} := by decide
        example : transport insertLocal #{b.start_offset} #{b.length} = some #{c.start_offset} := by decide
        example : sourceLine (Rbs.EditTransport.before replaceArgument) #{a.start_offset} = #{a.start_line} := by decide
        example : sourceLine (Rbs.EditTransport.after insertLocal) #{c.start_offset} = #{c.start_line} := by decide
      LEAN
    end
    proof << direct_proof(before, middle, after) if record.fetch(:name) == :parent_false_despite_local
    proof << "end #{name}\n"
  end
end

abort "usage: constant_location_transport.rb [--emit-lean]" unless [[], ["--emit-lean"]].include?(ARGV)
results = ConstantLocationTransport::CASES.map { |name, args| ConstantLocationTransport.experiment(name, *args) }
if ARGV.empty?
  puts "Compared inherited and local constant locations, absent lookups and a multiline assignment."
else
  puts <<~LEAN
    import Rbs.ConstantLocation
    open Rbs.EditTransport
    set_option maxRecDepth 8000
    def bytes (text : String) : List UInt8 := text.toUTF8.data.toList
    def locate (order : List String) (sites : List (String × Nat)) : Option (String × Nat) :=
      order.findSome? fun owner => (sites.lookup owner).map fun line => (owner, line)
  LEAN
  results.each { puts ConstantLocationTransport.lean(_1) }
end
