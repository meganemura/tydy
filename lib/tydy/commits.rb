# frozen_string_literal: true
# rbs_inline: enabled

require "fileutils"
require "open3"
require "shellwords"
require "tmpdir"

module Tydy
  # Judges each commit of a range: whether the program after it does what the
  # program before it did. The author says which refactorings a commit holds,
  # as `Tydy:` trailers of its message. Commits runs them again on the parent
  # and compares what they give with the commit, so a trailer is a claim to
  # check and never evidence. It runs them in a clone of its own and writes
  # nothing into the project.
  class Commits
    # @rbs @root: String
    # @rbs @run: ^(Array[String], String) -> [bool, Array[Hash[String, untyped]]]
    # @rbs @top: String
    # @rbs @prefix: String
    # @rbs @clone: String?
    # @rbs @strings: Hash[String, Array[[Integer, String]]]
    # @rbs @unchecked: Hash[String, String]
    # @rbs @linked: String?

    # What one commit shows: `kinds` say why the program is the same, `parts`
    # are what a person has to read, as [path, part].
    Judged = Data.define(:sha, :subject, :kinds, :steps, :assumptions, :parts)

    # Count commits we could not replay by the original change on their
    # ancestry, so a merge can report more than one cause in the range.
    attr_reader :skipped_replays #: Hash[String, Integer]

    LINK = "120000" #: String
    FILES = %w[100644 100755].freeze #: Array[String]
    NONE = "000000" #: String

    # What decides the types a refactoring stands on, or runs as code when
    # the checker starts: a Steepfile and a Gemfile are Ruby.
    CHECK = %r{\.rbs\z|(?:\A|/)(?:Steepfile|Gemfile(?:\.lock)?|gems\.(?:rb|locked)|[^/]*\.gemspec|rbs_collection[^/]*|\.ruby-version|\.tool-versions|\.?mise\.toml|\.bundle/.*)\z} #: Regexp
    # A comment that a checker or rbs-inline reads.
    TYPED = /#\s*(?:[:|\[@]|steep:|rbs_inline)/ #: Regexp

    # @rbs root: String
    # @rbs &run: (Array[String], String) -> [bool, Array[Hash[String, untyped]]] -- runs a tydy command with --write in a folder: whether it was written, and its lines
    def initialize(root, &run) #: void
      @root = root
      @run = run
      @strings = {} #: Hash[String, Array[[Integer, String]]]
      @unchecked = {} #: Hash[String, String]
      @skipped_replays = Hash.new(0) #: Hash[String, Integer]
      @top = git("rev-parse", "--show-toplevel", at: root).chomp
      @prefix = git("rev-parse", "--show-prefix", at: root).chomp
    end

    # @rbs base: String
    # @rbs head: String
    # @rbs &block: (Judged) -> void
    def between(base, head, &block) #: void
      @unchecked.clear
      @skipped_replays.clear
      from, to = [base, head].map { git("rev-parse", "--verify", "--quiet", "--end-of-options", "#{_1}^{commit}").chomp }
      raise Error, "#{base} and #{head} have no common commit here: fetch the whole history (fetch-depth: 0)" unless
        system("git", "-C", @top, "merge-base", from.to_s, to.to_s, out: File::NULL, err: File::NULL)
      git("rev-list", "--reverse", "--topo-order", "#{from}..#{to}").split.each { block.call(judge(_1)) }
    ensure
      (folder = @clone) && FileUtils.rm_rf(folder)
      @clone = nil
    end

    private

    # @rbs sha: String
    def judge(sha) #: Judged
      subject, parents = utf8(git("log", "-1", "--format=%s%x00%P", sha)).chomp.split("\0", 2)
      parent, other = parents.to_s.split
      earlier = parents.to_s.split.filter_map { @unchecked[_1] }.first
      @unchecked[sha] = earlier if earlier
      if other && adds_nothing?(sha, parent.to_s, other)
        return Judged.new(sha: sha, subject: subject, kinds: ["merge"], steps: [], assumptions: [], parts: [])
      elsif other || !parent
        reason = other ? "a merge of two lines of work, which nobody judged together: rebase one on the other" : "the first commit"
        @unchecked[sha] ||= sha[0, 9].to_s
        part = SameProgram::Part.new(line: 1, name: nil, reason: reason)
        return Judged.new(sha: sha, subject: subject, kinds: [], steps: [], assumptions: [], parts: [[".", part]])
      end
      steps = utf8(git("log", "-1", "--format=%(trailers:key=Tydy,valueonly,unfold)", sha)).lines.map(&:strip).reject(&:empty?)
      assumptions = [] #: Array[Hash[String, untyped]]
      parts = [] #: Array[[String, untyped]]
      if earlier && steps.any?
        @skipped_replays[earlier] += 1
        parts << [".", SameProgram::Part.new(line: 1, name: nil, reason: "#{earlier} changed what the type checker reads, and nobody has checked that yet, so this refactoring was not run again: put it before that commit, or in a change after it")]
        tree = parent
      else
        tree = steps.empty? ? parent : replay(parent, steps, assumptions, parts)
      end
      kinds = steps.empty? || !parts.empty? ? [] : ["refactoring"] #: Array[String]
      compare(tree, sha, kinds, assumptions, parts)
      Judged.new(sha: sha, subject: subject, kinds: kinds.uniq, steps: steps, assumptions: assumptions, parts: parts)
    end

    # Whether a merge only takes in a branch that already stood on the other
    # parent, as a pull request merged without a fast-forward does. Its
    # commits are judged one by one.
    # @rbs sha: String
    # @rbs parent: String
    # @rbs other: String
    def adds_nothing?(sha, parent, other) #: bool
      git("merge-base", parent, other).chomp == parent && changed(other, sha).empty?
    end

    # The tree that the steps give from the parent, or the parent where one
    # of them was not written.
    # @rbs parent: String
    # @rbs steps: Array[String]
    # @rbs assumptions: Array[Hash[String, untyped]]
    # @rbs parts: Array[[String, untyped]]
    def replay(parent, steps, assumptions, parts) #: String
      folder = checkout(parent)
      steps.each do |step|
        if (link = link_out(folder))
          parts << [".", SameProgram::Part.new(line: 1, name: nil, reason: "the link #{link} leads out of the project or to nothing, so no refactoring was run")]
          return parent
        end
        written, lines = @run.call(Shellwords.split(step).then { _1.first == "tydy" ? _1.drop(1) : _1 }, File.join(folder, @prefix))
        assumptions.concat(lines.filter_map { _1["assumption"] })
        next if written
        why = lines.filter_map { _1.dig("blocker", "reason") || _1.dig("result", "verdict") || _1["error"] }.first
        parts << [".", SameProgram::Part.new(line: 1, name: nil, reason: "`tydy #{step.delete_prefix("tydy ")}` was not written on the parent: #{why}")]
        return parent
      rescue ArgumentError => e # an open quote in the trailer
        parts << [".", SameProgram::Part.new(line: 1, name: nil, reason: "the trailer `#{step}` is no command: #{e.message}")]
        return parent
      end
      git("add", "-A", at: folder)
      git("write-tree", at: folder).chomp
    end

    # The first link in the clone that a write could follow out of it. A
    # step can move a link, so this is asked before each one.
    # @rbs folder: String
    def link_out(folder) #: String?
      top = File.realpath(folder)
      left = Dir.children(folder) - [".git"]
      while (path = left.pop)
        full = File.join(folder, path)
        if File.symlink?(full)
          next if full == @linked
          return path unless File.exist?(full) && File.realpath(full).start_with?("#{top}/") && !File.realpath(full).start_with?("#{top}/.git/")
        elsif File.directory?(full)
          left.concat(Dir.children(full).map { File.join(path, _1) })
        end
      end
    end

    # A clone that borrows the project's objects. The checker finds the
    # signatures of an RBS collection, which git does not hold, by a link.
    # @rbs sha: String
    def checkout(sha) #: String
      folder = @clone ||= Dir.mktmpdir("tydy-commits").tap do |dir|
        git("clone", "--quiet", "--shared", "--no-checkout", @top, dir)
        git("config", "core.hooksPath", File::NULL, at: dir)
      end
      git("checkout", "--quiet", "--force", "--detach", sha, at: folder)
      git("clean", "-ffdxq", at: folder)
      collection = File.join(@prefix, ".gem_rbs_collection")
      if File.directory?(File.join(@top, collection)) && !File.exist?(File.join(folder, collection))
        File.write(File.join(folder, ".git/info/exclude"), "/#{collection}\n")
        @linked = File.join(folder, collection)
        File.symlink(File.join(@top, collection), File.join(folder, collection))
      end
      folder
    end

    # @rbs tree: String
    # @rbs sha: String
    # @rbs kinds: Array[String]
    # @rbs assumptions: Array[Hash[String, untyped]]
    # @rbs parts: Array[[String, untyped]]
    def compare(tree, sha, kinds, assumptions, parts) #: void
      quiet = [] #: Array[String]
      files = changed(tree, sha)
      texts = {} #: Hash[String, String]
      read(files.flat_map { |_, modes, blobs| blobs.zip(modes).filter_map { |blob, mode| blob if FILES.include?(mode.to_s) } }.uniq) { |blob, text| texts[blob] = text }
      files.each do |path, modes, blobs|
        if modes.reject { _1 == NONE }.uniq.size > 1 || modes.any? { !FILES.include?(_1) && _1 != NONE }
          @unchecked[sha] ||= "#{sha[0, 9]} (#{path})"
          parts << [path, SameProgram::Part.new(line: 1, name: nil, reason: "the mode of the file changed, or it is a link or a submodule")]
          next
        end
        before, after = blobs.map { texts[_1] }
        @unchecked[sha] ||= "#{sha[0, 9]} (#{path})" if path.match?(CHECK) || typed(before) != typed(after)
        file = SameProgram.new(path.delete_prefix(@prefix), before, after)
        kinds << file.kind.to_s if file.kind
        quiet << path if %w[signatures documentation].include?(file.kind)
        file.parts.each { parts << [path, _1] }
      end
      unread(sha, quiet, assumptions, parts) unless quiet.empty?
    end

    # Each block of comments that says a type, with the code it stands at. A
    # line further down in a block may go on with the type.
    # @rbs text: String?
    def typed(text) #: Array[String]
      return [] unless text&.b&.match?(TYPED)
      text.b.lines.map(&:strip).slice_when { |a, _| !a.start_with?("#") }.map { _1.join("\n") }.grep(TYPED)
    end

    # Asked in the clone, which holds the project's objects and the replayed tree.
    # @rbs tree: String
    # @rbs sha: String
    def changed(tree, sha) #: Array[[String, [String, String], [String, String]]]
      git("diff-tree", "-r", "-z", "--raw", "--no-abbrev", "--no-renames", tree, sha, at: @clone || @top).split("\0").each_slice(2).filter_map do |meta, path|
        old, new, a, b = meta.to_s.delete_prefix(":").split
        [utf8(path.to_s), [old.to_s, new.to_s], [a.to_s, b.to_s]] if path
      end
    end

    # Prose and signatures change nothing as long as the program does not
    # read them. A string in the program that is the file's name says that it
    # may; one that holds only the ending, as "*.md", is an assumption. A
    # gemspec names the files to pack, which is not to read them.
    # @rbs sha: String
    # @rbs paths: Array[String]
    # @rbs assumptions: Array[Hash[String, untyped]]
    # @rbs parts: Array[[String, untyped]]
    def unread(sha, paths, assumptions, parts) #: void
      strings = strings_of(sha)
      paths.each do |path|
        name = File.basename(path)
        if (at = strings.find { |_, _, text| text == name || text.end_with?("/#{name}") })
          parts << [path, SameProgram::Part.new(line: 1, name: nil, reason: "the program names this file at #{at[0]}:#{at[1]}, so it may read it")]
        end
      end
      paths.map { File.extname(_1) }.uniq.each do |ending|
        at = strings.find { |_, _, text| text.end_with?(ending) } or next
        assumptions << { "path" => at[0], "line" => at[1], "reason" => "the program names #{ending} files here and does not read the ones this commit changed" }
      end
    end

    # Each string in the program's Ruby, with its place. A file is parsed once
    # for all the commits that hold the same text of it.
    # @rbs sha: String
    def strings_of(sha) #: Array[[String, Integer, String]]
      files = git("ls-tree", "-r", "-z", sha).split("\0").filter_map do |row|
        meta, path = row.split("\t", 2)
        mode, _, blob = meta.to_s.split
        inner = utf8(path.to_s).delete_prefix(@prefix)
        next if !FILES.include?(mode) || inner.match?(SameProgram::TESTS) || inner.end_with?(".gemspec")
        [utf8(path.to_s), blob.to_s] if inner.match?(SameProgram::RUBY) || File.extname(inner).empty?
      end
      read((files.map(&:last) - @strings.keys).uniq) do |blob, text|
        script = text.match?(/\A#!.*\bruby\b/)
        named = script || files.any? { |path, id| id == blob && path.to_s.match?(SameProgram::RUBY) }
        @strings[blob] = named ? literals(text) : []
      end
      files.flat_map { |path, blob| @strings.fetch(blob).map { |line, text| [path.to_s, line, text] } }
    end

    # @rbs text: String
    def literals(text) #: Array[[Integer, String]]
      found = [] #: Array[[Integer, String]]
      left = [Prism.parse(text).value] #: Array[Prism::Node]
      while (node = left.pop)
        found << [node.location.start_line, node.unescaped.b] if node.is_a?(Prism::StringNode)
        left.concat(node.compact_child_nodes.reverse)
      end
      found
    end

    # @rbs blobs: Array[String]
    # @rbs &block: (String, String) -> void
    def read(blobs, &block) #: void
      return if blobs.empty?
      out, status = Open3.capture2("git", "cat-file", "--batch", chdir: @clone || @top, binmode: true, stdin_data: blobs.join("\n"))
      raise Error, "git cat-file: could not read the files of the project" unless status.success?
      at = 0
      blobs.each do |blob|
        head = out.byteslice(at, out.byteindex("\n", at).to_i - at).to_s
        size = head.split.last.to_i
        block.call(blob, out.byteslice(at + head.bytesize + 1, size).to_s)
        at += head.bytesize + size + 2
      end
    end

    # @rbs text: String
    def utf8(text) #: String
      text.dup.force_encoding(Encoding::UTF_8).scrub
    end

    # @rbs args: Array[String]
    # @rbs at: String
    def git(*args, at: @top) #: String
      out, err, status = Open3.capture3("git", *args, chdir: at, binmode: true)
      raise Error, "git #{args.first}: #{err.strip.empty? ? "no such commit" : err.strip}" unless status.success?
      out
    end
  end
end
