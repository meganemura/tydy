# frozen_string_literal: true

require_relative "type_applications"

module LocalTypeArgumentPairs
  module_function

  SITES = %w[pick use].freeze
  SOURCE = <<~'RUBY'
    class Tray
      def initialize
        @events = []
      end
      def events = @events
      def pick
        @events << :pick
        :tea
      end
      def use(value)
        @events << :use
        value
      end
      def value
        use( # $ Symbol
          pick() # $ String
        )
      end
    end
  RUBY

  SIGNATURE = <<~RBS
    class Tray
      @events: Array[Symbol]
      def initialize: () -> void
      def events: () -> Array[Symbol]
      def pick: [T] () -> Symbol
      def use: [T] (untyped) -> untyped
      def value: () -> untyped
    end
  RBS

  def each_node(root, &visit)
    nodes = [root]
    until nodes.empty?
      node = nodes.pop
      case node
      when Prism::Node
        visit.call(node)
        nodes.concat(node.compact_child_nodes)
      when Parser::AST::Node
        visit.call(node)
        nodes.concat(node.children)
      end
    end
  end

  def selector(node)
    node = node.children.fetch(0) while %i[tapp block numblock itblock].include?(node.type)
    location = node.location.selector
    [location.line, location.column]
  end

  # The fixture supplies a stable role for each call. Check uniqueness
  # before correlating the Prism and Steep selector coordinates.
  def identities(text, expected_sites)
    result = {}
    parsed = Prism.parse(text)
    raise parsed.errors.inspect unless parsed.success?
    each_node(parsed.value) do |node|
      next unless node.is_a?(Prism::CallNode) && (site = yield(node))
      loc = node.message_loc
      coordinate = [loc.start_line, loc.start_character_column]
      raise "duplicate selector coordinate" if result.key?(coordinate)
      result[coordinate] = site
    end
    raise "expected one selector per site: #{result.values.inspect}" unless result.values.sort == expected_sites.sort
    result
  end

  def observations(dir, path, expected_sites = SITES, &identity)
    text = path.read
    identity ||= ->(node) { node.name.to_s if expected_sites.include?(node.name.to_s) }
    sites = identities(text, expected_sites, &identity)
    factory = Steep::AST::Types::Factory.new(builder: RBS::DefinitionBuilder.new(env: RBS::Environment.new))
    attached = []
    parsed = Steep::Source.parse(text, path: path, factory: factory)
    each_node(parsed.node) { |node| attached << selector(node) if node.type == :tapp }

    frames = []
    values = {}
    # Steep can reuse the same application object for different sends.
    # Read the active call from the type checker's frame.
    enter = TracePoint.new(:call, :return) do |event|
      if event.event == :call
        frames << [event.binding.local_variable_get(:node), event.binding.local_variable_get(:tapp)]
      else
        frames.pop
      end
    end
    observe = TracePoint.new(:return) do |event|
      call, application = frames.last
      next unless application.equal?(event.self)
      args = event.return_value
      raise "unresolved type application" unless args.is_a?(Array) && application.location.buffer.content == text
      coordinate = selector(call)
      args = args.map { _1.value.to_s }
      raise "inconsistent argument list" unless (values[coordinate] ||= args) == args
    end
    calls = enter.enable(target: Steep::TypeConstruction.instance_method(:try_method_type)) do
      observe.enable(target: Steep::AST::Node::TypeApplication.instance_method(:types)) do
        Tydy::SteepCalls.check(dir.to_s)
      end
    end
    raise calls.diagnostics.inspect unless calls.diagnostics.empty?
    raise "missing or unexpected type application" unless attached.sort == values.keys.sort && (attached - sites.keys).empty?
    sites.sort.map { |coordinate, name| [name, values[coordinate]] }
  end

  def rewrite(dir, *args)
    out = StringIO.new
    status = Tydy::CLI.new(out, $stderr).run([*args, "--root", dir.to_s, "--checker", "steep", "--write"])
    raise out.string unless status.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
  end

  def runtime(text)
    scope = Module.new
    scope.module_eval(text)
    tray = scope.const_get(:Tray).new
    [tray.value, tray.events]
  end

  def project(signature)
    Dir.mktmpdir("tydy-local-type-argument-pairs") do |tmp|
      dir = Pathname(tmp)
      %w[lib sig].each { dir.join(_1).mkdir }
      dir.join("Steepfile").write("target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
      dir.join("sig/items.rbs").write(signature)
      yield dir, dir.join("lib/items.rb")
    end
  end

  def report
    project(SIGNATURE) do |dir, path|
      path.write(SOURCE)
      before = observations(dir, path)
      call_line = SOURCE.lines.index { _1.include?("pick() # $ String") } + 1
      rewrite(dir, "extract-local", "lib/items.rb:#{call_line}", "pick()", "saved")
      local = path.read
      extracted = observations(dir, path)
      local_line = local.lines.index { _1.include?("saved = pick()") } + 1
      rewrite(dir, "inline-local", "lib/items.rb:#{local_line}")
      raise "source bytes did not round trip" unless path.read == SOURCE
      restored = observations(dir, path)

      collapsed_source = SOURCE.sub("use( # $ Symbol\n      pick() # $ String\n    )", "use(pick()) # $ String")
      swapped_source = SOURCE.sub("# $ Symbol", "# $ Temporary").sub("# $ String", "# $ Symbol").sub("# $ Temporary", "# $ String")
      expected = [:tea, [:pick, :use]]
      sources = [SOURCE, local, collapsed_source, swapped_source]
      raise "changed CRuby results or effects" unless sources.all? { runtime(_1) == expected }
      path.write(collapsed_source)
      collapsed = observations(dir, path)
      path.write(swapped_source)
      swapped = observations(dir, path)

      raise "unexpected argument order" unless before == [["use", ["::Symbol"]], ["pick", ["::String"]]] &&
        extracted == before.reverse && restored == before
      raise "collapsed control did not change the owners" unless collapsed == [["use", ["::String"]], ["pick", nil]]
      raise "swapped control did not change the owners" unless swapped == [["use", ["::String"]], ["pick", ["::Symbol"]]]

      { extract: extracted, inline: restored, collapse: collapsed, swap: swapped }.map do |id, after|
        { id:, sites: SITES, before:, after: }
      end
    end
  end
end

if $PROGRAM_NAME == __FILE__
  abort "usage: local_type_argument_pairs.rb [--json]" unless [[], ["--json"]].include?(ARGV)
  rows = LocalTypeArgumentPairs.report
  if ARGV.empty?
    puts "Kept both sites through extraction and inlining. The collapsed and swapped controls change the attachment or type."
  else
    rows.each { puts JSON.generate(_1) }
  end
end
