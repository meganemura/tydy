# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Parse inline use directives and build the same ordered map used by RBS.
  module TypeImports
    module_function

    # @rbs body: String
    def inline_source(body) #: String?
      body[/\A#[ \t]*@rbs[ \t]+(use\b.*)/m, 1]
    end

    # @rbs source: String
    def parse_inline(source) #: RBS::AST::Directives::Use?
      _, directives, declarations = RBS::Parser.parse_signature(source)
      directive = directives.first
      directive if directives.one? && directive.is_a?(RBS::AST::Directives::Use) && declarations.empty?
    end

    # @rbs env: RBS::Environment
    def table(env) #: RBS::Environment::UseMap::Table
      table = RBS::Environment::UseMap::Table.new
      table.known_types.merge(env.class_decls.keys)
      table.known_types.merge(env.class_alias_decls.keys)
      table.known_types.merge(env.type_alias_decls.keys)
      table.known_types.merge(env.interface_decls.keys)
      table
    end

    # @rbs uses: Array[RBS::AST::Directives::Use]
    # @rbs table: RBS::Environment::UseMap::Table
    def map(uses, table) #: RBS::Environment::UseMap
      map = RBS::Environment::UseMap.new(table: table)
      uses.each { |directive| directive.clauses.each { map.build_map(_1) } }
      map
    end

    # Resolve the whole owner path, including alias prefixes. The leaf is
    # kept even when its declaration does not exist yet.
    # @rbs name: RBS::TypeName
    # @rbs resolver: RBS::Resolver::TypeNameResolver
    def target(name, resolver) #: RBS::TypeName
      name = name.absolute!
      namespace = name.namespace
      if !namespace.empty? && (owner = resolver.resolve_namespace(namespace.to_type_name, context: nil))
        RBS::TypeName.new(namespace: owner.to_namespace, name: name.name)
      else
        name
      end
    end
  end
end
