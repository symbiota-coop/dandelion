# A step of a scheduled task (tasks/errands.rake): prints its label as it starts and again with how long it took, also if
# it fails. Output is flushed line by line, as Render timestamps lines as they arrive and Ruby otherwise buffers them
# when writing to a pipe, so a whole run's lines came in a batch or two.
#
# A step inside another one that raises is printed and reported, and the steps after it still run, so one organisation's
# expired token can't stop the rest of the night's errands. Once the outermost step has finished, it raises Errand::Failed
# naming the steps that failed, so the task still exits non-zero and Render marks the run as failed
module Errand
  class Failed < StandardError; end

  def self.step(label)
    $stdout.sync = true
    outermost = Thread.current[:errand_failures].nil?
    Thread.current[:errand_failures] = [] if outermost
    result = timed(label) { yield }
    failures = Thread.current[:errand_failures]
    raise Failed, "#{failures.length} step(s) failed: #{failures.join(', ')}" if outermost && failures.any?

    result
  rescue StandardError => e
    raise if outermost

    Thread.current[:errand_failures] << label
    puts "#{label} failed: #{e.full_message(highlight: false)}"
    ErrorReporting.capture_exception(e, tags: { errand: label })
    nil
  ensure
    Thread.current[:errand_failures] = nil if outermost
  end

  def self.timed(label)
    puts label
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    yield
  ensure
    puts "#{label}: #{duration(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started)}" if started
  end

  def self.duration(seconds)
    return format('%.1fs', seconds) if seconds < 60

    minutes, seconds = seconds.round.divmod(60)
    "#{minutes}m#{format('%02d', seconds)}s"
  end
end
