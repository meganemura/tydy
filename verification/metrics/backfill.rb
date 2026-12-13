# frozen_string_literal: true

# Writes a history line for each past commit that changed verification/, from
# the files of that commit alone. The command files came later than the
# models, so a line counts the commands only where the commit has them.
#
#   ruby verification/metrics/backfill.rb [REF] > lines.jsonl
require "tmpdir"
require_relative "measure"

ref = ARGV.fetch(0, "origin/main")
commits = IO.popen(["git", "log", "--reverse", "--format=%H %cI", ref, "--", "verification"], &:readlines)
commits.each do |entry|
  sha, time = entry.split
  Dir.mktmpdir do |dir|
    system("git archive #{sha} verification | tar -x -C #{dir}", exception: true)
    root = File.join(dir, "verification")
    commands = File.join(root, "metrics", "commands")
    line = Metrics.line(commit: sha, at: Time.iso8601(time).utc, root:, commands: Dir.exist?(commands) ? commands : nil)
    puts JSON.generate(line)
  end
end
