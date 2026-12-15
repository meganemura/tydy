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
    # @rbs @classes: Array[String]
    # @rbs @signatures: Hash[String, [String, Array[untyped]]]

    attr_reader :env #: RBS::Environment

    # @rbs calls: Calls
    # @rbs root: String
    def self.load(calls, root) #: Hierarchy
      own = calls.signature_paths.map { File.expand_path(_1, root) }
      return new(calls.env, own, root) if calls.env
      libs = calls.targets.flat_map { Array(_1["libraries"]) }
      core = libs.find { _1["name"] == "core" }&.dig("path")
      loader = RBS::EnvironmentLoader.new(core_root: core ? Pathname(core) : nil)
      libs.each do |lib|
        next if lib["name"] == "core" || lib["path"].nil?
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
        type = RBS::TypeName.parse(name)
        list = kind == :singleton ? @builder.ancestor_builder.singleton_ancestors(type) : @builder.ancestor_builder.instance_ancestors(type)
        list.ancestors.map { _1.name.to_s }
      rescue RBS::BaseError, StandardError
        [name]
      end
    end

    # Whether an instance of `name` is an instance of `ancestor`.
    # @rbs name: String
    # @rbs ancestor: String
    def under?(name, ancestor) #: bool
      ancestors(name, :instance).include?(ancestor)
    end

    # Every class below `owner`, not `owner` itself.
    # @rbs owner: String
    def below(owner) #: Array[String]
      classes.select { _1 != owner && under?(_1, owner) }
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
      method && "#{method.defined_in}#{singleton ? "." : "#"}#{name}"
    rescue RBS::BaseError, StandardError
      nil
    end

    # Whether the class's own declaration, not an ancestor's, has the method.
    # @rbs owner: String
    # @rbs target: Target
    def declares_itself?(owner, target) #: bool
      declares?(owner, target)
    end

    private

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
