require File.expand_path("#{File.dirname(__FILE__)}/test_config.rb")
require_relative 'helpers/error_reporting_helpers'

# What /stats/packages says of the gems, npm packages, actions and Ruby we use: the version each is at, and the newer
# ones out of the 7-day cooldown (PackageVersions). RubyGems, npm, GitHub and ruby-lang.org are faked, answering 404 to
# what a test gives no answer for
class StatsPackagesTest < ActiveSupport::TestCase
  include Capybara::DSL
  include ErrorReportingHelpers

  # Stands in for Faraday and its connections, giving each URL's answer: JSON to be, text, or an error to raise
  class FakeRegistries
    attr_reader :timeouts

    def initialize(answers)
      @answers = answers
      @timeouts = Queue.new
    end

    def get(url, *)
      if block_given?
        request = Struct.new(:options).new(Faraday::RequestOptions.new)
        yield request
        @timeouts << [request.options.open_timeout, request.options.timeout]
      end
      answer = @answers[url]
      raise answer if answer.is_a?(Exception)

      Faraday::Response.new(status: answer ? 200 : 404, body: answer.is_a?(String) ? answer : answer.to_json, response_headers: {})
    end
  end

  def visit_packages(tab, answers)
    registries = FakeRegistries.new(answers)
    sign_in(FactoryBot.create(:account, admin: true))
    Faraday.stub(:get, registries.method(:get)) do
      Faraday.stub(:new, registries) { visit "/stats/packages?tab=#{tab}" }
    end
    assert page.has_css?('.nav-link.active[href="/stats/packages?tab=' + tab + '"]')
    registries
  end

  # A package's row: its cells' text, with check or unknown for the icons the major, minor and patch columns show
  def package_row(name)
    page.find(:xpath, "//table[contains(@id, '-table')]/tbody/tr[td[1][normalize-space()='#{name}']]").all('td').map do |cell|
      if cell.has_css?('.bi-check-lg', wait: 0) then 'check'
      elsif cell.has_css?('.bi-question-lg', wait: 0) then 'unknown'
      else cell.text
      end
    end
  end

  def package_links(name)
    page.find(:xpath, "//table[contains(@id, '-table')]/tbody/tr[td[1][normalize-space()='#{name}']]").all('td a[title]').map { |link| link[:href] }
  end

  def day(time)
    time.utc.strftime('%Y-%m-%d')
  end

  def locked_gem_version(name)
    Bundler::LockfileParser.new(File.read('Gemfile.lock')).specs.find { |spec| spec.name == name }.version.to_s
  end

  # A version with one part (0 is the major) raised by some, and those after it 0
  def bump(version, part, by: 1)
    segments = Gem::Version.new(version).segments.first(3)
    segments.fill(0, segments.size...3)
    segments.each_with_index.map { |segment, i| i < part ? segment : (i == part ? segment + by : 0) }.join('.')
  end

  def gem_answers(name, releases, **details)
    { "https://rubygems.org/api/v1/gems/#{name}.json" => { name: name, version: '0.0.1', **details },
      "https://rubygems.org/api/v1/versions/#{name}.json" => releases.map do |number, created_at, platform, prerelease|
        { number: number, created_at: created_at.utc.iso8601, platform: platform || 'ruby', prerelease: prerelease || false }
      end }
  end

  def npm_answers(name, releases, downloads: nil, **details)
    path = name.gsub('/', '%2F')
    { "https://registry.npmjs.org/#{path}" => { versions: releases.transform_values { {} }, time: releases.transform_values { |time| time.utc.iso8601 }, **details },
      "https://api.npmjs.org/downloads/point/last-week/#{path}" => downloads && { downloads: downloads } }
  end

  test 'the gems tab shows the version of each gem we have, and the newest releases a week old or more' do
    puma, mongoid, dragonfly, padrino = %w[puma mongoid dragonfly padrino].map { |name| locked_gem_version(name) }
    released = 90.days.ago
    platform_released = 80.days.ago
    registries = visit_packages(
      'gems',
      {
        # A major out of the cooldown, one still in it, and a prerelease
        **gem_answers('puma', [[puma, released], [bump(puma, 0), 8.days.ago], [bump(puma, 0, by: 2), 6.days.ago], [bump(puma, 0, by: 3), 30.days.ago, 'ruby', true]],
                      downloads: 1_234_567, homepage_uri: 'https://puma.example/', source_code_uri: 'https://code.example/puma', info: 'A web server. Fast.'),
        # A minor, and a patch below it
        **gem_answers('mongoid', [[mongoid, released], [bump(mongoid, 1), 20.days.ago], [bump(mongoid, 2), 30.days.ago]]),
        # Up to date, with a platform's gem pushed after the first
        **gem_answers('dragonfly', [[dragonfly, platform_released, 'arm64-darwin'], [dragonfly, released]]),
        # Its releases don't load, but the rest does
        **gem_answers('padrino', []).except('https://rubygems.org/api/v1/versions/padrino.json'),
        # Fails altogether
        'https://rubygems.org/api/v1/gems/redcarpet.json' => Faraday::ConnectionFailed.new('down')
      }
    )

    assert_equal ['puma', puma, bump(puma, 0), '', '', day(released), day(8.days.ago), '1,234,567', 'A web server'], package_row('puma').first(9)
    assert_equal ['https://puma.example/', 'https://code.example/puma'], package_links('puma')
    assert_equal ['mongoid', mongoid, 'check', bump(mongoid, 1), '', day(released), day(20.days.ago)], package_row('mongoid').first(7)
    assert_equal ['dragonfly', dragonfly, 'check', 'check', 'check', day(platform_released), day(released)], package_row('dragonfly').first(7)
    assert_equal ['padrino', padrino, 'unknown', 'unknown', 'unknown', '', ''], package_row('padrino').first(7)
    assert_equal ['redcarpet', '', 'unknown', 'unknown', 'unknown', '', '', ''], package_row('redcarpet').first(8)
    # A registry that stops answering holds a request for a few seconds at most
    timeouts = Array.new(registries.timeouts.size) { registries.timeouts.pop }
    assert_equal [[5, 10]], timeouts.uniq
  end

  test "a platform gem's release date is its own platform's, whose name the lockfile adds to its version" do
    version, platform = PackageVersions.send(:installed_gem_version, 'nokogiri').split('-', 2)
    assert platform
    own = 80.days.ago.change(usec: 0)
    first = 90.days.ago.change(usec: 0)
    registries = FakeRegistries.new(gem_answers('nokogiri', [[version, first], [version, own, platform]]))
    nokogiri = Faraday.stub(:get, registries.method(:get)) { PackageVersions.gem_info('nokogiri') }

    assert_equal "#{version}-#{platform}", nokogiri[:version]
    assert_equal [own, first], nokogiri.values_at(:release_date, :latest_release_date)
    assert_equal [version], nokogiri[:available_versions]
  end

  test 'the gems tab compares the Ruby running the app with ruby-lang.org\'s stable releases' do
    newer = bump(RUBY_VERSION, 0)
    released = 100.days.ago
    releases = [[RUBY_VERSION, released], [newer, 9.days.ago], [bump(newer, 0), 2.days.ago], ["#{bump(newer, 0)}-rc1", 30.days.ago]]
    yaml = releases.map { |version, time| "- version: #{version}\n  date: #{day(time)}\n" }.join

    visit_packages('gems', 'https://raw.githubusercontent.com/ruby/www.ruby-lang.org/master/_data/releases.yml' => yaml)

    ruby = package_row('ruby')
    # Beside a badge, where the Gemfile asks for another
    assert ruby[1].start_with?(RUBY_VERSION)
    assert_equal [newer, '', '', day(released), day(9.days.ago), '', 'The Ruby running the app'], ruby[2..8]
    assert_equal ['https://www.ruby-lang.org/', 'https://github.com/ruby/ruby'], package_links('ruby')
  end

  test 'the npm tab shows each pinned package against npm\'s releases a week old or more, and reports one that fails' do
    json = JSON.parse(File.read('package.json'))['devDependencies']
    eslint = json['eslint']
    eslint_js = json['@eslint/js']
    override = JSON.parse(File.read('mcp/package.json'))['overrides']['basic-ftp']
    answers = {
      **npm_answers('eslint', { eslint => 60.days.ago, bump(eslint, 2) => 8.days.ago, bump(eslint, 2, by: 2) => 6.days.ago, "#{bump(eslint, 0)}-beta.1" => 30.days.ago },
                    downloads: 9_876, homepage: 'https://eslint.example/', repository: { url: 'git+ssh://git@github.com/eslint/eslint.git' }, description: 'A linter. For JavaScript'),
      # A scoped name is escaped in the URL. Its downloads don't load
      **npm_answers('@eslint/js', { eslint_js => 60.days.ago }),
      **npm_answers('basic-ftp', { override => 50.days.ago }),
      'https://api.npmjs.org/downloads/point/last-week/basic-ftp' => ArgumentError.new('unexpected'),
      'https://registry.npmjs.org/globals' => '<html>not JSON'
    }
    reported = reported_exceptions { visit_packages('npm', answers) }

    assert_equal ['eslint', eslint, 'check', 'check', bump(eslint, 2), day(60.days.ago), day(8.days.ago), '9,876', 'A linter'], package_row('eslint').first(9)
    assert_equal ['https://eslint.example/', 'https://github.com/eslint/eslint'], package_links('eslint')
    assert_equal ['@eslint/js', eslint_js, 'check', 'check', 'check', day(60.days.ago), day(60.days.ago), ''], package_row('@eslint/js').first(8)
    basic_ftp = package_row('basic-ftp')
    assert_equal ['check', 'check', 'check', day(50.days.ago), day(50.days.ago), ''], basic_ftp[2..7]
    assert_equal 'mcp/package.json', basic_ftp.last
    # A 404, and an answer that isn't JSON
    assert_equal ['postcss', json['postcss'], 'unknown', 'unknown', 'unknown', '', '', ''], package_row('postcss').first(8)
    assert_equal ['globals', json['globals'], 'unknown', 'unknown', 'unknown', '', '', ''], package_row('globals').first(8)
    assert_equal ['ArgumentError', 'JSON::ParserError'], reported.map { |error| error.class.name }.sort
  end

  test 'the frontend tab shows each package the app loads from the CDN, and the templates that load it' do
    versions = JSON.parse(File.read('frontend/package.json'))['dependencies']
    flatpickr = versions['flatpickr']
    fullcalendar = versions['fullcalendar']

    visit_packages('frontend', npm_answers('flatpickr', { flatpickr => 40.days.ago, bump(flatpickr, 0) => 10.days.ago, bump(flatpickr, 0, by: 2) => 1.day.ago }, downloads: 5_000))

    flatpickr_row = package_row('flatpickr')
    assert_equal ['flatpickr', flatpickr, bump(flatpickr, 0), '', '', day(40.days.ago), day(10.days.ago), '5,000'], flatpickr_row.first(8)
    assert_equal 'Every page', flatpickr_row.last
    fullcalendar_row = package_row('fullcalendar')
    assert_equal ['fullcalendar', fullcalendar, 'unknown', 'unknown', 'unknown'], fullcalendar_row.first(5)
    templates = fullcalendar_row.last.split
    assert templates.any?
    templates.each { |template| assert_match(/cdn_tag[ (]+['"]fullcalendar['"]/, File.read("app/views/#{template}.erb")) }
    assert page.has_css?(%(tr[data-file-urls*="/npm/flatpickr@#{flatpickr}/dist/flatpickr.min.js"]))
  end

  test 'the actions tab shows each action the workflows use against its GitHub releases a week old or more' do
    checkout = File.read('.github/workflows/package-updates.yml')[%r{actions/checkout@\S+ # v(\S+)}, 1]
    release = ->(version, time, **options) { { tag_name: "v#{version}", published_at: time.utc.iso8601, draft: false, prerelease: false, **options } }
    visit_packages(
      'actions',
      'https://api.github.com/repos/actions/checkout' => { stargazers_count: 4321, homepage: 'https://checkout.example/', html_url: 'https://github.com/actions/checkout', description: 'Checks out. Really' },
      'https://api.github.com/repos/actions/checkout/releases' => [
        release.(checkout, 70.days.ago), release.(bump(checkout, 1), 8.days.ago), release.(bump(checkout, 1, by: 2), 6.days.ago),
        release.(bump(checkout, 0), 30.days.ago, prerelease: true), release.(bump(checkout, 0, by: 2), 30.days.ago, draft: true)
      ]
    )

    checkout_row = package_row('actions/checkout')
    assert_equal ['actions/checkout', checkout, 'check', bump(checkout, 1), '', day(70.days.ago), day(8.days.ago), '4,321', 'Checks out'], checkout_row.first(9)
    assert_includes checkout_row.last.split, '.github/workflows/package-updates.yml'
    # GitHub refuses the rest
    setup_node = package_row('actions/setup-node')
    assert_match(/\A\d/, setup_node[1])
    assert_equal ['unknown', 'unknown', 'unknown', '', '', ''], setup_node[2..7]
    # Actions in this repository aren't listed
    assert page.has_no_link?(text: 'bug-review')
  end
end
