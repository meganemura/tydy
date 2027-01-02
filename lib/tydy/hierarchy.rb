# frozen_string_literal: true
# rbs_inline: enabled

require "rbs"

module Tydy
  # The project's RBS, read the way the type checker read it: the signature
  # files and libraries the calls JSON names. It answers which declarations
  # are one method for a rename (the family) and whether a name is free.
  # It reads RBS only, never Ruby.
  class Hierarchy
    # @rbs @own_files: Array[String]
    # @rbs @root: String
    # @rbs @builder: RBS::DefinitionBuilder
    # @rbs @ancestors: Hash[String, Array[String]]
    # @rbs @below: Hash[String, Array[String]]?
    # @rbs @classes: Array[String]
    # @rbs @signatures: Hash[String, [String, Array[untyped]]]
    # @rbs @implementers: Hash[String, Implementers?]
    # @rbs @forwarders: Array[Forwarder]?
    # @rbs @modules: Hash[String, RBS::DefinitionBuilder?]

    # What an interface's `%a{implemented_by: ...}` annotation says: the
    # classes it names as the only objects behind a call through the
    # interface, where it is written, and the problem that keeps tydy from
    # trusting it, if any.
    Implementers = Data.define(:interface, :classes, :file, :line, :problem)

    # A method member of the project's own RBS marked
    # `%a{forwards_to: ::Owner.name}` (or `::Owner#name`): the method has no
    # body of its own and only calls the named declaration with its
    # arguments, as Active Record's relation does with a model's class
    # method. A generator that proved the forwarding writes it, and tydy
    # renames the two as one method. The problem is why tydy cannot trust
    # the mark, if any.
    Forwarder = Data.define(:decl, :source, :file, :line, :member, :problem)

    # What a class method's `%a{mailer_action: PREFIX ...}` annotation says:
    # Action Mailer answers the class-level call `Owner.name` from its own
    # method_missing by running the instance action `Owner#name`, and Rails
    # looks for the action's template under the view prefixes listed, the
    # mailer's own first. A generator that booted the app, such as
    # sigfactory, writes it; tydy never pairs the two from equal names
    # alone. problem is why tydy cannot trust it, nil when it can.
    MailerAction = Data.define(:owner, :name, :prefixes, :file, :line, :problem)

    # @rbs @fitting: Hash[String, Array[String]?]
    # @rbs @declaring_owners: Hash[[Symbol, String], Array[String]]?
    # @rbs @owners_by_interface: Hash[String, Array[String]]?

    attr_reader :env #: RBS::Environment

    # @rbs calls: Calls
    # @rbs root: String
    def self.load(calls, root) #: Hierarchy
      own = calls.signature_paths.map { File.expand_path(_1, root) }
      return new(calls.env, own, root) if calls.env
      libs = calls.targets.flat_map { Array(_1["libraries"]) }
      # The core comes by its path like the others: with a core_root, rbs adds
      # a stringio of its own unless a library was added under that name, and
      # the checker's stringio, from another copy of the gem, then declares
      # each constant twice.
      loader = RBS::EnvironmentLoader.new(core_root: nil)
      libs.each do |lib|
        next if lib["path"].nil?
        loader.add(path: Pathname(lib["path"]))
      end
      own.each { loader.add(path: Pathname(_1)) }
      new(RBS::Environment.from_loader(loader).resolve_type_names, own, root)
    end

    # @rbs env: RBS::Environment
    # @rbs own_files: Array[String]
    # @rbs root: String
    def initialize(env, own_files, root) #: void
      @env = env
      @root = root
      @own_files = own_files
      @builder = RBS::DefinitionBuilder.new(env: env)
      @ancestors = {} #: Hash[String, Array[String]]
      @signatures = {} #: Hash[String, [String, Array[untyped]]]
      @fitting = {} #: Hash[String, Array[String]?]
      @modules = {} #: Hash[String, RBS::DefinitionBuilder?]
      @implementers = {} #: Hash[String, Implementers?]
    end

    # The `%a{mailer_action: ...}` annotation on the class method `name` of
    # `owner`, or nil when no declaration of it has one.
    # @rbs owner: String
    # @rbs name: String
    def mailer_action(owner, name) #: MailerAction?
      entry = env.class_decls[RBS::TypeName.parse(owner)] or return nil
      found = [] #: Array[[untyped, String, Array[String]]]
      entry.each_decl do |decl|
        loc = decl.location
        next unless decl.respond_to?(:members) && loc
        file = File.expand_path(loc.buffer.name.to_s, @root)
        decl.members.each do |m|
          next unless m.is_a?(RBS::AST::Members::MethodDefinition) && m.name.to_s == name && %i[singleton singleton_instance].include?(m.kind)
          notes = m.annotations.filter_map { _1.string[/\Amailer_action:(.*)\z/m, 1] }
          found << [m, file, notes] unless notes.empty?
        end
      end
      return nil if found.empty?
      member, file, notes = found.first
      line = member.location&.start_line.to_i
      prefixes = notes.first.to_s.split
      at = "the mailer_action annotation of #{owner}.#{name}"
      odd = prefixes.find { !_1.match?(%r{\A[a-z0-9_]+(/[a-z0-9_]+)*\z}) }
      problem = if found.size > 1 || notes.size > 1 then "#{owner}.#{name} has more than one mailer_action annotation"
                elsif !@own_files.include?(file) then "#{at} is in a library's signature"
                elsif member.kind == :singleton_instance then "#{at} is on def self?.#{name}, which declares the instance method with it"
                elsif prefixes.empty? then "#{at} names no view prefix"
                elsif odd then "#{at} names #{odd.inspect}, which is not a view prefix"
                elsif !declares?(owner, Target.parse("#{owner}##{name}")) then "#{at} names an action, but #{owner} declares no instance method #{name}"
                end
      MailerAction.new(owner:, name:, prefixes:, file:, line:, problem:)
    rescue RBS::BaseError, StandardError => e
      MailerAction.new(owner:, name:, prefixes: [], file: "", line: 0, problem: "tydy could not read #{owner}.#{name}: #{e.message}")
    end

    # The annotation `%a{implemented_by: ::A, ::B}` on an interface, or nil
    # when the interface has none. A generator that knows every class behind
    # a generated interface, such as the includers of a module whose self
    # type it is, writes it. tydy trusts it as it trusts any other RBS, but
    # refuses one it can show is wrong: a name that is not a class, a class
    # no RBS declares or that lacks a method of the interface, and a class
    # that includes a module whose self type is the interface and is not
    # under a listed class.
    # @rbs interface: String
    def implementers(interface) #: Implementers?
      return @implementers[interface] if @implementers.key?(interface)
      @implementers[interface] = read_implementers(interface)
    end

    # Whether the RBS declares an interface of the name.
    # @rbs name: String
    def interface?(name) #: bool
      env.interface_decls.key?(RBS::TypeName.parse(name))
    end

    # Whether an interface has the method, by itself or through an interface
    # it includes.
    # @rbs interface: String
    # @rbs name: String
    def interface_answers?(interface, name) #: bool
      interface_methods(interface).include?(name)
    end

    # @rbs interface: String
    def interface_methods(interface) #: Array[String]
      @builder.build_interface(RBS::TypeName.parse(interface)).methods.keys.map(&:to_s)
    end

    # The classes whose objects answer every method of an interface, and the
    # classes and modules that answer them all themselves, as
    # `singleton(::Shop)`. The checker lets no other declared type stand
    # behind the interface. Nil when some method is one every object has, so
    # the interface says nothing of the class.
    # @rbs interface: String
    def fitting(interface) #: Array[String]?
      return @fitting[interface] if @fitting.key?(interface)
      @fitting[interface] = find_fitting(interface)
    end

    # The classes and modules that the project's own signature files give a
    # method of the name, for their objects or for themselves.
    # @rbs name: String
    def own_declarers(name) #: Array[String]
      kinds = %i[instance singleton] #: Array[:instance | :singleton]
      found = kinds.flat_map do |kind|
        declaring_owners(name, kind).select { |owner| declaring_files(owner, Target.new(owner, name, kind)).any? { @own_files.include?(_1) } }
      end
      (found | owners_by_interface(name).reject { own_files_of(_1).empty? }).sort
    end

    # Every forwards_to mark in the project's own signature files. A mark in
    # a library's file is not read: tydy changes no library, so it could not
    # rename the forwarder with its source.
    def forwarders #: Array[Forwarder]
      @forwarders ||= read_forwarders
    end

    # The first of the classes that has no method of the name and may answer
    # it in a method_missing. A test can include one helper of a page without
    # the others. A call that such a class does not answer raises before a
    # rename and after it, but a method_missing may take it.
    # @rbs classes: Array[String]
    # @rbs name: String
    # @rbs written: Array[String] -- the owners whose method_missing the project's Ruby writes
    # @rbs known: Hash[String, bool] -- whether a library's method_missing of an owner may answer the old name or the new one
    def caught_by(classes, name, written:, known:) #: String?
      classes.find do |c|
        next if answers?(c, :instance, name)
        ancestors(c, :instance).any? do |owner|
          next true if written.include?(owner)
          next known.fetch(owner) if known.key?(owner)
          declaring_files(owner, Target.new(owner, "method_missing", :instance)).any? { @own_files.include?(_1) }
        end
      end
    end

    # @rbs implementers: Implementers
    # @rbs name: String
    # @rbs written: Array[String] -- the owners the project's Ruby writes the method in
    def reached_through(implementers, name, written: []) #: Array[String]
      implementers.classes.flat_map { [_1, *below(_1)] }.uniq.filter_map { answered(_1, name, written:) }.uniq.sort
    end

    # The declaration a call of `name` reaches on the type, as #reached gives
    # it, and where that is the member of an interface the class includes, the
    # class or module that has the body. An interface says that the object
    # answers and never who does, so its member read as a method of its own
    # left the calls of the real one out of a rename. An object that is also an
    # interface, such as an unsaved record, answers with its class.
    # @rbs type: String
    # @rbs name: String
    # @rbs written: Array[String] -- the owners the project's Ruby writes the method in
    def answered(type, name, written: []) #: String?
      decl = reached_on_object(type, name) or return
      return decl unless decl.include?("#") && interface?(decl.split("#").first.to_s)
      holders = written | declaring_owners(name, :instance)
      parts = type.delete_prefix("(").delete_suffix(")").split(" & ")
      type = parts.find { !_1.split("::").last.to_s.start_with?("_") } || type if parts.size > 1
      owner = ancestors(type.sub(/\[.*\]\z/, ""), :instance).find { holders.include?(_1) }
      owner ? "#{owner}##{name}" : decl
    end

    # Every declaration that is one method with the target: the target, the
    # declarations it overrides and the ones that override it, closed over
    # the hierarchy, so a call typed to any of them may run any of them.
    # @rbs target: Target
    def family(target) #: Array[String]
      owners = [target.owner]
      loop do
        grown = owners | classes.select { |c| declares?(c, target) && !hides?(target, c) && !initialize_root?(target, c) && owners.any? { |o| related?(c, o, target.kind) } }
        break if grown.size == owners.size
        owners = grown
      end
      # The two checkers can load library declarations in different orders.
      # Keep the requested owner first and make the rest of the report stable.
      [target.owner, *owners.drop(1).sort].map { target.in(_1) }
    end

    # Kernel declarations the target hides. Kernel's instance methods are
    # private, so a call reaches them only without a receiver, and inside the
    # project's own classes the type checker types such a call to the
    # project's method. The two are not one method for a rename: only library
    # code that runs with the object as self may reach the project's method by
    # Kernel's name, which the rename takes as an assumption.
    # @rbs target: Target
    def hidden(target) #: Array[String]
      return [] unless target.kind == :instance
      HIDDEN_BY.select { |m| declares?(m, target) && hides?(target, m) && related?(target.owner, m, :instance) }.map { target.in(_1) }
    end

    # Whether every declaration of the method in the family is private, so a
    # call names it with no receiver or with `self.`.
    # @rbs target: Target
    # @rbs owners: Array[String]
    def private?(target, owners) #: bool
      owners.all? do |owner|
        type = RBS::TypeName.parse(owner)
        definition = target.kind == :singleton ? @builder.build_singleton(type) : @builder.build_instance(type)
        definition.methods[target.name.to_sym]&.accessibility == :private
      end
    rescue RBS::BaseError, StandardError
      false
    end

    # Whether `name` reaches Kernel's method on an instance of `owner`.
    # @rbs owner: String
    # @rbs name: String
    def kernel_method?(owner, name) #: bool
      definition = @builder.build_instance(RBS::TypeName.parse(owner))
      definition.methods[name.to_sym]&.defined_in.to_s == "::Kernel"
    rescue RBS::BaseError, StandardError
      false
    end

    # Family owners whose declaration of the method lives in a library, which
    # tydy does not change.
    # @rbs target: Target
    # @rbs family: Array[String]
    def outside(target, family) #: Array[String]
      family.filter_map do |decl|
        owner = decl.delete_suffix(target.separator + target.name)
        files = declaring_files(owner, target)
        decl if files.any? && files.none? { @own_files.include?(_1) }
      end
    end

    # Whether nil answers `name`: NilClass or an ancestor declares it, or
    # declares method_missing above BasicObject's, which only raises. When
    # NilClass cannot be read, nil is taken to answer anything.
    # @rbs name: String
    def nil_answers?(name) #: bool
      methods = @builder.build_instance(RBS::TypeName.parse("::NilClass")).methods
      return true if methods.key?(name.to_sym)
      missing = methods[:method_missing]
      !missing.nil? && missing.defined_in.to_s != "::BasicObject"
    rescue RBS::BaseError, StandardError
      true
    end

    # Whether an object of exactly this class raises for `name`: a class
    # that the RBS declares, with no method of the name and no hook that
    # answers for one. Rails calls action_missing for an action that is none.
    # The method_missing of Rails' lazy routes draws the routes and sends the
    # name to the same object again.
    # @rbs type: String
    # @rbs name: String
    def raises_on?(type, name) #: bool
      parsed = RBS::TypeName.parse(type)
      return false unless @builder.env.class_decl?(parsed)
      methods = @builder.build_instance(parsed).methods
      missing = methods[:method_missing]
      missing = missing.super_method while missing && missing.defined_in.to_s.start_with?("::Rails::Engine::LazyRouteSet::")
      !methods.key?(name.to_sym) && !methods.key?(:action_missing) && (missing.nil? || missing.defined_in.to_s == "::BasicObject")
    rescue RBS::BaseError, StandardError
      false
    end

    # @rbs view: String
    # @rbs owners: Array[String]
    # @rbs name: String
    def separate_view?(view, owners, name) #: bool
      return false unless classes?([view])
      type = RBS::TypeName.parse(view)
      chain = @builder.ancestor_builder.instance_ancestors(type).ancestors
      return false if chain.any? { owners.include?(_1.name.to_s) }
      !@builder.build_instance(type).methods.key?(name.to_sym)
    rescue RBS::BaseError, StandardError
      false
    end

    # Whether each of the names is a class, and none a module or unknown.
    # @rbs names: Array[String]
    def classes?(names) #: bool
      names.all? { @builder.env.class_decl?(RBS::TypeName.parse(_1)) }
    end

    # The full names of the classes that a constant in the body of `owner` may
    # name: in each body around it, and in what the owner inherits. nil where
    # one of these is a module, or an alias, whose class another text says.
    # @rbs name: String
    # @rbs owner: String
    def classes_named(name, owner) #: Array[String]?
      nesting = owner.delete_prefix("::").split("::")
      places = nesting.size.downto(0).map { nesting.take(_1).join("::") }
      places.concat(ancestors(owner, :instance).map { _1.delete_prefix("::") }) unless nesting.empty?
      found = places.uniq.map { |place| RBS::TypeName.parse("::#{[place, name].reject(&:empty?).join("::")}") }
      return if found.any? { env.module_decl?(_1) || env.class_alias_decls.key?(_1) }
      found.select { env.class_decl?(_1) }.map(&:to_s)
    end

    # The classes of what the instance method gives, and whether that can be
    # nil. nil where the RBS does not name one class for each value: a type
    # variable, an interface alone, untyped, a module, or a signature that
    # the overloads do not agree on.
    # @rbs owner: String
    # @rbs name: String
    def objects_of(owner, name) #: [Array[String], bool]?
      # A class below may give the method another type.
      types = [owner, *below(owner)].flat_map do |each|
        method = @builder.build_instance(RBS::TypeName.parse(each)).methods[name.to_sym] or return
        method.method_types.map { _1.type.return_type }
      end.uniq
      return unless types.one?
      type = types.fetch(0)
      type = type.type if (nullable = type.is_a?(RBS::Types::Optional))
      parts = type.is_a?(RBS::Types::Union) ? type.types : [type]
      nullable ||= parts.any?(RBS::Types::Bases::Nil)
      classes = parts.grep_v(RBS::Types::Bases::Nil).map do |part|
        # An object that is also an interface's is of the class beside it.
        part = part.types.grep_v(RBS::Types::Interface).then { |left| left.one? ? left.fetch(0) : part } if part.is_a?(RBS::Types::Intersection)
        return unless part.is_a?(RBS::Types::ClassInstance)
        part.name.to_s
      end
      [classes, nullable] if classes.any? && classes?(classes)
    rescue RBS::BaseError, StandardError
      nil
    end

    # The class or module whose instance method of the name an object of
    # `owner` answers with, or nil.
    # @rbs owner: String
    # @rbs name: String
    def answered_by(owner, name) #: String?
      @builder.build_instance(RBS::TypeName.parse(owner)).methods[name.to_sym]&.defined_in&.to_s
    rescue RBS::BaseError, StandardError
      nil
    end

    # The public methods that a module gives a class that includes it, and
    # method_missing, or nil when no signature declares the module, or when
    # one declares a hook that may add others: one of the first hooks on the
    # module itself, or any among its methods, which another module may be
    # extended with.
    # @rbs name: String
    # @rbs hooks: Array[Symbol]
    # @rbs every: Array[Symbol]
    def module_names(name, hooks, every) #: Array[String]?
      builder = module_builder(name) or return
      type = RBS::TypeName.parse("::#{name}")
      return if hooked?(builder, type, hooks)
      methods = builder.build_instance(type).methods
      return if every.any? { (found = methods[_1]) && !%w[::Object ::Kernel ::BasicObject].include?(found.defined_in.to_s) }
      methods.filter_map do |method, found|
        next if %w[::Object ::Kernel ::BasicObject].include?(found.defined_in.to_s)
        method.to_s if found.public? || method == :method_missing
      end
    rescue RBS::BaseError, StandardError
      nil
    end

    # The modules that the signature of a module mixes into it.
    # @rbs name: String
    def modules_behind(name) #: Array[String]
      builder = module_builder(name) or return []
      type = RBS::TypeName.parse("::#{name}")
      names = builder.ancestor_builder.instance_ancestors(type).ancestors.map(&:name) - [type]
      names.select { _1.class? && builder.env.module_decl?(_1) }.map { _1.to_s.delete_prefix("::") }
    end

    # The full names of the modules that a constant in the body of `owner` may
    # name. Ruby skips the outer module in `class App::Boot`, and the owner
    # does not say how a body was opened, so each declared one counts.
    # @rbs name: String
    # @rbs owner: String
    def modules_named(name, owner) #: Array[String]
      nesting = owner.delete_prefix("::").split("::")
      nesting.size.downto(0).map { [*nesting.take(_1), name].join("::") }.select { module_builder(_1) }
    end

    # Whether the signature of a module declares an instance method, public
    # or not, that is no method of every object.
    # @rbs name: String
    # @rbs method: String
    def instance_member?(name, method) #: bool
      builder = module_builder(name) or return false
      found = builder.build_instance(RBS::TypeName.parse("::#{name}")).methods[method.to_sym]
      !found.nil? && !%w[::Object ::Kernel ::BasicObject].include?(found.defined_in.to_s)
    rescue RBS::BaseError, StandardError
      false
    end

    # Whether a module answers a method on itself that is its own, and not
    # one that every module or every object has.
    # @rbs name: String
    # @rbs method: String
    def own_singleton?(name, method) #: bool
      builder = module_builder(name) or return false
      found = builder.build_singleton(RBS::TypeName.parse("::#{name}")).methods[method.to_sym]
      !found.nil? && !%w[::Module ::Object ::Kernel ::BasicObject].include?(found.defined_in.to_s)
    rescue RBS::BaseError, StandardError
      false
    end

    # Whether every object has the method from Kernel, as `format` or `puts`.
    # @rbs method: String
    def kernel?(method) #: bool
      @builder.build_instance(RBS::TypeName.parse("::Object")).methods[method.to_sym]&.defined_in.to_s == "::Kernel"
    rescue RBS::BaseError, StandardError
      false
    end

    # The signatures that declare a module. Where the project loads none for
    # a library of Ruby's own, the ones that RBS ships say it.
    # @rbs name: String
    def module_builder(name) #: RBS::DefinitionBuilder?
      return @modules[name] if @modules.key?(name)
      type = RBS::TypeName.parse("::#{name}")
      @modules[name] = @builder.env.module_decl?(type) ? @builder : shipped(name)&.then { _1 if _1.env.module_decl?(type) }
    rescue RBS::BaseError, StandardError
      nil
    end

    # @rbs builder: RBS::DefinitionBuilder
    # @rbs type: RBS::TypeName
    # @rbs hooks: Array[Symbol]
    def hooked?(builder, type, hooks) #: bool
      methods = builder.build_singleton(type).methods
      hooks.any? { !%w[::Module ::BasicObject].include?(methods[_1]&.defined_in.to_s) }
    end

    # The signatures RBS ships for the library of Ruby's own whose name is
    # the module's, such as `fileutils`.
    # @rbs name: String
    def shipped(name) #: RBS::DefinitionBuilder?
      loader = RBS::EnvironmentLoader.new
      return unless loader.has_library?(library: name.downcase, version: nil)
      loader.add(library: name.downcase, version: nil)
      RBS::DefinitionBuilder.new(env: RBS::Environment.from_loader(loader).resolve_type_names)
    end

    # Whether a family owner already answers to `name`, declared or inherited.
    # @rbs owner: String
    # @rbs kind: :instance | :singleton
    # @rbs name: String
    def answers?(owner, kind, name) #: bool
      type = RBS::TypeName.parse(owner)
      definition = kind == :singleton ? @builder.build_singleton(type) : @builder.build_instance(type)
      definition.methods.key?(name.to_sym)
    rescue RBS::BaseError, StandardError
      false
    end

    # An included interface can require an implementation even when
    # there is no method declaration in the class's own signature.
    # @rbs target: Target
    def requires_definition?(target) #: bool
      type = RBS::TypeName.parse(target.owner)
      definition = target.kind == :singleton ? @builder.build_singleton(type) : @builder.build_instance(type)
      method = definition.methods[target.name.to_sym]
      return false if target.kind == :singleton && target.name == "new" && !declares_itself?(target.owner, target)
      method&.implemented_in == type
    end

    # The own signature files that declare `owner`.
    # @rbs owner: String
    def own_files_of(owner) #: Array[String]
      entry = env.class_decls[RBS::TypeName.parse(owner)] or return []
      files = [] #: Array[String]
      entry.each_decl do |d|
        loc = d.location
        files << File.expand_path(loc.buffer.name.to_s, @root) if loc
      end
      files.select { @own_files.include?(_1) }.uniq
    end

    # The text and the declarations of one of the project's signature
    # files, parsed once for every plan that reads it: `refs --each` plans
    # many methods on one hierarchy, and a generated signature file of an
    # app can hold thousands of lines.
    # @rbs full: String
    def signature(full) #: [String, Array[untyped]]
      @signatures[full] ||= begin
        text = File.binread(full)
        _, _, decls = RBS::Parser.parse_signature(RBS::Buffer.new(name: Pathname(full), content: text))
        [text, decls]
      end
    end

    # The names of the classes and modules a class answers through, as an
    # instance or as a class.
    # @rbs name: String
    # @rbs kind: :instance | :singleton
    def ancestors(name, kind) #: Array[String]
      @ancestors["#{kind}:#{name}"] ||= begin
        lookup_chain(name, kind)&.map(&:first) || [name]
      end
    end

    # A class method can also come from an extended module or Class itself.
    # @rbs name: String
    # @rbs kind: :instance | :singleton
    def lookup_chain(name, kind) #: Array[[String, :instance | :singleton]]?
      type = RBS::TypeName.parse(name)
      list = kind == :singleton ? @builder.ancestor_builder.singleton_ancestors(type) : @builder.ancestor_builder.instance_ancestors(type)
      list.ancestors.map do |entry|
        [entry.name.to_s, entry.is_a?(RBS::Definition::Ancestor::Singleton) ? :singleton : :instance]
      end
    rescue RBS::BaseError, StandardError
      nil
    end

    # Whether the RBS declares a class or a module of the name.
    # @rbs name: String
    def known?(name) #: bool
      classes.include?(name)
    end

    # Whether an instance of `name` is an instance of `ancestor`.
    # @rbs name: String
    # @rbs ancestor: String
    def under?(name, ancestor) #: bool
      ancestors(name, :instance).include?(ancestor)
    end

    # Every class below `owner`, not `owner` itself. They are read from one
    # table, since an interface of a view asks for many of them.
    # @rbs owner: String
    def below(owner) #: Array[String]
      table = @below
      unless table
        table = @below = {} #: Hash[String, Array[String]]
        classes.each { |name| ancestors(name, :instance).uniq.each { |above| (table[above] ||= []) << name unless above == name } }
      end
      table.fetch(owner, []).dup
    end

    # Whether `owner` resolves instance method `name` to a different defining
    # module than `base_owner` does. Returns true conservatively when either
    # definition cannot be built.
    # @rbs owner: String
    # @rbs name: Symbol
    # @rbs base_owner: String
    def overrides?(owner, name, base_owner) #: bool
      base_def = @builder.build_instance(RBS::TypeName.parse(base_owner)).methods[name]
      sub_def = @builder.build_instance(RBS::TypeName.parse(owner)).methods[name]
      return true if base_def.nil? || sub_def.nil?
      sub_def.defined_in != base_def.defined_in
    rescue RBS::BaseError, StandardError
      true
    end

    # The declaration a call of `name` reaches on a receiver of the type a
    # checker printed, as `::Owner#name` or `::Owner.name`, or nil unless the
    # type is one class or module, or its singleton, that answers the name.
    # A union, an interface, a type variable, and untyped give nil.
    # @rbs type: String
    # @rbs name: String
    def reached(type, name) #: String?
      singleton = type[/\Asingleton\((::[\w:]+)\)\z/, 1]
      owner = singleton || type[/\A(::[\w:]+)(?:\[.*\])?\z/, 1]
      return unless owner && !owner.split("::").last.start_with?("_")
      typename = RBS::TypeName.parse(owner)
      definition = singleton ? @builder.build_singleton(typename) : @builder.build_instance(typename)
      method = definition.methods[name.to_sym]
      # An extension gives the class a module instance method. The
      # module singleton of the same name is a different declaration.
      separator = "#"
      if singleton && method
        return if method.alias_of || method.defs.empty?
        kinds = method.defs.map do |definition|
          member = definition.member
          member.kind if member.is_a?(RBS::AST::Members::MethodDefinition) && definition.defined_in == method.defined_in
        end.uniq
        separator = { singleton: ".", instance: "#" }[kinds.fetch(0) || :none] if kinds.one?
        return unless kinds.one? && separator
      end
      method && "#{method.defined_in}#{separator}#{name}"
    rescue RBS::BaseError, StandardError
      nil
    end

    # The declaration a call of `name` reaches on an object of the type a
    # checker printed, as #reached gives it, and also through an
    # intersection of one class with interfaces, such as `(::Order &
    # ::Order::_Unsaved)`: the object is an instance of that class, so the
    # class answers the name. When an interface of the intersection also
    # declares the name, the checker could mean either, so nil.
    # @rbs type: String
    # @rbs name: String
    def reached_on_object(type, name) #: String?
      parts = type.delete_prefix("(").delete_suffix(")").split(" & ")
      return reached(type, name) if parts.size == 1 || type.match?(/[|\[\]]/)
      interfaces, classes = parts.partition { _1.split("::").last.to_s.start_with?("_") }
      return unless classes.size == 1 && parts.all? { _1.match?(/\A(::[A-Z_]\w*)+\z/) }
      return if interfaces.any? { @builder.build_interface(RBS::TypeName.parse(_1)).methods.key?(name.to_sym) }
      reached(classes.fetch(0), name)
    rescue RBS::BaseError, StandardError
      nil
    end

    # Calls can name an interface declaration. Its overload annotations
    # live on the interface itself, even when a class includes it.
    # @rbs target: Target
    def lookup_definition(target) #: RBS::Definition
      owner = RBS::TypeName.parse(target.owner)
      return @builder.build_interface(owner) if interface?(target.owner)
      target.kind == :singleton ? @builder.build_singleton(owner) : @builder.build_instance(owner)
    end

    # Core RBS can write E rather than E? for a lookup that returns nil
    # when the element is missing. The annotation belongs to an overload.
    # @rbs declaration: String
    # @rbs count: Integer?
    def implicit_nil?(declaration, count) #: bool
      target = Target.parse(declaration)
      definition = lookup_definition(target)
      method = definition.methods[target.name.to_sym] or return false
      method.defs.any? do |entry|
        next false unless entry.overload_annotations.any? { _1.string == "implicitly-returns-nil" }
        fn = entry.type.type
        next true unless count && fn.is_a?(RBS::Types::Function)
        least = fn.required_positionals.size + fn.trailing_positionals.size
        count >= least && (!!fn.rest_positionals || count <= least + fn.optional_positionals.size)
      end
    rescue RBS::BaseError, ArgumentError
      false
    end

    # Whether an unknown input can choose between different results.
    # Two overloads for different argument counts cannot compete at a
    # call that spells out all its positional arguments.
    # @rbs declaration: String
    # @rbs count: Integer?
    # @rbs keyword_result: String? -- the result reported for a call with a named keyword
    def different_results?(declaration, count, keyword_result: nil) #: bool
      target = Target.parse(declaration)
      definition = lookup_definition(target)
      method = definition.methods[target.name.to_sym] or return true
      results = method.method_types.filter_map do |overload|
        fn = overload.type
        # A named keyword cannot disappear. In Ruby it can instead
        # become a positional hash, so keep every overload that takes
        # either kind of argument, including optional arguments.
        next if keyword_result && fn.is_a?(RBS::Types::Function) && takes_nothing?(fn)
        if count && fn.is_a?(RBS::Types::Function)
          least = fn.required_positionals.size + fn.trailing_positionals.size
          next if count < least || (!fn.rest_positionals && count > least + fn.optional_positionals.size)
        end
        fn.return_type.to_s
      end
      if keyword_result && method.method_types.map { _1.type.return_type.to_s }.uniq.size > 1
        # Removing the only type the checker actually chose cannot
        # justify using that choice on the next call.
        return true unless results.include?(keyword_result) || results.any? { |result| "(#{result})" == keyword_result }
      end
      results.uniq.size > 1
    rescue StandardError
      true
    end

    # @rbs fn: RBS::Types::Function
    def takes_nothing?(fn) #: bool
      fn.required_positionals.empty? && fn.optional_positionals.empty? && fn.trailing_positionals.empty? &&
        !fn.rest_positionals && fn.required_keywords.empty? && fn.optional_keywords.empty? && !fn.rest_keywords
    end

    # The classes of the one value that a method hands its block, on a
    # receiver of the type a checker printed: `["::Item"]` for `map` on
    # `::Array[::Item]`. Nil when a block of an overload takes another
    # number of values, or a value that is not known to be of a class: a
    # symbol's proc would send the name to something else, or with
    # arguments.
    # @rbs type: String
    # @rbs name: String
    def yielded(type, name) #: Array[String]?
      receiver = RBS::Parser.parse_type(type) or return
      # An override can change the object passed to the block even
      # when the checker resolves the iterator to its parent.
      if receiver.is_a?(RBS::Types::ClassInstance)
        owner = receiver.name.to_s
        return if below(owner).any? { overrides?(_1, name.to_sym, owner) }
      end
      definition =
        case receiver
        when RBS::Types::ClassInstance then @builder.build_instance(receiver.name)
        when RBS::Types::ClassSingleton then @builder.build_singleton(receiver.name)
        else return
        end
      args = receiver.is_a?(RBS::Types::ClassInstance) ? receiver.args : [] #: Array[RBS::Types::t]
      params = args.empty? ? [] : definition.type_params #: Array[Symbol]
      return unless params.size == args.size
      blocks = definition.methods[name.to_sym]&.method_types&.filter_map(&:block)
      return if blocks.nil? || blocks.empty?
      blocks.flat_map do |block|
        fn = block.type
        return unless fn.is_a?(RBS::Types::Function) && fn.required_positionals.size == 1 && fn.each_param.count == 1
        value = fn.required_positionals.fetch(0).type.sub(RBS::Substitution.build(params, args))
        value = receiver if value.is_a?(RBS::Types::Bases::Self)
        parts = value.is_a?(RBS::Types::Union) ? value.types : [value]
        return unless parts.all? { _1.is_a?(RBS::Types::ClassInstance) || _1.is_a?(RBS::Types::ClassSingleton) }
        parts.map(&:to_s)
      end.uniq
    rescue RBS::BaseError, StandardError
      nil
    end

    # Whether the class's own declaration, not an ancestor's, has the method.
    # @rbs owner: String
    # @rbs target: Target
    def declares_itself?(owner, target) #: bool
      declares?(owner, target)
    end

    # Each interface of the project's own signature files that declares the
    # instance method `name`: the interface, its file, and the member.
    # @rbs name: String
    def interface_members(name) #: Array[[String, String, untyped]]
      env.interface_decls.filter_map do |type, entry|
        decl = entry.decl
        loc = decl.location or next
        file = File.expand_path(loc.buffer.name.to_s, @root)
        next unless @own_files.include?(file)
        member = decl.members.find { _1.is_a?(RBS::AST::Members::MethodDefinition) && _1.name.to_s == name } or next
        [type.to_s, file, member]
      end
    end

    private

    # Building the definition of every class of a Rails app takes 8 to 25
    # seconds, so the declarations pick the few that can fit first.
    # @rbs interface: String
    def find_fitting(interface) #: Array[String]?
      names = @builder.build_interface(RBS::TypeName.parse(interface)).methods.keys.map(&:to_s)
      return if names.empty? || names.all? { answers?("::Object", :instance, _1) }
      wanted = names.reject { answers?("::Object", :instance, _1) }
      owners = wanted.map { declaring_owners(_1, :instance) | owners_by_interface(_1) }.min_by(&:size) || []
      objects = owners.flat_map { [_1, *below(_1)] }.uniq.select { class?(_1) && fits?(_1, :instance, names) }
      own = wanted.reject { answers?("::Class", :instance, _1) }
      return objects.sort if own.empty?
      holders = own.map { declaring_owners(_1, :singleton) | declaring_owners(_1, :instance) | owners_by_interface(_1) }.min_by(&:size) || []
      themselves = classes.select { |c| holders.include?(c) || ancestors(c, :singleton).any? { holders.include?(_1) } }
      objects.sort + themselves.select { fits?(_1, :singleton, names) }.sort.map { "singleton(#{_1})" }
    end

    # @rbs name: String
    def class?(name) #: bool
      env.class_decls[RBS::TypeName.parse(name)].is_a?(RBS::Environment::ClassEntry)
    end

    # @rbs name: String
    # @rbs kind: :instance | :singleton
    def declaring_owners(name, kind) #: Array[String]
      index = @declaring_owners ||= begin
        kinds = %i[instance singleton] #: Array[:instance | :singleton]
        found = {} #: Hash[[Symbol, String], Array[String]]
        env.class_decls.each do |type, entry|
          entry.each_decl do |decl|
            next unless decl.respond_to?(:members)
            kinds.each do |k|
              decl.members.each { |m| member_names(m, k).each { |n| (found[[k, n]] ||= []) << type.to_s } }
            end
          end
        end
        found.transform_values(&:uniq)
      end
      index.fetch([kind, name], [])
    end

    # The classes and modules that have the method from an interface they
    # include or extend, as a generator writes what a record answers.
    # @rbs name: String
    def owners_by_interface(name) #: Array[String]
      index = @owners_by_interface ||= begin
        found = {} #: Hash[String, Array[String]]
        env.class_decls.each do |type, entry|
          entry.each_decl do |decl|
            next unless decl.respond_to?(:members)
            decl.members.each do |m|
              next unless (m.is_a?(RBS::AST::Members::Include) || m.is_a?(RBS::AST::Members::Extend)) && m.name.interface?
              (found[m.name.to_s] ||= []) << type.to_s
            end
          end
        end
        found.transform_values(&:uniq)
      end
      index.filter_map { |interface, owners| owners if interface_answers?(interface, name) }.flatten.uniq
    end

    # A class meets an interface only through its public methods.
    # @rbs owner: String
    # @rbs kind: :instance | :singleton
    # @rbs names: Array[String]
    def fits?(owner, kind, names) #: bool
      type = RBS::TypeName.parse(owner)
      methods = (kind == :singleton ? @builder.build_singleton(type) : @builder.build_instance(type)).methods
      names.all? { methods[_1.to_sym]&.accessibility == :public }
    end

    def read_forwarders #: Array[Forwarder]
      found = [] #: Array[[String, Array[String], String, Integer, untyped]]
      env.class_decls.each do |type, entry|
        entry.each_decl do |decl|
          loc = decl.location or next
          next unless decl.respond_to?(:members)
          file = File.expand_path(loc.buffer.name.to_s, @root)
          next unless @own_files.include?(file)
          decl.members.each do |m|
            next unless m.is_a?(RBS::AST::Members::MethodDefinition)
            notes = m.annotations.filter_map { _1.string[/\Aforwards_to:(.*)\z/m, 1]&.strip }
            next if notes.empty?
            separator = m.kind == :singleton ? "." : "#"
            found << ["#{type}#{separator}#{m.name}", notes, file, m.location&.start_line.to_i, m]
          end
        end
      end
      sources = found.to_h { [_1[0], _1[1].first.to_s] }
      found.map do |decl, notes, file, line, member|
        source = notes.first.to_s
        source = "::#{source}" if source.match?(/\A[A-Z]/)
        Forwarder.new(decl:, source:, file:, line:, member:, problem: forwarder_problem(decl, notes, source, member, sources))
      end
    rescue RBS::BaseError, StandardError
      []
    end

    # @rbs decl: String
    # @rbs notes: Array[String]
    # @rbs source: String
    # @rbs member: untyped
    # @rbs sources: Hash[String, String]
    def forwarder_problem(decl, notes, source, member, sources) #: String?
      return "#{decl} has more than one forwards_to annotation" if notes.size > 1
      return "#{decl} is a module function, and its forwards_to annotation cannot say which of the two forwards" if member.kind == :singleton_instance
      parsed = source.match(/\A((?:::[A-Z]\w*)+)([#.])([^#.\s]+)\z/)
      return "the forwards_to annotation of #{decl} names #{source.inspect}, which is not a method as ::Owner.name or ::Owner#name" unless parsed
      owner, separator, name = parsed[1].to_s, parsed[2].to_s, parsed[3].to_s
      return "#{decl} forwards to #{source}, which has another name" unless name == member.name.to_s
      return "#{decl} forwards to itself" if source == decl
      return "#{decl} forwards to #{source}, which no RBS declares" unless answers?(owner, separator == "." ? :singleton : :instance, name)
      return "#{decl} forwards to #{source}, which forwards again; tydy follows one step only" if sources.key?(source)
      nil
    end

    # @rbs interface: String
    def read_implementers(interface) #: Implementers?
      entry = env.interface_decls[RBS::TypeName.parse(interface)] or return nil
      decl = entry.decl
      notes = decl.annotations.filter_map { _1.string[/\Aimplemented_by:(.*)\z/m, 1] }
      # Rails gives a helper module to the view of every controller, so a
      # list on each helper would repeat every view class.
      includers = decl.annotations.any? { _1.string == "implemented_by_includers" }
      return nil if notes.empty? && !includers
      file = decl.location ? File.expand_path(decl.location.buffer.name.to_s, @root) : ""
      line = decl.location&.start_line.to_i
      found = ->(classes, problem) { Implementers.new(interface:, classes:, file:, line:, problem:) }
      return found.([], "#{interface} has more than one implemented_by annotation") if notes.size > 1
      return found.([], "#{interface} has both an implemented_by and an implemented_by_includers annotation") if includers && notes.any?
      if includers
        classes = includers_of(self_typed(interface))
        return found.([], "the implemented_by_includers annotation of #{interface} names no class: no class of the RBS includes a module whose self type it is") if classes.empty?
        return found.(classes, nil)
      end
      names = notes.first.to_s.split(",").map(&:strip)
      odd = names.find { !_1.match?(/\A(::)?[A-Z]\w*(::[A-Z]\w*)*\z/) }
      return found.([], "the implemented_by annotation of #{interface} names #{odd.inspect}, which is not a class name") if odd
      return found.([], "the implemented_by annotation of #{interface} names no class") if names.empty?
      classes = names.map { _1.start_with?("::") ? _1 : "::#{_1}" }.uniq
      found.(classes, implementers_problem(interface, classes))
    rescue RBS::BaseError, StandardError => e
      Implementers.new(interface:, classes: [], file: "", line: 0, problem: "tydy could not read the interface #{interface}: #{e.message}")
    end

    # @rbs interface: String
    # @rbs classes: Array[String]
    def implementers_problem(interface, classes) #: String?
      classes.each do |c|
        entry = env.class_decls[RBS::TypeName.parse(c)]
        return "the implemented_by annotation of #{interface} lists #{c}, which no RBS declares as a class" unless entry.is_a?(RBS::Environment::ClassEntry)
      end
      missing = unanswered(interface, classes)
      return "the implemented_by annotation of #{interface} lists #{missing}" if missing
      modules = self_typed(interface)
      includers_of(modules).each do |c|
        next if classes.any? { c == _1 || under?(c, _1) }
        mod = modules.find { under?(c, _1) } or next
        return "#{c} includes #{mod}, whose self type is #{interface}, and the implemented_by annotation does not list it"
      end
      nil
    end

    # The first class that lacks a method of the interface, with the method.
    # @rbs interface: String
    # @rbs classes: Array[String]
    def unanswered(interface, classes) #: String?
      members = interface_methods(interface).sort
      classes.each do |c|
        missing = members.find { !answers?(c, :instance, _1) }
        return "#{c}, which has no method #{missing} that #{interface} declares" if missing
      end
      nil
    end

    # The modules whose self type is the interface.
    # @rbs interface: String
    def self_typed(interface) #: Array[String]
      env.class_decls.filter_map do |name, entry|
        next unless entry.is_a?(RBS::Environment::ModuleEntry)
        name.to_s if entry.each_decl.any? { |d| d.respond_to?(:self_types) && d.self_types.any? { _1.name.to_s == interface } }
      end
    end

    # The classes of the RBS that have one of the modules.
    # @rbs modules: Array[String]
    def includers_of(modules) #: Array[String]
      env.class_decls.filter_map do |name, entry|
        next unless entry.is_a?(RBS::Environment::ClassEntry)
        name.to_s if modules.any? { under?(name.to_s, _1) }
      end
    end

    HIDDEN_BY = ["::Kernel"].freeze #: Array[String]
    INITIALIZE_ROOTS = ["::BasicObject", "::Object"].freeze #: Array[String]

    # @rbs target: Target
    # @rbs owner: String
    def hides?(target, owner) #: bool
      HIDDEN_BY.include?(owner) && !HIDDEN_BY.include?(target.owner)
    end

    # BasicObject#initialize is inherited by every class, so closing over it
    # would merge every unrelated class's initializer into one family.
    # @rbs target: Target
    # @rbs owner: String
    def initialize_root?(target, owner) #: bool
      target.kind == :instance && target.name == "initialize" &&
        INITIALIZE_ROOTS.include?(owner) && !INITIALIZE_ROOTS.include?(target.owner)
    end

    def classes #: Array[String]
      @classes ||= env.class_decls.keys.map(&:to_s)
    end

    # @rbs a: String
    # @rbs b: String
    # @rbs kind: :instance | :singleton
    def related?(a, b, kind) #: bool
      ancestors(a, kind).include?(b) || ancestors(b, kind).include?(a)
    end


    # @rbs owner: String
    # @rbs target: Target
    def declares?(owner, target) #: bool
      declaring_files(owner, target).any?
    end

    # @rbs owner: String
    # @rbs target: Target
    def declaring_files(owner, target) #: Array[String]
      entry = env.class_decls[RBS::TypeName.parse(owner)] or return []
      files = [] #: Array[String]
      entry.each_decl do |decl|
        next unless decl.respond_to?(:members)
        hit = decl.members.any? { member_names(_1, target.kind).include?(target.name) }
        loc = decl.location
        files << File.expand_path(loc.buffer.name.to_s, @root) if hit && loc
      end
      files
    end

    # The method names a member declares, for one kind.
    # @rbs member: untyped
    # @rbs kind: :instance | :singleton
    def member_names(member, kind) #: Array[String]
      case member
      when RBS::AST::Members::MethodDefinition
        kinds = member.kind == :singleton_instance ? %i[instance singleton] : [member.kind]
        kinds.include?(kind) ? [member.name.to_s] : []
      when RBS::AST::Members::AttrReader, RBS::AST::Members::AttrWriter, RBS::AST::Members::AttrAccessor
        return [] unless (member.kind == :singleton) == (kind == :singleton)
        names = [] #: Array[String]
        names << member.name.to_s unless member.is_a?(RBS::AST::Members::AttrWriter)
        names << "#{member.name}=" unless member.is_a?(RBS::AST::Members::AttrReader)
        names
      when RBS::AST::Members::Alias
        (member.kind == kind) ? [member.new_name.to_s, member.old_name.to_s] : []
      else
        []
      end
    end
  end
end
