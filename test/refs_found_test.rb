# frozen_string_literal: true

require "test_helper"

# refs is the question a caller asks before a rename, so it must not call a
# method complete that rename cannot find, and the calls Steep gives in
# process must answer the same once saved as JSON and read with --calls.
class RefsFoundTest < Minitest::Test
  include FixtureProject

  def refs(name, *options)
    out = StringIO.new
    status = Tydy::CLI.new(out, StringIO.new).run(["refs", name, "--root", @copy, *options])
    [status, out.string.lines.map { JSON.parse(_1) }]
  end

  def saved_calls
    path = File.join(@copy, "calls.json")
    File.write(path, JSON.generate(Tydy::SteepCalls.check(@copy).json))
    path
  end

  def test_a_method_nothing_declares_is_refused_as_rename_refuses_it
    status, lines, = tydy("refs", "Item#totall")

    assert_equal 1, status
    assert_equal ["could not find ::Item#totall in the project"], kind(lines, "blocker").map { _1["reason"] }
    assert_equal false, kind(lines, "result").first["complete"]
    assert_equal [1, lines], refs("Item#totall", "--calls", saved_calls)
  end

  def test_the_saved_calls_name_the_libraries_and_give_the_same_family
    copy
    live = refs("Item#total", "--checker", "steep")

    assert_equal 0, live.first
    assert_equal ["::Item#total", "::Gift#total"], kind(live.last, "result").first["family"]
    assert_equal live, refs("Item#total", "--calls", saved_calls)
    libraries = JSON.parse(File.read(File.join(@copy, "calls.json"))).fetch("targets").flat_map { _1["libraries"] }
    assert_includes libraries.map { _1["name"] }, "core"
  end

  # The checker may run in another bundle, whose rbs gem is another copy of
  # the files tydy's own reads.
  def test_calls_from_a_checker_with_its_own_copy_of_rbs_read_each_library_once
    path = copy && saved_calls
    own = Gem.loaded_specs.fetch("rbs").full_gem_path
    Dir.mktmpdir do |other|
      %w[core stdlib].each { FileUtils.cp_r(File.join(own, _1), other) }
      saved = JSON.parse(File.read(path))
      saved["targets"].each do |target|
        target["libraries"].each { _1["path"] = _1["path"]&.sub(own, other) }
        target["libraries"] |= [{ "name" => "stringio", "version" => nil, "path" => File.join(other, "stdlib/stringio/0") }]
      end
      File.write(path, JSON.generate(saved))
      status, lines = refs("Item#total", "--calls", path)

      assert_equal 0, status
      assert_equal ["::Item#total", "::Gift#total"], kind(lines, "result").first["family"]
    end
  end
end
