# frozen_string_literal: true

# Compiles the routes of the routes fixture into the folder `--templates`
# reads (docs/templates.md), as an app's own compiler would from the
# booted router: line N of the text calls, on an instance of its
# controller, each action that a route on line N reaches, and each
# template entry names the actions it is the default render of. It knows
# only the routes the fixture draws.
#
#   ruby -I lib test/support/compile_routes.rb PROJECT FOLDER

require "fileutils"
require "json"
require "prism"
require "tydy"

root, dir = ARGV.fetch(0), ARGV.fetch(1)

RESOURCE = %w[index show new create edit update destroy].freeze

def controller(name) = "::#{name.split("_").map(&:capitalize).join}Controller"

def symbols(node) = node.is_a?(Prism::ArrayNode) ? node.elements.map(&:unescaped) : [node.unescaped]

def walk(node, resource, calls)
  if node.is_a?(Prism::CallNode)
    args = node.arguments&.arguments || []
    options = args.grep(Prism::KeywordHashNode).flat_map(&:elements).to_h { [_1.key.unescaped, _1.value] }
    line = node.location.start_line
    case node.name
    when :resources, :resource
      resource = args.first.unescaped
      resource += "s" if node.name == :resource # The fixture uses only regular plurals.
      only = options["only"] ? symbols(options["only"]) : RESOURCE
      only -= %w[index] if node.name == :resource
      # Rails draws update for PATCH and for PUT.
      (only + (only & %w[update])).each { calls[line] << [controller(resource), _1] }
    when :post, :get
      if (to = options["to"])
        c, a = to.unescaped.split("#")
        calls[line] << [controller(c), a]
      elsif resource
        calls[line] << [controller(resource), (options["action"] || args.first).unescaped]
      end
    end
  end
  node.compact_child_nodes.each { walk(_1, resource, calls) }
end

FileUtils.rm_rf(dir)
FileUtils.mkdir_p(File.join(dir, "sig", "project"))
Dir.glob("sig/**/*.rbs", base: root).each { FileUtils.cp(File.join(root, _1), File.join(dir, "sig", "project", File.basename(_1))) }
File.write(File.join(dir, "Steepfile"), %(target :routes do\n  signature "sig"\n  check "config"\nend\n))

text = File.read(File.join(root, "config/routes.rb"))
calls = Hash.new { |h, k| h[k] = [] }
walk(Prism.parse(text).value, nil, calls)
lines = text.lines.each_with_index.map { |_, i| calls[i + 1].map { |c, a| "#{c}.new.#{a};" }.join(" ") + "\n" }
FileUtils.mkdir_p(File.join(dir, "config"))
File.write(File.join(dir, "config/routes.rb.rb"), lines.join)

actions = File.read(File.join(root, "lib/controllers.rb")).scan(/^class (\w+)Controller|^  def (\w+)/).each_with_object([]) do |(c, a), list|
  c ? list << [c, []] : list.last[1] << a
end
templates = Dir.glob("views/**/*.erb", base: root).sort.map do |path|
  folder = File.dirname(path).delete_prefix("views/")
  name = File.basename(path).split(".").first
  owner = actions.find { _1[0].downcase == folder }
  default = owner && owner[1].include?(name) ? ["::#{owner[0]}Controller##{name}"] : []
  { path: path, handler: "erb", reason: "the fixture compiles no template", default_render: default }
end
manifest = { version: 1, templates: templates, routes: [{ path: "config/routes.rb", compiled: "config/routes.rb.rb" }], forwards: {} }
extra = File.join(root, "unsettled.json")
manifest[:unsettled_routes] = JSON.parse(File.read(extra)) if File.file?(extra)
File.write(File.join(dir, "templates.json"), JSON.pretty_generate(manifest))
File.write(File.join(dir, "calls.json"), JSON.generate(Tydy::SteepCalls.check(dir).json))
