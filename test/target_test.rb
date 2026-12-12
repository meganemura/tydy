# frozen_string_literal: true

require "test_helper"

class TargetTest < Minitest::Test
  def test_reads_an_instance_and_a_singleton_method
    item = Typeshift::Target.parse("Shop::Item#total")
    find = Typeshift::Target.parse("::Room.find")

    assert_equal ["::Shop::Item", "total", :instance], [item.owner, item.name, item.kind]
    assert_equal ["::Room", "find", :singleton], [find.owner, find.name, find.kind]
    assert_equal "::Room.find", find.to_s
  end

  def test_a_writer_is_spelled_without_its_equals_sign
    assert_equal "score", Typeshift::Target.parse("Room#score=").bare
  end

  def test_refuses_a_name_without_an_owner
    error = assert_raises(ArgumentError) { Typeshift::Target.parse("total") }
    assert_equal "a method is Owner#name or Owner.name, not total", error.message
  end
end
