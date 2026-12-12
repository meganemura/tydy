# frozen_string_literal: true

require "minitest/autorun"
require "json"
require "stringio"
require "tmpdir"
require "fileutils"
require "typeshift"

module FixtureProject
  FIXTURES = File.expand_path("fixtures", __dir__)

  # Runs the command on a copy of a fixture, with Steep in this process, and
  # gives the exit status, the JSON lines, and the copy.
  def typeshift(*args, fixture: "shop")
    @copy ||= begin
      dir = Dir.mktmpdir("typeshift")
      FileUtils.cp_r(File.join(FIXTURES, fixture, "."), dir)
      dir
    end
    out = StringIO.new
    err = StringIO.new
    status = Typeshift::CLI.new(out, err).run([*args, "--root", @copy, "--checker", "steep"])
    [status, out.string.lines.map { JSON.parse(_1) }, err.string]
  end

  def file(path)
    File.read(File.join(@copy, path))
  end

  def original(path, fixture: "shop")
    File.read(File.join(FIXTURES, fixture, path))
  end

  def kind(lines, key)
    lines.filter_map { _1[key] }
  end

  def teardown
    FileUtils.rm_rf(@copy) if @copy
  end
end
