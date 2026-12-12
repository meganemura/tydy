# frozen_string_literal: true

require_relative "type_applications"

source = <<~CODE
  class Tray
    def pick = nil
    def use(token) = token
    def value
      use(
        pick() # $ String
      )
    end
  end
CODE
signature = <<~RBS
  class Tray
    def pick: [T] () -> nil
    def use: (nil) -> nil
    def value: () -> nil
  end
RBS
without_transfer = source.sub("    use(\n      pick()", "    saved = pick()\n    use(\n      saved")
expected = source.sub("    use(\n      pick() # $ String", "    saved = pick() # $ String\n    use(\n      saved")

abort "usage: extract_type_arguments.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
actual, after_signature = DirectShop.ticket_edit(
  source, signature, ["extract-local", "lib/ticket.rb:6", "pick()", "saved"], nil
)
raise "unexpected source edits" unless actual == expected && after_signature == signature

observations = Dir.mktmpdir do |dir|
  %w[lib sig].each { Dir.mkdir("#{dir}/#{_1}") }
  File.write("#{dir}/Steepfile", "target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
  File.write("#{dir}/sig/tray.rbs", signature)
  [source, actual, without_transfer].map do |text|
    scope = Module.new
    scope.module_eval(text)
    raise "different Ruby result" unless scope.const_get(:Tray).new.value.nil?
    File.write("#{dir}/lib/tray.rb", text)
    TypeApplications.observe_all(dir)
  end
end

proof = <<~LEAN
  import TypeArguments
  def original : List (List String) := #{observations[0].to_json}
  def actual : List (List String) := #{observations[1].to_json}
  def uncarried : List (List String) := #{observations[2].to_json}
  example : original = [["::String"]] ∧ actual = original := by decide
  example : uncarried = [] ∧ uncarried ≠ original := by decide
LEAN
DirectShop.replay(proof, true)
puts ARGV.empty? ? "Kept the resolved String argument and Ruby result. The old edit lost the argument." : proof
