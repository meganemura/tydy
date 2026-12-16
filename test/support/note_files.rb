# frozen_string_literal: true

# Writes the noted texts of the noted fixture into the folder `--templates`
# reads (docs/templates.md), as a generator of a project's RBS would: each
# file named in the fixture's notes.json gets its notes at the ends of the
# lines named, with every line and column kept, and Steep writes the calls
# over the noted texts.
#
#   ruby -I lib test/support/note_files.rb PROJECT FOLDER

require "digest"
require "fileutils"
require "json"
require "tydy"

root, dir = ARGV.fetch(0), ARGV.fetch(1)
notes = JSON.parse(File.read(File.join(root, "notes.json")))

FileUtils.rm_rf(dir)
FileUtils.mkdir_p(File.join(dir, "sig"))
Dir.glob("sig/**/*.rbs", base: root).each { FileUtils.cp(File.join(root, _1), File.join(dir, "sig", File.basename(_1))) }
File.write(File.join(dir, "Steepfile"), %(target :noted do\n  signature "sig"\n  check "noted"\nend\n))
noted = notes.map do |path, by_line|
  original = File.binread(File.join(root, path))
  lines = original.lines
  by_line.each { |line, note| lines[line.to_i - 1] = "#{lines[line.to_i - 1].chomp} # #{note}\n" }
  text = File.join("noted", path)
  FileUtils.mkdir_p(File.dirname(File.join(dir, text)))
  File.binwrite(File.join(dir, text), lines.join)
  { path: path, text: text, original: Digest::SHA256.hexdigest(original), digest: Digest::SHA256.hexdigest(lines.join) }
end
File.write(File.join(dir, "templates.json"), JSON.pretty_generate({ version: 1, templates: [], forwards: {}, noted: noted }))
File.write(File.join(dir, "calls.json"), JSON.generate(Tydy::SteepCalls.check(dir).json))
