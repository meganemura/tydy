# frozen_string_literal: true

require "test_helper"

# Ways the project's Ruby gives a class the old name or the new one without a
# line of RBS, where every call of the method is typed.
class GivenMethodsTest < Minitest::Test
  include FixtureProject

  RUBY = "class Page\n  def title = \"page\"\nend\nclass Other\nend\nclass Desk\n  def show(page) = page.title\nend\n"
  SIG = "class Page\n  def title: () -> String\nend\nclass Other\nend\nclass Desk\n  def show: (Page page) -> String\nend\n"

  def rename(ruby, sig = "")
    FileUtils.rm_rf(@copy) if @copy
    @copy = nil
    root = copy("apart")
    FileUtils.rm_rf([File.join(root, "lib"), File.join(root, "sig")])
    { "lib/page.rb" => RUBY + ruby, "sig/page.rbs" => SIG + sig }.each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(root, path)))
      File.write(File.join(root, path), text)
    end
    tydy("rename", "Page#title", "label", "--write", fixture: "apart")
  end

  def reasons(lines, kind = "blocker") = kind(lines, kind).map { _1["reason"] }

  def assert_refused(reason, ruby, sig = "")
    status, lines, = rename(ruby, sig)
    assert_equal 1, status, [ruby, lines].inspect
    assert reasons(lines).any? { _1.include?(reason) }, [ruby, lines].inspect
    assert_includes file("lib/page.rb"), "page.title"
  end

  def test_a_class_that_code_gives_either_name_refuses
    ["Page.define_method(:label) { 1 }", "Page.define_method(:title) { 1 }", "Page.send(:attr_reader, :label)", "Page.class_eval(\"def label = 1\")",
     "class Page\n  extend Forwardable\n  def_delegator :me, :name, :label\nend"].each do |line|
      assert_refused("label", line) unless line.include?(":title")
      assert_refused("title", line) if line.include?(":title")
    end
  end

  def test_a_module_with_the_new_name_that_code_puts_on_the_class_refuses
    extra = "module Extra\n  def label = \"x\"\nend\n"
    ["Page.include(Extra)", "Page.prepend(Extra)", "def dress(page) = page.extend(Extra)", "[Extra].each { Page.include(_1) }", "Page.include(Object.const_get(\"Extra\"))"].each do |line|
      assert_refused("::Extra", "#{extra}#{line}\n")
    end
  end

  def test_the_same_on_another_class_keeps_the_rename
    extra = "module Extra\n  def label = \"x\"\nend\n"
    extra_sig = "module Extra\n  def label: () -> String\nend\n"
    ["Other.define_method(:label) { 1 }\n", "Other.include(Extra)\n", "class Other\n  include Extra\nend\n", "Other.new.extend(Extra)\n"].each do |line|
      status, lines, = rename(extra + line, "#{extra_sig}class Other\n  include Extra\nend\n")
      assert_equal 0, status, [line, lines].inspect
      assert_includes file("lib/page.rb"), "page.label"
    end
  end
end
