# frozen_string_literal: true

# Runs the tests in several processes of one machine and reports them as one
# run. Most tests compute in Ruby, where threads only take turns.
#
# The processes are forks made after every test file is loaded, and each
# takes the next test when it is done with one, so no list of times has to be
# kept to deal them out evenly. The parent runs no test: it gives each result
# to Minitest's own reporters, so the options, the seed, and the summary are
# those of a run in one process.
module Spread
  # Each number a process takes from the queue has this many bytes. A read of
  # so few from a pipe is never cut in two.
  ENTRY = 4

  def self.processes
    Integer(ENV.fetch("TYDY_TEST_PROCESSES", Etc.nprocessors))
  end

  def run_all_suites(reporter, options)
    tests = Minitest::Runnable.runnables.shuffle.flat_map { |suite| suite.filter_runnable_methods(options).map { [suite, _1] } }
    count = [Spread.processes, tests.size].min
    return super if count < 2

    queue, entries = IO.pipe(binmode: true)
    workers = Array.new(count) { start(tests, queue, entries) }
    queue.close
    # Written by a thread: a pipe takes only so much before someone reads it.
    writer = Thread.new do
      tests.each_index { entries.write([_1].pack("N")) }
    rescue Errno::EPIPE
      nil # Every process is gone. The tests with no result are named below.
    ensure
      entries.close
    end

    lock = Mutex.new
    missing = tests.each_index.to_a
    workers.map do |pid, results|
      Thread.new do
        until results.eof?
          index, result = Marshal.load(results)
          lock.synchronize do
            missing.delete(index)
            reporter.prerecord(*tests.fetch(index))
            reporter.record(result)
          end
        end
        Process.wait(pid)
      end
    end.each(&:join)
    writer.join
    # A process that dies takes its test with it, and a run must not pass
    # without one.
    abort "No result from #{missing.map { tests.fetch(_1).join("#") }.join(", ")}" unless missing.empty?
  end

  private

  def start(tests, queue, entries)
    results, out = IO.pipe(binmode: true)
    pid = fork do
      entries.close
      results.close
      # sysread, since read would fill a buffer with entries of the others.
      loop do
        index = queue.sysread(ENTRY).unpack1("N")
        suite, name = tests.fetch(index)
        out.write(Marshal.dump([index, suite.new(name).run]))
      rescue EOFError
        break
      end
      out.close
      $stdout.flush
      # Not exit: the parent's own handlers, Minitest's among them, are not
      # this process's to run.
      exit!(0)
    end
    out.close
    [pid, results]
  end
end
