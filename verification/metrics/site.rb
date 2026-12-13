# frozen_string_literal: true

# Builds the Pages site from the history: the page, the history itself, and
# one shields.io endpoint file per badge, so the README holds fixed URLs and
# no number.
#
#   ruby verification/metrics/site.rb HISTORY.jsonl OUT_DIR
require "json"
require "fileutils"

history, out = ARGV
abort "Usage: ruby verification/metrics/site.rb HISTORY.jsonl OUT_DIR" unless history && out
lines = File.readlines(history, chomp: true).reject(&:empty?).map { JSON.parse(_1) }
FileUtils.mkdir_p(out)
FileUtils.cp(File.join(__dir__, "site", "index.html"), out)
FileUtils.cp(history, File.join(out, "history.jsonl"))

badge = ->(name, label, message) do
  File.write(File.join(out, "#{name}.json"),
    JSON.generate(schemaVersion: 1, label:, message:, color: message == "no run" ? "lightgrey" : "blue"))
end
commands = lines.reverse.find { _1["commands"] }&.fetch("commands")
lean = lines.reverse.find { _1["lean"] }&.fetch("lean")
badge.("badge-commands", "refactorings checked in Lean",
  commands ? "#{(100.0 * commands["stages"]["certified"] / commands["writes"]).floor}% (#{commands["stages"]["certified"]} of #{commands["writes"]})" : "no run")
badge.("badge-theorems", "Lean theorems", lean ? "#{lean["theorems"]}, sorry #{lean["sorry"]}" : "no run")
