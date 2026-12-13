# frozen_string_literal: true

# Observe the pinned validator and three exact edits in anonymous modules.
# No command-line input is evaluated.
require_relative "early_symbol"
require "steep"

module DiagnosticRange
  module_function

  PATH = "lib/steep/signature/validator.rb"
  LINE = 674

  def round_trip(source)
    Dir.mktmpdir("validator") do |dir|
      root = Pathname(dir)
      ruby = root.join(PATH)
      ruby.dirname.mkpath
      ruby.binwrite(source)
      # The released gem has no sig/ for Steep itself.
      root.join("Steepfile").write("target :lib do\n  library 'rbs', 'logger', 'prism'\n  check 'lib'\nend\n")
      EarlySymbol.edit(root, "extract-local", "#{PATH}:#{LINE}", ":name", "component")
      changed = ruby.binread
      expected = source.lines
      expected[LINE - 1] = expected.fetch(LINE - 1).sub(":name", "component")
      expected.insert(LINE - 1, "              component = :name\n")
      abort "unexpected extraction" unless changed == expected.join
      EarlySymbol.edit(root, "inline-local", "#{PATH}:#{LINE}")
      abort "failed round trip" unless ruby.binread == source
      changed
    end
  end

  def validator(source)
    mod = Module.new
    mod.module_eval(source)
    mod::Steep.const_set(:Diagnostic, Steep::Diagnostic)
    mod::Steep.define_singleton_method(:logger) { Steep.logger }
    mod::Steep::Signature::Validator
  end

  def observe(klass, checker, name, entry, key, file, text)
    instance = klass.new(checker: checker)
    instance.send(:validate_one_alias, name, entry)
    errors = instance.each_error.to_a
    abort "expected one missing parent" unless errors.one? && errors.first.is_a?(Steep::Diagnostic::Signature::UnknownTypeName)
    error = errors.first
    loc = error.location
    unless loc.buffer.name == file && loc.buffer.content == text && loc.source == text[loc.start_pos...loc.end_pos] &&
           loc == entry.decl.location.aref(key)
      abort "unexpected diagnostic location"
    end
    fields = [loc.buffer.name.basename.to_s, error.diagnostic_code, error.header_line].map(&:to_json)
    "⟨#{fields.join(', ')}, ⟨#{loc.start_pos}, #{loc.end_pos}⟩⟩"
  end

  def check(drivers, prefix, index)
    text = "#{prefix}type Missing::price = Integer\n"
    Dir.mktmpdir("alias") do |dir|
      file = Pathname(dir).join("price.rbs")
      file.write(text)
      loader = RBS::EnvironmentLoader.new
      loader.add(path: file)
      env = RBS::Environment.from_loader(loader).resolve_type_names
      factory = Steep::AST::Types::Factory.new(builder: RBS::DefinitionBuilder.new(env: env))
      builder = Steep::Interface::Builder.new(factory, implicitly_returns_nil: false)
      checker = Steep::Subtyping::Check.new(builder: builder)
      name = RBS::TypeName.parse("::Missing::price")
      entry = env.type_alias_decls.fetch(name)
      evidence = +<<~LEAN
        namespace Alias#{index}
        def spec : Alias := ⟨"price.rbs", #{prefix.to_json}, "Missing", "price", "Integer"⟩
        def text : String := #{text.to_json}
      LEAN
      drivers.each do |label, (klass, key)|
        observed = observe(klass, checker, name, entry, key, file, text)
        evidence << <<~LEAN
          def #{label} : Observation := #{observed}
          theorem #{label}Checked : consistent spec text .#{key} #{label} = true := by decide
        LEAN
        next if key == :name
        evidence << <<~LEAN
          theorem #{label}WrongRange : messageMatches spec #{label} = true ∧ atName spec #{label} ≠ true := by
            have h := location_iff spec text .#{key} #{label} #{label}Checked
            exact ⟨h.1, fun ok => by cases h.2.mp ok⟩
        LEAN
      end
      evidence << <<~LEAN
        theorem preserved : original = edited :=
          DiagnosticRange.unchanged spec text original edited originalChecked editedChecked
        end Alias#{index}
      LEAN
    end
  end

  def run
    gem = Pathname(Gem.loaded_specs.fetch("steep").full_gem_path)
    source = gem.join(PATH).binread
    abort "unexpected Steep validator" unless Digest::SHA256.hexdigest(source) ==
      "ceba689bea64e1424827232934a4f8b525ae2a6644375dadcc5e5ad58647e2b5"
    changed = round_trip(source)
    evidence = +"import DiagnosticRange\nopen Receiver SafeNavigation EarlySymbol DiagnosticRange\n"
    evidence << EarlySymbol.proof(changed, LINE, insertion: LINE, literal: ":name")
    drivers = {
      original: [validator(source), :name], edited: [validator(changed), :name],
      keywordControl: [validator(changed.sub("component = :name", "component = :keyword")), :keyword],
      equalsControl: [validator(changed.sub("component = :name", "component = :eq")), :eq]
    }
    ["", "# Café\n  "].each_with_index { |prefix, index| evidence << check(drivers, prefix, index) }
    DirectShop.replay(evidence, true)
    evidence
  end
end

abort "usage: diagnostic_range.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
proof = DiagnosticRange.run
puts ARGV.empty? ? "Restored Steep validator. Checked two diagnostic ranges and four wrong tokens with unchanged messages." : proof
