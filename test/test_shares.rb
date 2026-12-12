require 'json'

# Splits test files into shares that take about as long as each other, by how long each file took last time: CI's
# test jobs (run as a script, below, by the workflow's plan job) and each job's processes (rake test:parallel). Plain
# Ruby, needing no gems, so the plan job needs no bundle
module TestShares
  ROOT = File.expand_path('..', __dir__)

  # Every test file, named by its path in test/, but lint_test.rb, which the lint job runs
  def self.test_files
    Dir[File.join(ROOT, 'test/**/*_test.rb')].map { |path| path.delete_prefix(File.join(ROOT, 'test/')).delete_suffix('_test.rb') }.sort - ['lint']
  end

  def self.tests_in(name)
    path = File.join(ROOT, "test/#{name}_test.rb")
    File.exist?(path) ? File.read(path, encoding: 'UTF-8').scan(/^\s*test\s+['"]/).length : 0
  end

  # The seconds each of names is expected to take: its time in times (keyed by test/<name>_test.rb) or, with no time
  # yet (a new file), its number of tests at the average time a test of the others took
  def self.weights(names, times)
    timed = names.select { |name| times.key?("test/#{name}_test.rb") }
    per_test = timed.empty? ? 1.0 : timed.sum { |name| times["test/#{name}_test.rb"] } / [timed.sum { |name| tests_in(name) }, 1].max
    names.to_h { |name| [name, times["test/#{name}_test.rb"] || (tests_in(name) * per_test)] }
  end

  # names split into at most count shares: slowest first, each to the share with least so far. Ties go by name, so
  # the same times always give the same shares
  def self.split(weights, count)
    shares = Array.new([count, weights.length].min) { [] }
    weights.sort_by { |name, seconds| [-seconds, name] }.each do |name, _seconds|
      shares.each_with_index.min_by { |share, index| [share.sum { |n| weights[n] }, index] }.first << name
    end
    shares
  end

  def self.times_from(file)
    file && File.exist?(file) ? JSON.parse(File.read(file)) : {}
  end
end

# ruby test/test_shares.rb <shares> [times file]: CI's test matrix, as JSON, each share's files sorted
if $PROGRAM_NAME == __FILE__
  count = Integer(ARGV.fetch(0))
  weights = TestShares.weights(TestShares.test_files, TestShares.times_from(ARGV[1]))
  shares = TestShares.split(weights, count)
  matrix = shares.each_with_index.map do |share, index|
    { 'shard' => index + 1, 'seconds' => share.sum { |name| weights[name] }.round, 'files' => share.sort.join(' ') }
  end
  puts JSON.generate(matrix)
end
