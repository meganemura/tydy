# frozen_string_literal: true

# Steep leaves an untyped arm out when it joins types, and a rename must not.
require "test_helper"

class OpenReceiverTest < Minitest::Test
  include FixtureProject

  def rename(body, *options)
    FileUtils.rm_rf(@copy) if @copy
    @copy = Dir.mktmpdir("open")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/stamp.rb"), <<~CODE)
      class Left
        def stamp = 1
      end
      class Right
        def stamp = 2
      end

      class Desk
        def go(flag, any, left)
          #{body}
        end
      end
    CODE
    File.write(File.join(@copy, "sig/stamp.rbs"), <<~CODE)
      class Left
        def stamp: () -> Integer
      end
      class Right
        def stamp: () -> Integer
      end
      class Desk
        @stored: untyped
        @known: Left
        def go: (bool flag, untyped any, Left left) -> untyped
      end
      $stored: untyped
    CODE
    tydy("rename", "Left#stamp", "mark", *options)
  end

  def test_conditional_assignment_can_keep_the_previous_receiver
    ["x = any; x ||= left; x.stamp", "x = any; x &&= left; x.stamp"].each do |body|
      status, rows, = rename(body, "--write")
      assert_equal 1, status, rows.inspect
      assert_includes kind(rows, "blocker").first.fetch("fix"), "can keep the previous value"
      assert_includes file("lib/stamp.rb"), body
      assert_includes file("sig/stamp.rbs"), "def stamp:"
    end
  end

  def test_skipped_assignment_can_preserve_another_local
    ["any ||=", "any &&=", "@stored ||=", "$stored ||="].each do |prefix|
      body = "x = left; #{prefix} (x = Right.new); x.stamp"
      status, rows, = rename(body, "--write")
      assert_equal 1, status, rows.inspect
      assert_includes file("lib/stamp.rb"), body
    end
  end

  def test_skipped_assignment_keeps_a_known_receiver
    status, rows, = rename("x = left; any ||= (x = Left.new); x.stamp", "--write")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/stamp.rb"), "x.mark"
  end

  def test_conditional_assignment_with_the_same_receiver_type
    status, rows, = rename("x = left; x ||= Left.new; x.stamp", "--write")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/stamp.rb"), "x.mark"
  end

  def test_conditional_assignment_expression_can_return_the_old_value
    ["(@stored ||= left).stamp", "item = (@stored ||= left); item.stamp",
     "(@stored &&= left).stamp", "($stored ||= left).stamp"].each do |body|
      status, rows, = rename(body, "--write")
      assert_equal 1, status, rows.inspect
      assert_includes file("lib/stamp.rb"), body
      assert_includes file("sig/stamp.rbs"), "def stamp:"
    end
  end

  def test_conditional_assignment_expression_with_one_possible_receiver_type
    status, rows, = rename("(@known ||= left).stamp", "--write")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/stamp.rb"), "(@known ||= left).mark"
  end

  def test_a_receiver_that_may_be_untyped_refuses
    ["(flag ? left : any).stamp",
     "x = flag ? any : left; x.stamp",
     "x = case flag when true then left else any end; x.stamp",
     "(begin; left; rescue ArgumentError; any; end).stamp",
     "{ a: left, b: any }.values.each { |v| v.stamp }",
     "(flag ? [left] : [any]).each { |v| v.stamp }"].each do |body|
      status, rows, = rename(body)
      assert_equal 1, status, body
      assert_equal ["the receiver is untyped, so the call may reach ::Left#stamp"], kind(rows, "blocker").map { _1["reason"] }.uniq, body
    end
  end

  def test_a_receiver_of_known_classes_is_renamed
    ["(flag ? left : Left.new).stamp", "x = flag ? left : raise; x.stamp", "{ a: left }.values.each { |v| v.stamp }"].each do |body|
      status, rows, = rename(body)
      assert_equal 0, status, "#{body} #{rows.inspect}"
      assert_equal 3, kind(rows, "edit").size, body
    end
  end

  def test_an_explicit_scarp_binstub_probes_and_checks_outside_the_callers_bundle
    @copy = Dir.mktmpdir("checker")
    exe = File.join(@copy, "scarp")
    File.write(exe, <<~'SCRIPT')
      #!/usr/bin/env ruby
      if ENV["BUNDLE_GEMFILE"] || ENV.fetch("RUBYOPT", "").include?("bundler/setup")
        abort "old checker"
      end
      puts ARGV.include?("--help") ? "--exact-joins" : '{"files":[],"targets":[]}'
    SCRIPT
    File.chmod(0o755, exe)
    previous = ENV["BUNDLE_GEMFILE"]
    ENV["BUNDLE_GEMFILE"] = File.join(@copy, "Gemfile")
    begin
      assert_empty Tydy::Calls.check(@copy, command: [exe]).files
      assert_equal File.join(@copy, "Gemfile"), ENV["BUNDLE_GEMFILE"]
    ensure
      ENV["BUNDLE_GEMFILE"] = previous
    end
  end

  def test_a_checker_that_cannot_keep_the_untyped_part_is_refused
    error = assert_raises(Tydy::Error) { Tydy::Calls.check(FixtureProject::FIXTURES, command: ["echo"]) }
    assert_includes error.message, "does not know --exact-joins"
  end
end
