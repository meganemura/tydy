# frozen_string_literal: true

# The two lookups disagree when Mixin is prepended to Parent.
# They agree when Tray includes Mixin. CRuby 3.4 is the observation.
def source(kind)
  parent = kind == :prepend ? "  prepend Mixin\n" : ""
  receiver = kind == :include ? "  include Mixin\n" : ""
  <<~RUBY
    module Mixin
      MARKER = "from-mixin"
    end
    class Parent
      MARKER = "from-parent"
    #{parent}end
    class Tray < Parent
    #{receiver}end
    RUBY
end

def observe(text)
  %i[Tray Parent Mixin].each do |name|
    Object.send(:remove_const, name) if Object.const_defined?(name, false)
  end
  eval(text, TOPLEVEL_BINDING, "layout.rb", 1)
  location = Tray.const_source_location(:MARKER)
  {
    ancestors: Tray.ancestors.map(&:name).take(3),
    value: Tray.const_get(:MARKER),
    line: location&.last
  }
end

%i[prepend include].each do |kind|
  seen = observe(source(kind))
  expected = kind == :prepend ? 5 : 2
  abort seen.inspect unless seen == {
    ancestors: %w[Tray Mixin Parent], value: "from-mixin", line: expected
  }
end

puts "Constant order: prepend splits the lookups, include on the receiver does not."
