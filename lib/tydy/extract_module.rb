# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Public methods moved from a class to a new module that the class
  # includes, in a file of its own beside the class's file, with their
  # comments and their signatures. The module's RBS takes the class as its
  # self type, so a call in a body still reaches what it reached. Calls stay
  # as they are: an instance of the class answers each name through the
  # module. The body runs with the same self, so only what it names by place
  # can change: a constant it resolves through the class's nesting, an
  # instance variable, which the module's RBS would have to declare again,
  # and a super. Those refuse it. A private call the module's self type
  # does not allow is a diagnostic in the check after the write, which puts
  # the files back.
  class ExtractModule
    # @rbs @renames: Array[Rename]
    # @rbs @source: Source
    # @rbs @hierarchy: Hierarchy
    # @rbs @checked: Array[String]
    # @rbs @defs: Array[[Rename, Prism::DefNode]]
    # @rbs @members: Array[RBS::AST::Members::MethodDefinition]
    # @rbs @body: Prism::ClassNode?
    # @rbs @path: String
    # @rbs @namespace: Array[String]
    # @rbs @needs: Array[String]
    # @rbs @interface: Array[String]

    attr_reader :owner #: String
    attr_reader :name #: String
    attr_reader :edits #: Array[Rename::Edit]
    attr_reader :blockers #: Array[Rename::Blocker]
    attr_reader :created #: Hash[String, String]

    # @rbs renames: Array[Rename]
    # @rbs calls: Calls
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs name: String
    def initialize(renames, calls, source, hierarchy, name:) #: void
      @renames = renames
      @source = source
      @hierarchy = hierarchy
      @checked = calls.ruby_paths - calls.untyped_paths
      @owner = renames.first&.target&.owner.to_s
      @namespace = @owner.delete_prefix("::").split("::")[0...-1].to_a
      @name = ["", *@namespace, name].join("::")
      @edits = []
      @blockers = []
      @created = {}
      @defs = []
      @members = []
      @path = ""
      @needs = []
      @interface = []
      plan(name)
      @blockers = @blockers.uniq
    end

    def ok? #: bool
      blockers.empty?
    end

    # What the check after the write reads as the same method: each moved
    # method in the module is the class's method it was.
    def equivalents #: Hash[String, String]
      map = @renames.to_h { ["#{@name}##{_1.target.name}", _1.target.to_s] }
      interface = ["", *@namespace, interface_name].join("::")
      @needs.each { map["#{interface}##{_1}"] = "#{@owner}##{_1}" }
      map
    end

    # The calls the write adds: the include, and the require of the new
    # file where the project does not autoload it.
    def added #: Hash[String, Integer]
      counts = { ["call", "include", ["::Module#include"]].to_s => 1 } #: Hash[String, Integer]
      counts[["call", "require_relative", ["::Kernel#require_relative"]].to_s] = 1 if edits.any? { _1.why == "require" }
      counts
    end

    # Writes the edits and the new files, and gives back each changed
    # file's text before them; a new file has none.
    def write #: Hash[String, String?]
      before = {} #: Hash[String, String?]
      edits.group_by(&:path).each do |file, list|
        full = File.join(@source.root, file)
        text = File.binread(full)
        before[file] = text
        out = text.dup
        list.sort_by { [-_1.from, -_1.to] }.each { |e| out[e.from...e.to] = e.text }
        File.binwrite(full, out)
      end
      created.each do |file, text|
        before[file] = nil
        File.binwrite(File.join(@source.root, file), text)
      end
      before
    end

    # @rbs before: Hash[String, String?]
    def put_back(before) #: void
      before.each do |file, text|
        full = File.join(@source.root, file)
        text ? File.binwrite(full, text) : File.delete(full)
      end
    end

    private

    # @rbs simple: String
    def plan(simple) #: void
      return refuse("", 0, "#{simple} is not a constant name", "name the module like Pricing") unless simple.match?(/\A[A-Z]\w*\z/)
      return refuse("", 0, "extract-module takes instance methods of one class") unless @renames.all? { _1.target.kind == :instance && _1.target.owner == @owner }
      return unless namespace_modules? && name_free?
      @renames.each { check_method(_1) }
      return unless ok?
      return unless find_body && find_members
      @renames.each { body_stays?(_1) }
      return unless ok? && self_interface
      plan_ruby
      plan_signatures
    end

    # The module is written nested in the class's namespace, so each part of
    # it must be a module: a class there would be reopened without its
    # superclass before its own file says it.
    def namespace_modules? #: bool
      @namespace.each_index do |i|
        part = "::" + @namespace[0..i].to_a.join("::")
        decl = @hierarchy.env.class_decls[RBS::TypeName.parse(part)]&.primary_decl
        return !!refuse("", 0, "#{part.delete_prefix('::')} is a class, and the module is written inside it", "extract by hand") unless decl.is_a?(RBS::AST::Declarations::Module)
      end
      true
    end

    def name_free? #: bool
      type = RBS::TypeName.parse(@name)
      env = @hierarchy.env
      if env.class_decls.key?(type) || env.constant_decls.key?(type) || env.class_alias_decls.key?(type)
        return !!refuse("", 0, "#{short(@name)} already exists", "choose another name")
      end
      true
    end

    # @rbs rename: Rename
    def check_method(rename) #: void
      target = rename.target
      if rename.family.size > 1
        names = rename.family.first(3).join(", ") + (rename.family.size > 3 ? ", and #{rename.family.size - 3} more" : "")
        return refuse("", 0, "#{names} are one method: it overrides or is overridden", "extract a method that nothing overrides")
      end
      return refuse("", 0, "#{target} is private or protected", "extract public methods") unless public?(target)
      rename.edits.select { _1.why == "member" }.each { refuse(_1.path, line_of(_1), "#{target.name} is also a member, which the module does not carry") }
      defs = rename.edits.select { _1.why == "def" }
      return refuse("", 0, "#{target} has no def in the project") if defs.empty?
      return refuse("", 0, "#{target} has #{defs.size} defs") if defs.size > 1
      found = defs.fetch(0)
      node = nil #: Prism::DefNode?
      @source.each_visit(found.path) do |visit|
        n = visit.node
        node = n if n.is_a?(Prism::DefNode) && n.name_loc.start_offset == found.from
      end
      return refuse(found.path, line_of(found), "the def is not a plain def") unless node
      return refuse(found.path, line_of(found), "all the defs must be in one file") unless @path.empty? || @path == found.path
      @path = found.path
      @defs << [rename, node]
    end

    # @rbs target: Target
    def public?(target) #: bool
      definition = @hierarchy.env.class_decls[RBS::TypeName.parse(target.owner)] or return false
      builder = RBS::DefinitionBuilder.new(env: @hierarchy.env)
      builder.build_instance(definition.name).methods[target.name.to_sym]&.accessibility == :public
    rescue RBS::BaseError
      false
    end

    # The class body that holds every def among its own statements.
    def find_body #: bool?
      unless @checked.include?(@path)
        return refuse(@path, 0, "the type checker does not read #{@path}")
      end
      @source.each_visit(@path) do |visit|
        node = visit.node
        next unless node.is_a?(Prism::ClassNode) && qualified(visit.owner, node) == @owner
        statements = node.body.is_a?(Prism::StatementsNode) ? node.body.body : [] #: Array[Prism::Node]
        @body = node if @defs.all? { |_, d| statements.any? { _1.equal?(d) } }
      end
      @body ? true : refuse(@path, 0, "the defs are not all statements of one class body of #{short(@owner)}", "extract methods of one class body")
    end

    # Each method's one signature line, in one of the class's own files.
    def find_members #: bool?
      @renames.each do |rename|
        found = [] #: Array[RBS::AST::Members::MethodDefinition]
        @hierarchy.env.class_decls[RBS::TypeName.parse(@owner)]&.each_decl do |decl|
          next unless decl.respond_to?(:members)
          decl.members.each { found << _1 if _1.is_a?(RBS::AST::Members::MethodDefinition) && _1.kind == :instance && _1.name.to_s == rename.target.name }
        end
        return refuse("", 0, "#{rename.target} has #{found.size} signatures", "declare it once") unless found.size == 1
        @members << found.fetch(0)
      end
      true
    end

    # An instance variable, a super, or a constant that the module's nesting
    # resolves to another constant would change what the body means.
    # @rbs rename: Rename
    def body_stays?(rename) #: void
      _, definition = @defs.find { _1[0].equal?(rename) } || return
      resolver = RBS::Resolver::ConstantResolver.new(builder: RBS::DefinitionBuilder.new(env: @hierarchy.env))
      here = context([*@namespace, @owner.split("::").last.to_s])
      there = context(@namespace)
      stack = [definition.body] #: Array[Prism::Node?]
      while (node = stack.pop)
        at = node.location.start_line
        case node
        when Prism::SuperNode, Prism::ForwardingSuperNode
          return refuse(@path, at, "super in #{rename.target.name} would start from another place", "extract by hand")
        when Prism::InstanceVariableReadNode, Prism::InstanceVariableWriteNode, Prism::InstanceVariableOrWriteNode,
             Prism::InstanceVariableAndWriteNode, Prism::InstanceVariableOperatorWriteNode
          return refuse(@path, at, "#{rename.target.name} reads #{node.slice.split.first}, which the module's signature does not declare", "read it through a method of #{short(@owner)}")
        when Prism::CallNode
          # A call on self to what stays in the class is reached through the
          # module's self type, which says only what the bodies call.
          name = node.name.to_s
          if (node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)) && @renames.none? { _1.target.name == name } &&
             !@hierarchy.kernel_method?(@owner, name)
            return refuse(@path, at, "#{rename.target.name} calls #{name}, which #{short(@owner)} does not have") unless @hierarchy.answers?(@owner, :instance, name)
            @needs << name unless @needs.include?(name)
          end
        when Prism::ConstantReadNode
          a = resolver.resolve(node.name, context: here)&.name
          b = resolver.resolve(node.name, context: there)&.name
          unless a && a == b
            return refuse(@path, at, "#{node.slice} names #{a ? short(a.to_s) : 'a constant'} from #{short(@owner)}, and another from the module", "write it as #{a || '::...'}")
          end
        end
        node.compact_child_nodes.each { stack << _1 }
      end
    rescue RBS::BaseError
      refuse(@path, 0, "the RBS cannot resolve a constant in the body")
    end

    # The module's self type is an interface of what the bodies call on
    # self and the class keeps, with the class's types: RBS refuses the
    # class itself, which includes the module.
    def self_interface #: bool?
      type = RBS::TypeName.parse(@owner)
      unless @hierarchy.env.class_decls[type]&.type_params.to_a.empty?
        return refuse("", 0, "#{short(@owner)} takes type parameters", "extract by hand")
      end
      definition = RBS::DefinitionBuilder.new(env: @hierarchy.env).build_instance(type)
      @interface = @needs.map do |n|
        found = definition.methods.fetch(n.to_sym)
        # A class meets an interface only through its public methods.
        unless found.accessibility == :public
          return refuse(@path, 0, "the bodies call #{n}, which is private in #{short(@owner)}, and the module's self type can only name a public method", "extract #{n} too, or make it public")
        end
        types = found.method_types.map(&:to_s)
        if types.any? { _1.match?(/\b(self|instance|class)\b/) }
          return refuse(@path, 0, "the type of #{n} names self, which means another type in an interface", "extract by hand")
        end
        "def #{n}: #{types.join(' | ')}"
      end
      true
    rescue RBS::BaseError
      refuse("", 0, "the RBS cannot build #{short(@owner)}")
    end

    def interface_name #: String
      "_#{@name.split('::').last}Self"
    end

    # @rbs parts: Array[String]
    def context(parts) #: RBS::Resolver::context
      context = nil #: RBS::Resolver::context
      parts.each_index { |i| context = [context, RBS::TypeName.parse("::" + parts[0..i].to_a.join("::"))] }
      context
    end

    # The defs leave the class with their comments, the class includes the
    # module, and the new file holds the module.
    def plan_ruby #: void
      body = @body or return
      text = @source.text(@path)
      file = File.join(File.dirname(@path), "#{underscore(@name.split('::').last.to_s)}.rb").delete_prefix("./")
      return refuse(file, 0, "#{file} already exists", "choose another name") if File.exist?(File.join(@source.root, file))
      depth = @namespace.size + 1
      moved = @defs.sort_by { _2.location.start_offset }.map do |_, d|
        from = line_start(text, d.location.start_offset)
        head = text.byteslice(from, d.location.start_offset - from).to_s
        return refuse(@path, d.location.start_line, "the def of #{d.name} shares its line with other code") unless head.strip.empty?
        from = line_start(text, from - 1) while from.positive? && comment_line?(text, line_start(text, from - 1), from)
        to = line_end(text, d.location.end_offset)
        piece = text.byteslice(from, to - from).to_s
        if text.include?("rbs_inline: enabled")
          piece = absolute(piece, d, d.location.start_offset - from, @members.fetch(@renames.index { |r| r.target.name == d.name.to_s }.to_i)) or
            return refuse(@path, d.location.start_line, "an rbs-inline type above #{d.name} does not match its signature", "extract by hand")
        end
        cut = from >= 2 && text.byteslice(from - 2, 2) == "\n\n" ? from - 1 : from
        edit(@path, cut, to, "", "def")
        reindent(piece, head.size, depth * 2)
      end
      inline = text.include?("rbs_inline: enabled")
      magic = text.lines.take_while { _1.match?(/\A#\s*(frozen_string_literal|rbs_inline|encoding):/) }.join
      out = +""
      out << magic << "\n" unless magic.empty?
      @namespace.each_with_index { |part, i| out << "#{'  ' * i}module #{part}\n" }
      pad = "  " * @namespace.size
      if inline && !@interface.empty?
        out << "#{pad}# @rbs!\n#{pad}#   interface #{interface_name}\n"
        @interface.each { out << "#{pad}#     #{_1}\n" }
        out << "#{pad}#   end\n\n#{pad}# @rbs module-self #{interface_name}\n"
      end
      out << "#{pad}module #{@name.split('::').last}\n"
      out << moved.join("\n")
      out << "#{pad}end\n"
      @namespace.each_index.reverse_each { |i| out << "#{'  ' * i}end\n" }
      @created[file] = out
      plan_include(text, body)
      plan_require(text, file)
    end

    # rbs-inline reads the type comments above a def in the nesting they
    # are written in, and a name such as `Model` would not resolve in the
    # module, so each type the comments give is written as the RBS resolved
    # it. Nil when a comment names a parameter the signature does not have.
    # @rbs piece: String
    # @rbs definition: Prism::DefNode
    # @rbs head: Integer
    # @rbs member: RBS::AST::Members::MethodDefinition
    def absolute(piece, definition, head, member) #: String?
      types = member.overloads.map(&:method_type)
      comments = piece.byteslice(0, head).to_s.lines.map do |line|
        if (m = line.match(/\A(\s*#:\s*)\S/))
          "#{m[1]}#{types.join(' | ')}\n"
        elsif (m = line.match(/\A(\s*#\s*@rbs\s+)([&*]{0,2})(\w+)(\??):\s*(.*?)(\s+--.*)?\s*\z/))
          return unless types.size == 1 && m[2] != "&"
          fn = types.fetch(0).type
          return unless fn.is_a?(RBS::Types::Function)
          type = if m[3] == "return"
            fn.return_type
          else
            # A `#:` type names no parameter, so a positional one is found by
            # its place in the def.
            params = definition.parameters
            required = Array(params&.requireds).map { _1.is_a?(Prism::RequiredParameterNode) ? _1.name.to_s : "" }
            optional = Array(params&.optionals).map { _1.name.to_s }
            rest = params&.rest
            double = params&.keyword_rest
            if (i = required.index(m[3]))
              fn.required_positionals[i]&.type
            elsif (i = optional.index(m[3]))
              fn.optional_positionals[i]&.type
            elsif rest.is_a?(Prism::RestParameterNode) && rest.name.to_s == m[3]
              fn.rest_positionals&.type
            elsif double.is_a?(Prism::KeywordRestParameterNode) && double.name.to_s == m[3]
              fn.rest_keywords&.type
            else
              fn.required_keywords[m[3].to_sym]&.type || fn.optional_keywords[m[3].to_sym]&.type
            end
          end
          return unless type
          "#{m[1]}#{m[2]}#{m[3]}#{m[4]}: #{type}#{m[6]}\n"
        else
          line
        end
      end
      comments.join + piece.byteslice(head, piece.bytesize - head).to_s
    end

    # `include Pricing` right under the class's header.
    # @rbs text: String
    # @rbs body: Prism::ClassNode
    def plan_include(text, body) #: void
      header = body.superclass || body.constant_path
      at = line_end(text, header.location.end_offset)
      statements = body.body.is_a?(Prism::StatementsNode) ? body.body.body : [] #: Array[Prism::Node]
      indent = statements.first&.location&.start_column || body.location.start_column + 2
      nested = @namespace.empty? ? false : body.constant_path.is_a?(Prism::ConstantReadNode)
      written = nested ? @name.split("::").last.to_s : @name.delete_prefix("::")
      following = text.byteslice(at, line_end(text, at) - at).to_s
      gap = following.strip.empty? || following.strip.match?(/\A(include|extend|prepend)\b/) ? "" : "\n"
      edit(@path, at, at, "#{' ' * indent}include #{written}\n#{gap}", "include")
    end

    # A project that is not Rails loads the new file from the class's file;
    # Rails autoloads it by its name.
    # @rbs text: String
    # @rbs file: String
    def plan_require(text, file) #: void
      return if File.exist?(File.join(@source.root, "config", "application.rb"))
      line = "require_relative #{File.basename(file, '.rb').inspect}\n"
      top = @source.tree(@path).value.statements.body
      requires = top.take_while { _1.is_a?(Prism::CallNode) && _1.receiver.nil? && %i[require require_relative].include?(_1.name) }
      if requires.empty?
        at = text.lines.take_while { _1.match?(/\A#\s*(frozen_string_literal|rbs_inline|encoding):/) || _1.strip.empty? }.sum(&:bytesize)
        edit(@path, at, at, "#{line}\n", "require")
      else
        at = line_end(text, requires.last.location.end_offset)
        edit(@path, at, at, line, "require")
      end
    end

    # The members leave the class's signature, which includes the module,
    # and a new signature file beside it declares the module with the class
    # as its self type.
    def plan_signatures #: void
      lines = [] #: Array[String]
      sig_path = nil #: String?
      @renames.each_with_index do |rename, i|
        member = @members.fetch(i)
        found = rename.edits.select { _1.why == "signature" }
        return refuse("", 0, "#{rename.target} has #{found.size} signature lines") unless found.size == 1
        at = found.fetch(0)
        return refuse(at.path, 0, "the signatures are in more than one file") if sig_path && sig_path != at.path
        sig_path = at.path
        sig = File.binread(File.join(@source.root, at.path))
        start = line_start(sig, at.from)
        stop = line_end(sig, at.from)
        unless sig.byteslice(start, stop - start).to_s.strip.match?(/\A(public )?def #{Regexp.escape(rename.target.name)}:/)
          return refuse(at.path, 0, "the signature of #{rename.target.name} spans lines or shares one")
        end
        start = line_start(sig, start - 1) while start.positive? && comment_line?(sig, line_start(sig, start - 1), start)
        doc = sig.byteslice(start, line_start(sig, at.from) - start).to_s.lines.map(&:strip)
        start -= 1 if start >= 2 && sig.byteslice(start - 2, 2) == "\n\n"
        edit(at.path, start, stop, "", "signature")
        pad = "  " * (@namespace.size + 1)
        lines << (doc.map { "#{pad}#{_1}\n" }.join + "#{pad}def #{rename.target.name}: #{member.overloads.map { _1.method_type.to_s }.join(' | ')}\n")
      end
      path = sig_path or return
      sig = File.binread(File.join(@source.root, path))
      decl = class_decl(path) or return refuse(path, 0, "#{short(@owner)} has no declaration in #{path}")
      header = line_end(sig, decl.location&.start_pos.to_i)
      indent = decl.members.first&.location&.start_column || (decl.location&.start_column.to_i + 2)
      following = sig.byteslice(header, line_end(sig, header) - header).to_s.strip
      gap = following.empty? || following.match?(/\A(include|extend|prepend)\b/) ? "" : "\n"
      edit(path, header, header, "#{' ' * indent}include #{@name}\n#{gap}", "include")
      file = File.join(File.dirname(path), "#{underscore(@name.split('::').last.to_s)}.rbs")
      return refuse(file, 0, "#{file} already exists", "choose another name") if File.exist?(File.join(@source.root, file))
      out = +""
      out << sig.lines.first.to_s.sub(/[^ ]+\.rb /) { "#{File.join(File.dirname(@path), File.basename(file, '.rbs'))}.rb ".delete_prefix("./") } if sig.start_with?("# Generated from")
      out << "\n" unless out.empty?
      @namespace.each_with_index { |part, i| out << "#{'  ' * i}module #{part}\n" }
      pad = "  " * @namespace.size
      unless @interface.empty?
        out << "#{pad}interface #{interface_name}\n"
        @interface.each { out << "#{pad}  #{_1}\n" }
        out << "#{pad}end\n\n"
      end
      out << "#{pad}module #{@name.split('::').last}#{" : #{interface_name}" unless @interface.empty?}\n"
      out << lines.join("\n")
      out << "#{'  ' * @namespace.size}end\n"
      @namespace.each_index.reverse_each { |i| out << "#{'  ' * i}end\n" }
      @created[file] = out
    end

    # @rbs path: String
    def class_decl(path) #: RBS::AST::Declarations::Class?
      found = nil #: RBS::AST::Declarations::Class?
      @hierarchy.env.class_decls[RBS::TypeName.parse(@owner)]&.each_decl do |decl|
        loc = decl.location
        next unless decl.is_a?(RBS::AST::Declarations::Class) && loc
        found ||= decl if File.expand_path(loc.buffer.name.to_s, @source.root) == File.expand_path(path, @source.root)
      end
      found
    end

    # @rbs owner: String
    # @rbs node: Prism::ClassNode
    def qualified(owner, node) #: String
      name = node.constant_path.slice
      return name if name.start_with?("::")
      owner == "::Object" ? "::#{name}" : "#{owner}::#{name}"
    end

    # @rbs name: String
    def underscore(name) #: String
      name.gsub(/([A-Z]+)([A-Z][a-z])/, '\1_\2').gsub(/([a-z\d])([A-Z])/, '\1_\2').downcase
    end

    # @rbs name: String
    def short(name) #: String
      name.delete_prefix("::")
    end

    # @rbs path: String
    # @rbs line: Integer
    # @rbs reason: String
    # @rbs fix: String?
    def refuse(path, line, reason, fix = nil) #: nil
      @blockers << Rename::Blocker.new(path: path, line: line, reason: reason, fix: fix)
      nil
    end

    # @rbs edit: Rename::Edit
    def line_of(edit) #: Integer
      File.binread(File.join(@source.root, edit.path)).byteslice(0, edit.from).to_s.count("\n") + 1
    end

    # @rbs path: String
    # @rbs from: Integer
    # @rbs to: Integer
    # @rbs text: String
    # @rbs why: String
    def edit(path, from, to, text, why) #: void
      @edits << Rename::Edit.new(path: path, from: from, to: to, text: text, why: why)
    end

    # @rbs text: String
    # @rbs from: Integer
    # @rbs to: Integer
    def comment_line?(text, from, to) #: bool
      text.byteslice(from, to - from).to_s.strip.start_with?("#")
    end

    # @rbs text: String
    # @rbs from: Integer
    # @rbs to: Integer
    def reindent(text, from, to) #: String
      text.lines.map do |l|
        if l.strip.empty?
          l
        else
          lead = l[/\A */].to_s.size
          " " * [lead - from + to, 0].max + l.lstrip
        end
      end.join
    end

    # @rbs text: String
    # @rbs offset: Integer
    def line_start(text, offset) #: Integer
      (text.byteslice(0, offset).to_s.rindex("\n") || -1) + 1
    end

    # @rbs text: String
    # @rbs offset: Integer
    def line_end(text, offset) #: Integer
      newline = text.index("\n", offset)
      newline ? newline + 1 : text.bytesize
    end
  end
end
