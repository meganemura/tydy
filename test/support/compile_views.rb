# frozen_string_literal: true

# Compiles the views of the views fixture into the folder `--templates`
# reads (docs/templates.md), as an app's own compiler would: each template
# becomes a class whose method holds its Ruby, line for line, and Steep
# writes the calls over them. It knows only the ERB and Slim the fixture
# uses.
#
#   ruby -I lib test/support/compile_views.rb PROJECT FOLDER

require "fileutils"
require "json"
require "tydy"

root, dir = ARGV.fetch(0), ARGV.fetch(1)

# The tags' Ruby, each followed by `;`, on the line it is written on.
def erb(text)
  out = +""
  pos = 0
  text.scan(/<%(=|-|#)?(.*?)-?%>/m) do
    md = Regexp.last_match
    out << text[pos...md.begin(0)].gsub(/[^\n]/, "")
    out << (md[1] == "#" ? md[2].gsub(/[^\n]/, "") : "#{md[2]};")
    pos = md.end(0)
  end
  out << text[pos..].gsub(/[^\n]/, "")
end

def slim(text)
  open = []
  lines = text.lines.map do |line|
    indent = line[/\A */].size
    body = line.strip
    code = body[/\A(?:[-=]|\w+ ?=) ?(.*)\z/, 1].to_s
    prefix = +""
    prefix << "end; " while open.any? && indent <= open.last && open.pop
    open << indent if code.match?(/\bdo( \|[^|]*\|)?\z/)
    "#{prefix}#{code}#{";" unless code.empty?}\n"
  end
  lines[-1] = lines[-1].chomp + ("; end" * open.size) + "\n" if lines.any?
  lines.join
end

FileUtils.rm_rf(dir)
FileUtils.mkdir_p(File.join(dir, "sig", "project"))
Dir.glob("sig/**/*.rbs", base: root).each { FileUtils.cp(File.join(root, _1), File.join(dir, "sig", "project", File.basename(_1))) }
File.write(File.join(dir, "Steepfile"), %(target :views do\n  signature "sig"\n  check "views"\nend\n))

# Counter's methods are the views' helpers, as a controller's
# `helper_method`s are: each view declares its own copy, which forwards.
helpers = File.read(File.join(root, "lib/shelf.rb"))[/^class Counter\n.*?^end/m].scan(/^  def (\w+)\n/).flatten - ["initialize"]
entries = []
signatures = []
forwards = {}
Dir.glob("views/**/*.{erb,slim,jbuilder}", base: root).sort.each_with_index do |path, i|
  text = File.read(File.join(root, path))
  body = if path.end_with?(".jbuilder") then text
         elsif path.end_with?(".slim") then slim(text)
         else erb(text)
         end
  # Model a partial compiler that binds its locals before the first tag.
  local = %w[_count.html.erb _inherited_count.html.erb _extra_count.html.erb _count.json.jbuilder _forwarded.html.erb _later.html.erb _later_forwarded.html.erb].include?(File.basename(path))
  if local
    extra = File.basename(path) == "_extra_count.html.erb" ? "copy = total; " : ""
    binding_name = path.end_with?("_forwarded.html.erb") ? "summary" : "total"
    body = "#{binding_name} = local_assigns[:#{binding_name}]; #{extra}#{body}"
  end
  name = "View#{i}"
  partial = File.basename(path).start_with?("_")
  # Model the local a compiler adds when one render passes summary.
  body = "local_assigns = {}; summary = local_assigns[:summary]; #{body}" if path.end_with?("/_optional.html.erb")
  lines = body.lines
  lines[0] = "class #{name}; def template(#{"shelf" if partial}); #{lines[0].chomp}\n"
  lines[-1] = "#{lines[-1].chomp} end; end\n"
  compiled = "#{path}.rb"
  FileUtils.mkdir_p(File.dirname(File.join(dir, compiled)))
  File.write(File.join(dir, compiled), lines.join)
  local_helpers = local ? "  def local_assigns: () -> Hash[Symbol, Integer]\n  def display: (Integer?) -> String\n" : ""
  base = File.basename(path) == "_inherited_count.html.erb" ? " < Shelf" : ""
  signatures << "class #{name}#{base}\n  @shelf: Shelf\n  @crate: Crate\n  def render: (String, **untyped) -> String\n#{local_helpers}#{helpers.map { "  def #{_1}: () -> String\n" }.join}  def template: (#{"Shelf shelf" if partial}) -> untyped\nend\n"
  helpers.each { forwards["::#{name}##{_1}"] = ["::Counter##{_1}"] }
  entries << { path: path, handler: File.extname(path).delete_prefix("."), compiled: compiled }
end
File.write(File.join(dir, "sig", "views.rbs"), signatures.join("\n"))
File.write(File.join(dir, "templates.json"), JSON.pretty_generate({ version: 1, templates: entries, forwards: forwards }))
File.write(File.join(dir, "calls.json"), JSON.generate(Tydy::SteepCalls.check(dir).json))
