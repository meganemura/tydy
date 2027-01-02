# frozen_string_literal: true

# ActiveSupport::Concern in the parts that a class_methods block runs
# through, with the library's own body of class_methods. A program of the
# concern fixture runs with this file, as an app runs with the gem.
module ActiveSupport
  module Concern
    def append_features(base)
      super
      base.extend(const_get(:ClassMethods)) if const_defined?(:ClassMethods, false)
    end

    def class_methods(&class_methods_module_definition)
      mod = const_defined?(:ClassMethods, false) ?
        const_get(:ClassMethods) :
        const_set(:ClassMethods, Module.new)

      mod.module_eval(&class_methods_module_definition)
    end
  end
end
