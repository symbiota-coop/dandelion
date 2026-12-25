# Tests our own checks (AGENTS.md, Linting): the Dandelion cops, the erb_lint linters, the ESLint, Stylelint and
# Herb rules, and script/lint. It doesn't boot the app, so it runs without foreman or Mongo:
#
#   bundle exec ruby -I test test/lint_test.rb
#
# The ESLint, Stylelint and Herb tests need them installed (npm ci), and skip without them; CI's lint job runs them.
require 'json'
require 'minitest/autorun'
require 'open3'
require 'rake'
require 'tmpdir'
require 'yaml'
require 'rubocop'
require 'erb_lint/all'
require_relative '../lib/doc_claims'
require_relative '../lib/locale_files'
require_relative '../lib/relative_translation_keys'
require_relative '../lib/route_marks'
require_relative '../lib/translation'
require_relative 'test_shares'

class LintTest < Minitest::Test
  ROOT = File.expand_path('..', __dir__)
  RUBOCOP_CONFIG = RuboCop::ConfigStore.new.for_file(File.join(ROOT, 'app/x.rb'))
  DANDELION_COPS = RuboCop::Cop::Registry.global.select { |cop| cop.department == :Dandelion }
  BOOTSTRAP_4 = JSON.parse(File.read(File.join(ROOT, 'config/bootstrap4_leftovers.json'), encoding: 'UTF-8'))

  # app/locale's text in a language, kept for the tests after, as reading it parses every file
  def locale_texts(locale)
    @@locale_texts ||= {}
    @@locale_texts[locale] ||= LocaleFiles.texts(locale)
  end

  # A file a cop checks: one in its Include, if it has one (Dandelion/RailsController only checks controllers)
  def cop_path(cop)
    (RUBOCOP_CONFIG.for_cop(cop)['Include']&.first || 'app/**/*.rb').sub('**/*', 'x')
  end

  # The offenses one cop finds in some Ruby, in a file it checks
  def cop_offenses(cop, code, path = cop_path(cop))
    source = RuboCop::ProcessedSource.new(code, RUBOCOP_CONFIG.target_ruby_version, File.join(ROOT, path))
    source.config = RUBOCOP_CONFIG
    source.registry = RuboCop::Cop::Registry.global
    RuboCop::Cop::Team.mobilize([cop], RUBOCOP_CONFIG, raise_error: true).investigate(source).offenses
  end

  # The bad and good code in a cop's @example, as its comment shows them
  def cop_examples(cop)
    path = File.join(ROOT, '.rubocop/dandelion', "#{cop.cop_name.delete_prefix('Dandelion/').gsub(/(?<!^)([A-Z])/, '_\1').downcase}.rb")
    comment = File.read(path)[/# @example\n((?:\s*#.*\n)+?)\s*class /, 1]
    lines = comment.lines.map { |line| line.sub(/\A\s*# ?/, '').delete_prefix('  ') }
    sections = lines.slice_before { |line| line.match?(/\A# (bad|good)$/) }.to_h { |section| [section.first[/bad|good/], section.drop(1).join] }
    [sections.fetch('bad'), sections.fetch('good')]
  end

  # The cases in a cop's bad example: each top-level statement, or, where blank lines split it into paragraphs (for a cop
  # about a sequence of statements), each paragraph. Each as its [first line, last line]
  def bad_cases(code)
    if code.strip.include?("\n\n")
      code.lines.each_with_index.chunk_while { |(line, _), _| line.strip != '' }.filter_map do |chunk|
        lines = chunk.reject { |line, _| line.strip.empty? }.map { |_, index| index + 1 }
        [lines.first, lines.last] if lines.any?
      end
    else
      ast = RuboCop::ProcessedSource.new(code, RUBOCOP_CONFIG.target_ruby_version).ast
      (ast.begin_type? ? ast.children : [ast]).map { |statement| [statement.first_line, statement.last_line] }
    end
  end

  def test_each_cop_flags_each_bad_example_and_no_good_one
    DANDELION_COPS.each do |cop|
      bad, good = cop_examples(cop)
      flagged = cop_offenses(cop, bad).map(&:line).uniq
      bad_cases(bad).each do |first, last|
        assert flagged.any? { |line| (first..last).cover?(line) }, "#{cop.cop_name} misses its bad example: #{bad.lines[(first - 1)..(last - 1)].join.strip}"
      end
      assert_empty cop_offenses(cop, good).map(&:message), "#{cop.cop_name} flags its good example"
    end
  end

  def test_cop_edge_cases
    {
      'Dandelion/ParamsBlank' => { 'params[:a][:b].present?' => 1, 'params.fetch(:a).present?' => 0, 'foo.dig(:a).present?' => 0, 'x.blank?' => 0 },
      'Dandelion/MongoidOrder' => { "x&.order_by('a asc')" => 1, 'x.order({ a: 1 })' => 1, 'x.order(:a.desc, :b.asc)' => 1, "x.order('a asc')" => 0, 'x.order(y)' => 0, 'x.order' => 0, 'order(a: 1)' => 0 },
      'Dandelion/PartialSymbol' => { "partial 'x'" => 1, 'erb "a/\#{b}"' => 1, "cp('x', key: 'y')" => 1, "partial :'a/b', locals: { c: 'd' }" => 0, 'erb x' => 0, "x.partial('y')" => 0 },
      'Dandelion/CapybaraRefuteHas' => {
        'refute has_css?(".x")' => 1, 'assert_equal false, page.has_sibling?("x")' => 1, 'assert_equal true, page.has_css?(".x")' => 0,
        'assert page.has_css?(".x")' => 0, 'refute page.has_no_css?(".x")' => 0, 'refute foo.valid?' => 0
      },
      'Dandelion/Try' => { 'x.try { |y| y.z }' => 1, 'x&.try(:y, 1)' => 1, 'x.try!(:y)' => 1, 'try(:y)' => 1, 'x&.y' => 0, 'x.try' => 0 },
      'Dandelion/RefuteNot' => {
        'assert_not x, "y"' => 1, 'assert !x.y?' => 1, 'assert !!x' => 1, 'assert_not !x' => 1, 'assert((not x))' => 1,
        'assert !(a && b), "y"' => 1, 'assert x' => 0, 'refute x' => 0, 'assert !x == y' => 0
      },
      'Dandelion/UncheckedSave' => {
        "x.save\ny" => 1, "x&.create(a: 1)\ny" => 1, "x.save if z\ny" => 1, "if z\n  x.update_attributes(a)\nend\ny" => 1, "begin\n  x.save\nrescue Foo\nend\ny" => 1,
        "case z\nwhen 1 then x.save\nend\ny" => 1, "x.save!\ny" => 0, "a = x.save\ny" => 0, "a = begin\n  x.save\nrescue Foo\nend\ny" => 0, "if x.save\n  z\nend\ny" => 0,
        "halt 422 unless x.save\ny" => 0, "x.create(a: 1).b\ny" => 0, "def z\n  y\n  x.save\nend" => 0, "save\ny" => 0
      },
      'Dandelion/MongoidWhere' => { "where('this.a < this.b')" => 1, 'where(a: 1)' => 1, 'x&.where(a: 1)' => 1 },
      'Dandelion/HttpTimeout' => {
        '::Faraday.post(url, timeout)' => 1, 'Faraday.get(url, { open_timeout: 5 })' => 1, 'Faraday.new { |f| f.options.open_timeout = 5 }' => 1,
        'Faraday.get(url) { |r| r.options.timeout = 5 }' => 0, 'Faraday.new(request: { timeout: 5 })' => 0, 'Faraday.default_adapter' => 0,
        'Net::HTTP.start(host, 443, open_timeout: 5) { |http| http.request(r) }' => 1, 'Net::HTTP.post_form(uri, read_timeout: 5)' => 1, 'Net::HTTP::Get.new(uri)' => 0,
        'HTTP.get(url)' => 1, '::HTTP.headers(a).post(url, json: b)' => 1, 'HTTP.timeout(5).get(url)' => 0, 'HTTP.auth(a).timeout(5).get(url)' => 0,
        'HTTP.merge(max_redirects: 0)' => 0, 'HTTP::Client.new.get(url)' => 0
      },
      'Dandelion/MongoidIn' => { 'x&.in(id: y)' => 1, 'x.any_in(id: y)' => 1, 'not_in(id: y)' => 1, 'x.nin(id: y)' => 1, 'x.and(:id.in => y)' => 0, 'x.in(y)' => 0 },
      'Dandelion/MongoidOr' => { 'x.or(a: 1)' => 1, 'a or b' => 0, 'x.any_of({ a: 1 }, { b: 1 })' => 1, 'any_of({ a: 1 }, { b: 1 })' => 1, 'x&.any_of(a: 1)' => 1, "x.and('$or' => [{ a: 1 }])" => 0 },
      'Dandelion/UntranslatedString' => {
        'flash.now[:error] = "Oops"' => 1, %(flash[:notice] = "Deleted \#{n} things") => 1, %(flash[:notice] = "<i></i> \#{t('x.y')}") => 0,
        "link_to 'Edit', path, data: { confirm: 'Sure?' }" => 2, "button_to 'Go', path" => 1, "f.text_block :name, placeholder: 'Your name'" => 1,
        "link_to path, 'aria-label': 'Close' do\nend" => 1, "errors.add(:base, 'Too long')" => 1, 'errors.add(:base, :too_long)' => 0,
        "link_to '×', path" => 0, "x[:notice] = 'Hi'" => 0
      },
      'Dandelion/ErrorReporting' => { 'Sentry.capture_message("x")' => 1, '::Sentry.capture_exception(e)' => 1, 'ErrorReporting.capture_exception(e)' => 0 },
      'Dandelion/ValidateBlock' => { 'validate :name_is_short' => 0, 'validate { errors.add(:name, "x") }' => 1 },
      'Dandelion/DateToday' => {
        '::Date.today' => 1, 'Date.today - 7' => 1, 'Time.now.to_date' => 1, 'Time.zone.today' => 0, 'Time.now.utc.to_date' => 0, 'Date.current' => 0,
        'Time.zone.now.to_date' => 0, 'event.start_time.to_date' => 0, 'Time.new(2026, 1, 1).to_date' => 0, 'x.today' => 0
      },
      'Dandelion/CapybaraHasNoAfterClick' => {
        "click_link 'x'\nassert has_no_link?('x')" => 1, "find('.x').click\nassert_no_selector('.y')" => 1,
        "accept_confirm { click_button 'x' }\nassert page.has_no_css?('.y')" => 1, "click_button 'x'\nvisit '/'\nassert page.has_no_css?('.y')" => 0,
        "dismiss_prompt { click_on 'x' }\nassert page.has_no_css?('.y')" => 0, "fill_in 'x', with: 'y'\nassert page.has_no_css?('.y')" => 0
      },
      'Dandelion/CapybaraCurrentPath' => {
        'assert_equal "/x", page.current_path' => 1, 'x = current_url' => 1, %(assert page.has_current_path?("/x"), "Got \#{page.current_path}") => 0,
        'session.current_path' => 0
      },
      'Dandelion/TestInstanceVariable' => {
        "test 'x' do\n  @a ||= 1\nend" => 1, "it 'x' do\n  @a = 1\nend" => 0, "def setup_a\n  @a = 1\nend\ntest 'x' do\n  @a = 2\nend" => 0
      },
      'Dandelion/ConcernInclude' => {
        "included do\n  include Searchable, Taggable\nend" => 2, "included do\n  include ::Searchable\nend" => 0, 'include Searchable' => 0,
        "included do\n  include Mongoid::Document\nend" => 0, "class_methods do\n  include Searchable\nend" => 0, "x.included do\n  include Searchable\nend" => 0
      },
      'Dandelion/IpRateLimit' => {
        "Rack::Attack.throttle('x', limit: 1, period: 1) { |request| real_ip.call(request) if request.post? }" => 1,
        "::Rack::Attack.throttle('x', limit: 1, period: 1) { |r| r.env['HTTP_CF_CONNECTING_IP'] }" => 1,
        "Rack::Attack.throttle('x', limit: 1, period: 1) { |r| \"\#{r.user_agent}:\#{r.path}\" }" => 0,
        "Rack::Attack.throttle('x', limit: 1, period: 1) { |recipient| recipient.email }" => 0, 'x.throttle { |r| r.ip }' => 0,
        "Rack::Attack.blocklist('x') { |r| r.ip.start_with?('10.') }" => 0
      },
      'Dandelion/MongoidIndex' => { 'index slug: 1' => 1, 'index' => 0, 'events.index(1)' => 0 },
      'Dandelion/CallbackDefault' => {
        'self.x = 0 unless x' => 1, 'self.x = 0 if x.nil?' => 1, 'self.x = [] if x.blank?' => 1, 'self.x = 0 if !x' => 1, "if x.nil?\n  self.x = 0\nend" => 1,
        'self.x ||= :a' => 1, 'self.x = 0 if y.nil?' => 0, 'self.x = 0 unless y' => 0, 'self.x = nil if x.blank?' => 0, 'self.x = y if x.nil?' => 0,
        'self.x = 0 if x.nil? && y' => 0, 'self.x = 0 if x' => 0, 'self.x ||= 1 if new_record?' => 0, 'y.x ||= 1' => 0, 'y.x = 0 unless x' => 0,
        "if x.nil?\n  self.x = 0\n  self.y = 1\nend" => 0
      },
      'Dandelion/MailgunDirect' => {
        'Mailgun::Client.new(key, region)' => 1, '::Mailgun::BatchMessage.new(client, host)' => 1, 'Mailgun::Tags.new(client)' => 0,
        'Mailgun::BatchMessage.stub(:new, email) { x }' => 0, 'Mailer.deliver(:csv, to: account, subject: "x")' => 0
      },
      'Dandelion/Redcarpet' => { '::Redcarpet::Render::HTML.new' => 1, 'Redcarpet' => 1, 'Foo::Redcarpet' => 0, 'MarkdownRenderer.render(x)' => 0 },
      'Dandelion/RichText' => {
        'Sanitize.fragment(x)' => 1, 'Sanitize::Config::DANDELION' => 1, '::Sanitize.fragment(x, Sanitize::Config::IFRAMES)' => 2, 'Foo::Sanitize' => 0,
        'rich_text(x, links: true)' => 0, 'strip_html(x)' => 0, 'EmailHelper.rich_text(x)' => 0
      },
      'Dandelion/SlugLookup' => {
        'Gathering.find_by(slug: params[:gathering_slug], x: 1)' => 1, 'Event&.find(params[:event_slug])' => 1, 'Event.find(params[:event_id])' => 0,
        'organisation.activities.find(params[:id])' => 0, 'Order.find(params[:id])' => 0, 'Event.find(id)' => 0, 'Event.find_by(slug: slug)' => 0,
        'Organisation.find_by_slug_or_id(slug: params[:organisation_slug]) || not_found' => 1, 'Account.find_by_slug_or_id(slug: params[:username]) || not_found' => 1,
        'Organisation.find_by_slug_or_id(slug: params[:slug])' => 0, 'Event.find_by_slug_or_id(slug: params[:cohost]) || not_found' => 0,
        'activity_from_params || not_found' => 1, 'x || not_found' => 0
      },
      'Dandelion/GatheringScope' => {
        'Shift.find(params[:id])' => 1, 'Membership&.find(params[:membership][:id])' => 1, 'Team.find_by(id: params[:team_id], x: 1)' => 1,
        '@gathering.shifts.find(params[:id])' => 0, 'Shift.find(id)' => 0, 'Event.find(params[:id])' => 0, 'Gathering.find_by_slug_or_id(slug: params[:slug])' => 0
      },
      'Dandelion/GatheringPermission' => {
        "get '/g/:slug/x' do\n  erb :x\nend" => 1, "post '/g/:slug/x' do\nend" => 1, "post '/g/:slug/x' do\n  halt unless y\n  z\nend" => 1,
        "post '/g/:slug/x' do\n  halt 403 unless y\n  z\nend" => 0, "get '/g/:slug/x' do\n  membership_required!\n  erb :x\nend" => 0,
        "get '/events/:slug' do\n  erb :x\nend" => 0, "get '/g/new' do\n  erb :x\nend" => 0
      },
      'Dandelion/RedundantMembershipLookup' => {
        "get '/g/:slug/x' do\n  @membership = @gathering.memberships.find_by(account: current_account)\n  gathering_admins_only!\nend" => 1,
        "get '/g/:slug/x' do\n  own_or_gathering_admins_only!(@shift)\n  @membership ||= @gathering.memberships.find_by(account: current_account)\nend" => 1,
        "get '/g/:slug/x' do\n  membership_required!(@gathering, site_admins: false)\n  @membership = @gathering.memberships.find_by(account: current_account)\nend" => 1,
        # Another account's membership, another gathering's, or a lookup that isn't the viewer's
        "get '/g/:slug/x' do\n  membership_required!(@gathering, account)\n  @membership = @gathering.memberships.find_by(account: current_account)\nend" => 0,
        "get '/g/:slug/x' do\n  membership_required!(other)\n  @membership = @gathering.memberships.find_by(account: current_account)\nend" => 0,
        "get '/g/:slug/x' do\n  membership_required!\n  @membership = @gathering.memberships.find_by(account: account)\nend" => 0,
        # Each route is on its own
        "get '/g/:slug/x' do\n  membership_required!\nend\nget '/g/:slug' do\n  @membership = @gathering.memberships.find_by(account: current_account)\nend" => 0
      },
      'Dandelion/RailsController' => {
        'params[:event].permit(:name)' => 1, 'skip_before_action :x' => 1, 'pdf.render' => 0, 'EmailHelper.render(:x)' => 0,
        'require "x"' => 0, 'x.respond_to?(:y)' => 0, 'event.permit(:x)' => 0
      }
    }.each do |name, cases|
      cop = RuboCop::Cop::Registry.global.find_by_cop_name(name)
      cases.each { |code, count| assert_equal count, cop_offenses(cop, code).size, "#{name} on #{code}" }
    end
  end

  def test_rails_controller_only_checks_controllers
    cop = RuboCop::Cop::Registry.global.find_by_cop_name('Dandelion/RailsController')
    assert_empty cop_offenses(cop, 'render :show', 'app/helpers/x.rb')
  end

  def test_gathering_permission_only_checks_controllers
    cop = RuboCop::Cop::Registry.global.find_by_cop_name('Dandelion/GatheringPermission')
    assert_empty cop_offenses(cop, "get '/g/:slug/x' do\n  erb :x\nend", 'lib/x.rb')
  end

  def test_redundant_membership_lookup_only_checks_controllers
    cop = RuboCop::Cop::Registry.global.find_by_cop_name('Dandelion/RedundantMembershipLookup')
    assert_empty cop_offenses(cop, "get '/g/:slug/x' do\n  membership_required!\n  @membership = @gathering.memberships.find_by(account: current_account)\nend", 'lib/x.rb')
  end

  # The size limits in .rubocop.yml: a method at each passes and one past it fails, as a warning, which fails CI
  def test_method_limits
    lines = ->(count) { "def x\n#{"  y\n" * count}end" }
    ifs = ->(count) { "def x\n#{"  y if z\n" * count}end" }
    nested = ->(depth) { "#{"if x\n" * depth}y\n#{"end\n" * depth}" }
    {
      'Metrics/MethodLength' => {
        lines.call(60) => 0, lines.call(61) => 1, lines.call(60).sub('  y', "  # a comment\n\n  y") => 0,
        "def x\n  {\n#{"    y: 1,\n" * 70}  }\nend" => 0, "def x\n  [\n#{"    y,\n" * 70}  ]\nend" => 0, "def x\n  <<~Y\n#{"    y\n" * 70}  Y\nend" => 0,
        "get '/x' do\n#{"  y\n" * 70}end" => 0, "class_methods do\n#{"  y\n" * 70}end" => 0, "test 'x' do\n#{"  y\n" * 70}end" => 0
      },
      'Metrics/PerceivedComplexity' => { ifs.call(24) => 0, ifs.call(25) => 1 },
      'Metrics/BlockNesting' => { nested.call(3) => 0, nested.call(4) => 1 }
    }.each do |name, cases|
      cop = RuboCop::Cop::Registry.global.find_by_cop_name(name)
      cases.each do |code, count|
        offenses = cop_offenses(cop, code, 'app/x.rb')
        assert_equal count, offenses.size, "#{name} on #{code}"
        assert(offenses.all? { |offense| offense.severity == :warning }, "#{name} wouldn't fail CI")
      end
    end
  end

  # The most lines a file of each kind may have (JavaScript's is max-lines in eslint.config.mjs), not counting blank lines
  # and comments, so explaining something never puts a file over. Split one that reaches its limit by what its parts do.
  # Built and vendored files don't count
  FILE_LIMITS = {
    'Ruby' => [%r{\A(?!test/|ckeditor/|vendor/).+\.(rb|rake)\z|\Ascript/(lint|i18n_verify)\z}, 500],
    'tests' => [%r{\Atest/.+\.rb\z}, 650],
    'templates' => [%r{\Aapp/views/.+\.erb\z}, 300],
    'stylesheets' => [%r{\Aapp/assets/stylesheets/(?!bootstrap5\.css).+\.s?css\z}, 400]
  }.freeze
  # Files that were over their kind's limit when it was set, each with a limit a little above its size then, so that it can't
  # keep growing. Lower one when its file shrinks; don't add a file, or raise one, instead of splitting it
  FILE_LIMIT_EXCEPTIONS = {
    'app/assets/stylesheets/app.css' => 2_900, # the whole site's styles: a page's own go in a file only it loads
    'app/views/design.erb' => 1_650, # the design guide, one page showing every component
    'app/views/events_build/build.erb' => 400, # the event form, one form of many fields
    'app/views/wheel_of_the_year.erb' => 850, # a page of its own outside the layout, with its styles and script in it
    'test/accounts/accounts_test.rb' => 800,
    'test/lint_test.rb' => 1_500 # has the cases for every check, so grows a little with each new one
  }.freeze

  def code_lines(path, source)
    comments =
      case path
      when /css\z/ then %r{/\*.*?\*/}m
      when /\.erb\z/ then /<%#.*?%>|<!--.*?-->/m
      else /^\s*#.*$/
      end
    source.gsub(comments, '').lines.count { |line| !line.strip.empty? }
  end

  # The limit a file is over, or nil
  def file_limit_exceeded(path, source)
    _, limit = FILE_LIMITS.values.find { |files, _| path.match?(files) }
    limit = FILE_LIMIT_EXCEPTIONS.fetch(path, limit)
    limit if limit && code_lines(path, source) > limit
  end

  def test_file_length
    output, = Open3.capture2('git', 'ls-files', '-z', chdir: ROOT)
    # A file deleted but not yet staged is still listed
    paths = output.split("\0").select { |path| FILE_LIMITS.values.any? { |files, _| path.match?(files) } && File.exist?(File.join(ROOT, path)) }
    assert_empty FILE_LIMIT_EXCEPTIONS.keys - paths, 'FILE_LIMIT_EXCEPTIONS names files that are gone'
    over = paths.filter_map do |path|
      source = File.read(File.join(ROOT, path), encoding: 'UTF-8')
      limit = file_limit_exceeded(path, source)
      "#{path}: #{code_lines(path, source)} lines of code, over its limit of #{limit}" if limit
    end
    assert_empty over, 'Split these files by what their parts do (FILE_LIMITS)'
  end

  def test_file_limits
    {
      'models/x.rb' => ["x\n", 500], 'tasks/x.rake' => ["x\n", 500], 'test/x_test.rb' => ["x\n", 650], 'app/views/x.erb' => ["<p>\n", 300],
      'app/assets/stylesheets/x.css' => ["a {}\n", 400], 'app/assets/stylesheets/app.css' => ["a {}\n", 2_900]
    }.each do |path, (line, limit)|
      assert_nil file_limit_exceeded(path, line * limit), path
      assert_equal limit, file_limit_exceeded(path, line * (limit + 1)), path
    end
    { 'models/x.rb' => "  # x\n\n", 'app/views/x.erb' => "<%# x\n x %>\n<!-- x\n-->\n", 'app/assets/stylesheets/x.css' => "/* x\n x */\n\n" }.each do |path, comment|
      assert_equal 1, code_lines(path, "#{comment * 700}x\n"), path
    end
    assert_nil file_limit_exceeded('app/assets/stylesheets/bootstrap5.css', "a {}\n" * 20_000)
  end

  def test_slug_lookup_only_checks_controllers
    cop = RuboCop::Cop::Registry.global.find_by_cop_name('Dandelion/SlugLookup')
    assert_empty cop_offenses(cop, 'Event.find(params[:id])', 'lib/x.rb')
  end

  def test_gathering_scope_only_checks_controllers
    cop = RuboCop::Cop::Registry.global.find_by_cop_name('Dandelion/GatheringScope')
    assert_empty cop_offenses(cop, 'Shift.find(params[:id])', 'lib/x.rb')
  end

  # Dandelion/GatheringScope lists the models to find through their gathering by hand, so a new model that belongs to a
  # gathering is added there, or a route could find another gathering's by id
  def test_gathering_scope_lists_every_model_that_belongs_to_a_gathering
    models = Dir[File.join(ROOT, 'models/*.rb')].select { |path| File.read(path, encoding: 'UTF-8').match?(/^\s*belongs_to\w* :gathering\b/) }
    names = models.map { |path| File.basename(path, '.rb').split('_').map(&:capitalize).join }
    assert_equal names.sort, RuboCop::Cop::Dandelion::GatheringScope::MODELS.sort,
                 'MODELS in .rubocop/dandelion/gathering_scope.rb should be the models that belong to a gathering'
  end

  def test_mailgun_is_used_directly_only_in_lib_mail
    cop = RuboCop::Cop::Registry.global.find_by_cop_name('Dandelion/MailgunDirect')
    assert_empty cop_offenses(cop, 'Mailgun::Client.new(key, region)', 'lib/mail/mailer.rb')
    assert_equal 1, cop_offenses(cop, 'Mailgun::Client.new(key, region)', 'models/x.rb').size
  end

  def test_rich_text_only_checks_templates
    cop = RuboCop::Cop::Registry.global.find_by_cop_name('Dandelion/RichText')
    assert_equal 1, cop_offenses(cop, 'Sanitize.fragment(x)', 'app/views/events/event.erb').size
    assert_empty cop_offenses(cop, 'Sanitize.fragment(x)', 'app/helpers/markup_helpers.rb')
  end

  def test_redcarpet_is_allowed_only_in_markdown_renderer
    cop = RuboCop::Cop::Registry.global.find_by_cop_name('Dandelion/Redcarpet')
    assert_empty cop_offenses(cop, 'Redcarpet::Markdown.new(x)', 'lib/markdown_renderer.rb')
    assert_equal 1, cop_offenses(cop, 'Redcarpet::Markdown.new(x)', 'lib/x.rb').size
  end

  # The offenses erb_lint (with .erb_lint.yml) finds in a template, as [linter, message], as if it were at path
  def erb_offenses(source, path = 'app/views/x.erb')
    loader = ERBLint::FileLoader.new(ROOT)
    ERBLint::LinterRegistry.load_custom_linters(File.join(ROOT, '.erb_linters'))
    runner = ERBLint::Runner.new(loader, ERBLint::RunnerConfig.new(loader.yaml(File.join(ROOT, '.erb_lint.yml')), loader))
    runner.run(ERBLint::ProcessedSource.new(File.join(ROOT, path), source))
    runner.offenses.map { |offense| [offense.linter.class.simple_name, offense.message] }
  end

  def test_design_classes
    {
      '<div class="badge text-bg-success">' => /-success/,
      '<span class="badge badge-danger">' => /badge-\*/,
      '<span class="label">' => /\.label/,
      %(<%= link_to 'x', '#', onclick: "$('#x').addClass('d-none')" %>) => /d-none/,
      '<div class="ml-2">' => /ms-\*/,
      %(<%= link_to 'x', '#', class: 'float-right' %>) => /float-start/,
      '<button class="close">' => /btn-close/,
      %(<%= button_tag 'x', onclick: "$(this).removeClass('text-left')" %>) => /text-start/,
      '<a data-toggle="tooltip">' => /data-bs-\*/,
      %(<%= link_to 'x', '#', data: { toggle: 'dropdown' } %>) => /data-bs-\*/,
      '<select name="x" class="me-1">' => /form-select/,
      "<%= select_tag :x,\n  class: 'me-1', options: [] %>" => /form-select/,
      '<a class="btn btn-sm btn-outline-primary show mb-1">' => /open-dropdown/,
      '<h3 class="card-header mb-1 text-bg-primary">' => /only for booking/,
      '<p class="text-muted">' => /text-body-secondary/,
      %(<%= link_to 'x', '#', class: 'text-secondary' %>) => /text-body-secondary/,
      '<h6>x</h6>' => /smallest heading/,
      '<h4 class="h6 mb-1">x</h4>' => /smallest heading/,
      '<span class="badge mb-1">3</span>' => /needs a colour/,
      '<a class="btn btn-primary">x</a><a class="btn btn-secondary ms-2">y</a>' => /gap-2/,
      '<div class="card"><ul class="nav nav-tabs"></ul></div>' => /nav-wrapper/
    }.each do |template, message|
      offenses = erb_offenses(template).select { |linter, _| linter == 'DesignClasses' }
      assert_equal 1, offenses.size, "DesignClasses on #{template}: #{offenses.inspect}"
      assert_match message, offenses.first.last
    end

    [
      '<div class="ms-2 me-auto text-end float-start rounded-1 btn-close closed html-label media form-group form-inline">',
      '<div data-bs-toggle="tooltip" data-parent="x" data-target="y">',
      %(<div class="<%= 'ml-2' %>">), # Ruby inside the attribute isn't a class
      '<p>Close it, then align it left</p>',
      %(<select class="form-select form-select-sm" data-x="a>b">), %(<%= select_tag :x, options: [1, 2],\n  class: 'form-select d-inline-block' %>),
      '<p>A select_tag needs one too</p>',
      '<div class="collapse show"><a class="btn form-toggle">', # .show is fine off a button, as on an open collapse
      '<p class="text-body-secondary"><span class="fs-6 btn-secondary">x</span></p>',
      '<span class="badge <%= colour %>">3</span><span class="badge text-primary border">3</span><span class="badge badge-payment-evm">3</span>',
      '<span class="badge" style="background-color: #<%= colour %>">3</span>',
      '<a class="btn btn-primary ms-auto">x</a><button class="btn btn-primary ms-0 me-1">y</button>',
      %(<div class="nav-wrapper mb-3">\n  <%# tabs %>\n  <ul id="x" class="nav nav-tabs"></ul></div>),
      # ESLint checks the template's own scripts and event attributes
      %(<script>$('#x').addClass('d-none')</script><a onclick="$(this).removeClass('text-left')">)
    ].each { |template| assert_empty erb_offenses(template).reject { |linter, _| linter == 'UntranslatedText' }, template }

    ['<h3 class="card-header">', '<h3 class="card-header bg-body-tertiary">', '<h3 class="card-header text-bg-danger">'].each do |template|
      assert_empty erb_offenses(template), template
    end
    # Booking and paying are green
    assert_empty erb_offenses('<h3 class="card-header text-bg-primary">', 'app/views/purchase/_x.erb')
    assert_empty erb_offenses('<h3 class="card-header text-bg-primary">', 'app/views/events/_waitlist.erb')
  end

  # Every colour, size and shadow token the design guide says isn't used yet, as [token, source line]
  def unused_tokens(guide)
    ramp = /prefix: '(--[\w-]+)',(.*?)(notes: \{|ramp_notes\.call\()(.*?)^\s*[})]/m
    steps = ->(notes) { notes.scan(/'(\d+)' => '(not used yet)?/).to_h }
    roles = steps.(guide[/roles = \{(.*?)\}/m, 1])
    tokens = guide.scan(ramp).flat_map do |prefix, _, kind, notes|
      (kind.start_with?('ramp') ? roles.merge(steps.(notes)) : steps.(notes)).filter_map { |step, unused| "#{prefix}-#{step}" if unused }
    end
    tokens + guide.scan(/\['(--[\w-]+)', 'Not used yet'\]/).flatten
  end

  # The design guide (/design) shows the site's own CSS and partials, but its notes are written by hand, and went on
  # naming classes and unused colours after the site had moved on
  def test_design_guide_matches_the_site
    read = ->(*globs) { Dir[*globs.map { |glob| File.join(ROOT, glob) }].reject { |f| f.match?(%r{/ext/|views/design}) }.map { |f| File.read(f, encoding: 'UTF-8') }.join("\n") }
    guide = File.read(File.join(ROOT, 'app/views/design.erb'), encoding: 'UTF-8')
    css = read.('app/assets/stylesheets/*.css')
    site = read.('app/{views,helpers,controllers}/**/*.{erb,rb}', 'app/assets/javascripts/**/*.js', 'lib/**/*.rb', 'models/**/*.rb')
    notes = guide.gsub(%r{<script>.*?</script>}m, '')

    # Tokens, but for families written with a * or a placeholder (--theme-*, --bs-*-rgb), and ramps' prefixes
    tokens = notes.scan(/--[a-z][\w-]*(?![\w*-])/).uniq.reject { |token| token.end_with?('-') || notes.include?("prefix: '#{token}'") }
    assert_operator tokens.size, :>, 50
    assert_empty tokens.reject { |token| css.include?("#{token}:") || site.include?(token) }, 'The design guide names tokens no stylesheet defines'

    # Classes written .like-this in its notes. Files (_block.erb) and methods (f.text_block) have a word before the dot
    classes = notes.scan(/(?<![\w)\/\]}'"*.])\.([a-z][a-z0-9_]*(?:-+[a-z0-9_]+)*)(?![\w(=.])/).flatten.uniq
    assert_operator classes.size, :>, 50
    gone = classes.reject { |name| css.match?(/\.#{name}(?![\w-])/) || site.match?(/(?<![\w-])#{name}(?![\w-])/) }
    assert_empty gone, 'The design guide names classes the site no longer has'

    views = Dir[File.join(ROOT, 'app/views/**/*.erb')]
    gone = notes.scan(%r{(?<![\w/.])((?:[a-z_]+/)*_?[a-z_]+\.erb)}).flatten.uniq.reject { |path| views.any? { |view| view.end_with?("/#{path}") } }
    assert_empty gone, 'The design guide names templates that are gone'

    unused = unused_tokens(guide)
    assert_includes unused, '--color-orange-300'
    uses = "#{css}\n#{site}".lines.grep_v(/\A\s*--(?:color|theme)-[\w-]+:/).join
    assert_empty unused.select { |token| uses.match?(/#{token}(?![\w-])/) }, 'The design guide says these are not used yet, but they are: say where'

    # Every token of ours is in the guide, by name or its ramp's prefix
    families = notes.scan(/prefix: '(--[\w-]+)'/).flatten
    ours = read.('app/assets/stylesheets/app.css').scan(/^\s*(--(?:color|theme|font-size|space|transition|gradient)-[\w-]+):/).flatten.uniq
    missing = ours.reject { |token| notes.match?(/#{token}(?![\w-])/) || families.any? { |prefix| token.match?(/\A#{prefix}-\d+\z/) } }
    assert_empty missing, 'Add these to the design guide (app/views/design.erb)'

    version = File.read(File.join(ROOT, 'tasks/build.rake'))[/bootstrap@([\d.]+)/, 1]
    assert_includes guide, "Bootstrap #{version}"
  end

  # What confirm.js asks when a destroy link has no question of its own. One written for a link says what will happen
  def test_confirmations_ask_a_real_question
    english = locale_texts('en')
    generic = english.fetch('js.confirm.are_you_sure')
    vague = english.select { |key, text| text == generic && !key.start_with?('js.') }.keys
    assert_empty vague, 'Ask a question with the consequence in it (Delete this option?), or leave data-confirm off a destroy link'
  end

  def test_jquery_requests
    [%(<%= link_to 'x', '#', onclick: "fetch(this.href)" %>), %(<%= button_tag 'x',\n  onclick: 'fetch("/x")' %>)].each do |template|
      offenses = erb_offenses(template).select { |linter, _| linter == 'JqueryRequests' }
      assert_equal 1, offenses.size, "JqueryRequests on #{template}: #{offenses.inspect}"
    end
    # ESLint checks the template's own scripts and event attributes
    [%(<script>fetch('/x')</script><a onclick="fetch(this.href)">), %(<%= ENV.fetch('X', nil) %>), %(<%= link_to 'x', '#', onclick: 'x.fetch(1)' %>)].each do |template|
      assert_empty erb_offenses(template), template
    end
  end

  def test_cached_viewer_zone
    # events/_block_main.erb is cached by cp, and events/_location.erb is a partial it renders
    %w[app/views/events/_block_main.erb app/views/events/_location.erb].each do |path|
      [
        %q[<%= when_details(event).split(' (UTC')[0] %>],
        %(<%= concise_when_details(event) %>),
        %(<% date, times = when_details_parts(event) %>),
        %(<% if event.start_time.to_date != end_date %>Starts<% end %>),
        %(<%= event.start_time.to_fs(:no_year) %>),
        %(<%= Time.zone.today %>),
        %(<span title="<%= current_account.time_zone %>">)
      ].each do |template|
        offenses = erb_offenses(template, path).select { |linter, _| linter == 'CachedViewerZone' }
        assert_equal 1, offenses.size, "CachedViewerZone on #{template} in #{path}: #{offenses.inspect}"
      end
    end

    [
      %(<%= local_time_tag(event, :when) %>),
      %(<%= event.when_details(zone) %><%= event.start_time.in_time_zone(zone).to_date %>),
      %(<% date, times = event.when_details_parts(zone) %>),
      %(<%# when_details(event) %><p>Time.zone</p>)
    ].each { |template| assert_empty erb_offenses(template, 'app/views/events/_block_main.erb').select { |linter, _| linter == 'CachedViewerZone' }, template }
    # Not cached
    assert_empty(erb_offenses(%(<%= when_details(event) %>), 'app/views/events/_details.erb').select { |linter, _| linter == 'CachedViewerZone' })
  end

  def test_post_links
    [
      %(<a href="/comments/<%= comment.id %>/destroy">Delete</a>),
      %(<a class="btn" href="/e/<%= @event.slug %>/destroy?no_refunds=1">Delete</a>),
      %(<a href="/event_feedbacks/1/hard_destroy" data-method="get">x</a>),
      %(<%= dropdown_nav [\n  ['Remove order', "/orders/\#{order.id}/destroy"]\n] %>),
      %(<%= dropdown_nav [(['Refund', "/orders/\#{id}/refund_and_destroy"] if x)] %>)
    ].each do |template|
      offenses = erb_offenses(template).select { |linter, _| linter == 'PostLinks' }
      assert_equal 1, offenses.size, "PostLinks on #{template}: #{offenses.inspect}"
    end

    [
      %(<a data-method="post" href="/comments/<%= comment.id %>/destroy">Delete</a>),
      %(<a href="/e/x/delete">Delete event</a><a href="/destroyers">x</a><a href="/x?then=destroy">x</a>),
      %(<a href="javascript:;" onclick="$.post('/drafts/1/destroy')">x</a>),
      %(<%= dropdown_nav [['Remove order', "/orders/\#{order.id}/destroy", { 'data-method' => 'post' }]] %>),
      %(<%= f.submit_block destroy_url: "/teams/\#{team.id}/destroy" %>)
    ].each { |template| assert_empty erb_offenses(template).select { |linter, _| linter == 'PostLinks' }, template }
  end

  # A gathering's pages, in these folders, all show its nav (gatherings/_nav.erb), so none feels cut off from the rest
  GATHERING_VIEW_DIRS = %w[gatherings rotas timetables teams options inventory budget mapplications].freeze
  # Pages for people outside the gathering, and a team's page, whose layout (layouts/teams.erb) shows the nav
  GATHERING_PAGES_WITHOUT_NAV = %w[gatherings/gatherings gatherings/join mapplications/apply teams/team].freeze

  def test_gathering_pages_show_the_gathering_nav
    missing = GATHERING_VIEW_DIRS.flat_map { |dir| Dir[File.join(ROOT, 'app/views', dir, '[!_]*.erb')] }.filter_map do |path|
      page = path.delete_prefix(File.join(ROOT, 'app/views/')).delete_suffix('.erb')
      page unless GATHERING_PAGES_WITHOUT_NAV.include?(page) || File.read(path, encoding: 'UTF-8').include?("partial :'gatherings/nav'")
    end
    assert_empty missing, "Gathering pages show the gathering nav: add <%= partial :'gatherings/nav', locals: { gathering: @gathering, membership: @membership } %> " \
                          'at the top, or list the page in GATHERING_PAGES_WITHOUT_NAV if it is for people outside the gathering'
  end

  # Pages go back with _back.erb, so the links all look and sit the same
  def test_back_links_use_the_partial
    offenders = Dir[File.join(ROOT, 'app/views/**/*.erb')].select do |path|
      File.read(path, encoding: 'UTF-8').match?(/>\s*(?:<i [^>]*><\/i>\s*)?Return to /) && !path.end_with?('app/views/_back.erb')
    end
    assert_empty offenders.map { |path| path.delete_prefix("#{ROOT}/") },
                 "Pages go back with <%= partial :back, locals: { to: 'rota', path: ... } %>, at the top of the page, below any nav"
  end

  # The page a route renders for a normal request, when it answers a background one with a modal (data-open-in-modal):
  # its xhr branch renders modal_content or a partial named for the modal
  MODAL_PARTIAL = /partial[ (]:(?:modal_content\b|'[\w\/]*modal[\w\/]*')/
  def modal_page_templates(source)
    blocks = source.lines.slice_before { |line| line.match?(RouteMarks::DEFINITION) || line.match?(RouteMarks::VERBS) }
    blocks.select { |block| block.join.include?('request.xhr?') && block.join.match?(MODAL_PARTIAL) }
          .flat_map { |block| block.join.scan(/\berb[ (]:'?([\w\/]+)/).flatten }.uniq
  end

  # Loading #modal by hand, from a link's onclick
  MODAL_LOAD = /#modal \.modal-content['"]?\)\.load\(/

  # Links open #modal with data-open-in-modal (app.js), not their own onclick code, so every modal gets its focus,
  # size, scroll and address bar handling
  def test_modals_open_with_data_open_in_modal
    assert_match MODAL_LOAD, %(<a href="javascript:;" onclick="$('#modal .modal-content').load('/g/x/options/1', function () { $('#modal').modal('show') })">)
    refute_match MODAL_LOAD, %(<a href="/g/x/options/1" data-open-in-modal>)

    offenders = Dir[File.join(ROOT, 'app/views/**/*.erb')].select { |path| File.read(path, encoding: 'UTF-8').match?(MODAL_LOAD) }
    assert_empty offenders.map { |path| path.delete_prefix("#{ROOT}/") },
                 'Open #modal with <a href="/the/route" data-open-in-modal>, its route answering a background request with the ' \
                 "modal's contents, rather than loading it in an onclick"
  end

  # The form partials buttons open in a modal to create something (_form_modal.erb's form:)
  def form_modal_partials(template)
    template.scan(/partial :form_modal, locals: \{[^}]*\bform: :'([\w\/]+)'/).flatten
  end

  # The edit routes, as 'GET /path', whose page renders one of these form partials but that don't answer a background
  # request with a modal
  def edit_routes_shown_only_as_pages(source, partials, templates)
    blocks = source.lines.slice_before { |line| line.match?(RouteMarks::DEFINITION) || line.match?(RouteMarks::VERBS) }
    blocks.filter_map do |block|
      path = block.first[RouteMarks::DEFINITION, :path]
      next unless block.first.match?(/\A\s*get\b/) && path&.end_with?('/edit')
      next if block.join.include?('request.xhr?') && block.join.match?(MODAL_PARTIAL)

      pages = block.join.scan(/\berb[ (]:'?([\w\/]+)/).flatten
      "GET #{path}" if pages.any? { |page| partials.any? { |partial| templates[page].to_s.include?("partial :'#{partial}'") } }
    end
  end

  # A form that opens in a modal to create something (Create a tier, List an expense) opens in one to edit it too: the
  # edit link takes data-open-in-modal and its route answers a background request with _modal_content.erb
  def test_forms_created_in_a_modal_are_edited_in_one
    assert_equal %w[budget/build], form_modal_partials("<%= partial :form_modal, locals: { id: 'add-spend', title: 'List an expense', form: :'budget/build' } %>")
    templates = { 'budget/build' => "<%= partial :back, locals: {} %>\n<%= partial :'budget/build' %>\n" }
    page_only = "  get '/g/:slug/spends/:id/edit' do\n    erb :'budget/build'\n  end\n"
    in_a_modal = "  get '/g/:slug/spends/:id/edit' do\n    request.xhr? ? partial(:modal_content, locals: {}) : erb(:'budget/build')\n  end\n"
    assert_equal ['GET /g/:slug/spends/:id/edit'], edit_routes_shown_only_as_pages(page_only, %w[budget/build], templates)
    assert_empty edit_routes_shown_only_as_pages(in_a_modal, %w[budget/build], templates)

    views = Dir[File.join(ROOT, 'app/views/**/*.erb')].to_h do |path|
      [path.delete_prefix(File.join(ROOT, 'app/views/')).delete_suffix('.erb'), File.read(path, encoding: 'UTF-8')]
    end
    partials = views.values.flat_map { |template| form_modal_partials(template) }.uniq
    assert_includes partials, 'organisation_tiers/build'
    offenders = Dir[File.join(ROOT, 'app/controllers/*.rb')].flat_map do |path|
      edit_routes_shown_only_as_pages(File.read(path, encoding: 'UTF-8'), partials, views)
    end
    assert_empty offenders, 'A form created in a modal is edited in one: answer a background request to its edit route with ' \
                            "partial(:modal_content, locals: { title: ..., form: :'x/build' }), and give its edit link data-open-in-modal"
  end

  # Whether a page starts with its way back: after any nav, ERB comments and opening divs, its first line is _back.erb
  def starts_with_a_way_back?(template)
    first = template.lines.map(&:strip).find { |line| !(line.empty? || line.match?(/\A<%#.*%>\z/) || line.match?(/\A<%= partial :'[\w\/]*nav'/) || line.match?(/\A<div\b[^>]*>\z/)) }
    first.to_s.start_with?('<%= partial :back,')
  end

  # A profile is a page of its own, not part of the page it was opened from, so has nowhere to go back to
  MODAL_PAGES_WITHOUT_A_WAY_BACK = %w[accounts/account].freeze

  # Someone who opens the URL of something shown in a modal (shared, or opened in a new tab) gets it as a page, with no
  # modal to close, so it starts with the way back to where the modal opens from, at the top below any nav
  def test_modal_pages_start_with_a_way_back
    route = "  get '/g/:slug/roles/:id' do\n    request.xhr? ? partial(:modal_content, locals: {}) : erb(:'rotas/role')\n  end\n" \
            "  get '/g/:slug/rotas/:id' do\n    request.xhr? ? partial(:'rotas/rota') : erb(:'rotas/rota')\n  end\n" \
            "  get '/g/:slug/mapplications/:id' do\n    if request.xhr?\n      partial :'mapplications/mapplication_modal'\n    else\n      erb :'mapplications/mapplication'\n    end\n  end\n"
    assert_equal %w[rotas/role mapplications/mapplication], modal_page_templates(route)
    assert starts_with_a_way_back?("<%= partial :'gatherings/nav' %>\n<div class=\"row\">\n  <div class=\"col-lg-8\">\n    <%= partial :back, locals: {} %>\n    <h2>Role</h2>\n")
    assert starts_with_a_way_back?("<%# Back to the list %>\n<%= partial :back, locals: {} %>\n<h1>Session</h1>\n")
    refute starts_with_a_way_back?("<%= partial :'gatherings/nav' %>\n<h2>Role</h2>\n<%= partial :back, locals: {} %>\n")
    refute starts_with_a_way_back?("<h1>Session</h1>\n")

    pages = Dir[File.join(ROOT, 'app/controllers/*.rb')].flat_map { |path| modal_page_templates(File.read(path, encoding: 'UTF-8')) }.uniq
    assert_includes pages, 'private_sessions/private_session'
    missing = (pages - MODAL_PAGES_WITHOUT_A_WAY_BACK).reject { |page| starts_with_a_way_back?(File.read(File.join(ROOT, "app/views/#{page}.erb"), encoding: 'UTF-8')) }
    assert_empty missing, "Pages that also open in a modal start with <%= partial :back, locals: { to: 'rota', path: ... } %>, at the top below any nav, " \
                          'for whoever opens their URL as a page, with no modal to close'
  end

  # A form, other than a search form: form_for, form_tag (not method: 'get') or a build or form partial
  PAGE_FORM = %r{\b(?:form_for|form_tag)\b(?![^\n]*method:\s*'get')|partial :'[\w/]*/(?:build|form)'}

  # Whether _back.erb, and so the page below it, sits in a centred column: its lines before it, bar ERB comments, end
  # with a row justify-content-center and a col
  def back_in_centred_column?(template)
    before = template.lines.map(&:strip).take_while { |line| !line.start_with?('<%= partial :back,') }.grep_v(/\A<%#.*%>\z/)
    before.last.to_s.match?(/\A<div class="col[^"]*">\z/) && before[-2].to_s.match?(/\A<div class="row justify-content-center[^"]*">\z/)
  end

  # A form page that starts with Return to (a subpage's form, like a rota's role or an organisation's tier) puts its way
  # back and its form in a centred column, so they line up, as a subpage's forms all sit the same
  def test_return_to_forms_sit_in_a_centred_column
    centred = "<%= partial :'gatherings/nav' %>\n<div class=\"row justify-content-center\">\n  <div class=\"col-lg-8\">\n    <%= partial :back, locals: {} %>\n"
    assert back_in_centred_column?(centred)
    refute back_in_centred_column?("<%= partial :back, locals: {} %>\n<div class=\"container\">\n  <%= partial :'organisation_tiers/build' %>\n</div>\n")
    refute back_in_centred_column?("<div class=\"row\">\n  <div class=\"col-lg-8\">\n    <%= partial :back, locals: {} %>\n")
    assert_match PAGE_FORM, "<% form_for @role, '/roles' do |f| %>"
    refute_match PAGE_FORM, "<% form_tag '', method: 'get', class: 'searchForm' do %>"

    offenders = Dir[File.join(ROOT, 'app/views/**/[!_]*.erb')].select do |path|
      template = File.read(path, encoding: 'UTF-8')
      template.include?('<%= partial :back,') && template.match?(PAGE_FORM) && !back_in_centred_column?(template)
    end
    assert_empty offenders.map { |path| path.delete_prefix("#{ROOT}/") },
                 "A form page that starts with Return to puts it and the form in a centred column, after any nav: <div class=\"row justify-content-center\">, " \
                 "<div class=\"col-lg-8\">, then <%= partial :back, ... %>, its heading and the form"
  end

  # A create or edit form, hidden until a click shows it: form_for or a build or form partial, itself display: none or
  # straight inside a div that is
  HIDDEN_FORM = %r{(?:form_for\b[^\n]*display: ?none|<div[^>]*display: ?none[^>]*>\s*(?:<%\s*form_for\b|<%= partial :'[\w/]*/(?:build|form)'))}
  # Not yet moved to modals: they're in pagelets, which reload after their forms save, replacing a modal still open
  CREATE_AND_EDIT_FORMS_SHOWN_IN_PLACE = %w[accounts/_add.erb organisations/_add.erb events/_add_event_session.erb mapplications/_verdicts.erb].freeze

  # A button that opens a create or edit form opens it in a modal (_form_modal.erb, or data-open-in-modal for a form
  # with a page of its own), rather than revealing it in place
  def test_create_and_edit_forms_open_in_modals
    assert_match HIDDEN_FORM, %(<div style="display: none" class="tier-form">\n  <%= partial :'organisation_tiers/build' %>\n</div>)
    assert_match HIDDEN_FORM, %(<% form_for @event.tickets.new, "/create_ticket", id: 'create-ticket', style: 'display: none' do |f| %>)
    refute_match HIDDEN_FORM, %(<%= partial :form_modal, locals: { id: 'create-tier', title: 'Create a tier', form: :'organisation_tiers/build' } %>)
    refute_match HIDDEN_FORM, %(<% form_tag "/tickets/1/price", style: 'display:none' do %>)

    offenders = Dir[File.join(ROOT, 'app/views/**/*.erb')].filter_map do |path|
      page = path.delete_prefix(File.join(ROOT, 'app/views/'))
      page if File.read(path, encoding: 'UTF-8').match?(HIDDEN_FORM) && !CREATE_AND_EDIT_FORMS_SHOWN_IN_PLACE.include?(page)
    end
    assert_empty offenders, 'A button that opens a create or edit form opens it in a modal rather than showing it in place: ' \
                            "<%= partial :form_modal, locals: { id: 'create-tier', title: 'Create a tier', form: :'organisation_tiers/build' } %>, " \
                            'opened by a button with data-bs-toggle="modal" data-bs-target="#create-tier"'
  end

  # Field labels are in app/locale's mongoid.attributes.<model>.<field> and hints in hints.<model>.<field>, which
  # ActiveModel and CoreExtensions.field_hint read, so models don't name them in Ruby (AGENTS.md, Translation)
  def test_labels_and_hints_in_locale
    offenders = Dir[File.join(ROOT, 'models/**/*.rb')].flat_map do |file|
      File.read(file, encoding: 'UTF-8').scan(/^\s*def (?:self\.)?(human_attribute_name|\w*_?hints|\w+_human_attribute_names)\b/).flatten.map { |name| "#{file.delete_prefix("#{ROOT}/")}: #{name}" }
    end
    assert_empty offenders, 'Put field labels in app/locale/mongoid.yml (mongoid.attributes.<model>.<field>) and hints in hints.yml ' \
                            '(hints.<model>.<field>); a hint built from values in code goes in the model\'s computed_hint(field)'
  end

  # A validation message that's said once in app/locale/errors.yml (errors.messages, or a model's under
  # mongoid.errors.models) is added by its name, errors.add(:capacity, :negative), not copied into a key of its own
  def test_validation_messages_shared
    errors = LocaleFiles.read(File.join(LocaleFiles::ROOT, 'errors.yml')).fetch('en')
    shared = errors.dig('errors', 'messages').to_h { |name, text| [text, ":#{name}"] }
    errors.dig('mongoid', 'errors', 'models').each { |model, messages| messages.each { |name, text| shared[text] ||= ":#{name} (#{model})" if text.is_a?(String) } }
    english = locale_texts('en')
    offenders = Dir[File.join(ROOT, '{app,models,lib}/**/*.rb')].flat_map do |file|
      File.read(file, encoding: 'UTF-8').scan(/errors\.add\([^,]+, I18n\.t\('([\w.]+)'/).flatten.filter_map do |key|
        "#{file.delete_prefix("#{ROOT}/")}: #{key} is #{shared[english[key]]}" if shared.key?(english[key])
      end
    end
    assert_empty offenders, 'Add these validation messages by name: errors.add(:field, :name)'
  end

  # A template's own keys are relative, t('.title'), written out from its path as it compiles (RelativeTranslationKeys)
  def test_relative_translation_keys
    views = File.join(ROOT, 'app/views')
    {
      ["<%= t('.title') %>", 'events/show.erb'] => "<%= t('events.show.title') %>",
      [%(<%= link_to t(".edit"), path %>), 'events/_ticket_type.erb'] => %(<%= link_to t("events._ticket_type.edit"), path %>),
      ["<%= t('.title', name: x) %>", 'contact.erb'] => "<%= t('root.contact.title', name: x) %>",
      ["<%= t('.a') %>", 'organisations/payments/_stripe.erb'] => "<%= t('organisations.payments._stripe.a') %>",
      # Full keys, and text and scripts outside Ruby, stay as they are
      ["<%= t('events.show.title') %> t('.x') $(this).closest('.mb-3')", 'events/show.erb'] => "<%= t('events.show.title') %> t('.x') $(this).closest('.mb-3')",
      ["<%= x.t('.y') %>", 'events/show.erb'] => "<%= x.t('.y') %>"
    }.each { |(source, path), expanded| assert_equal expanded, RelativeTranslationKeys.expand(source, File.join(views, path)) }
    assert_equal "t('.x')", RelativeTranslationKeys.expand("t('.x')", File.join(ROOT, 'app/helpers/x.rb'))

    offenders = Dir[File.join(views, '**/*.erb')].flat_map do |file|
      prefix = RelativeTranslationKeys.prefix(file)
      File.read(file, encoding: 'UTF-8').scan(RelativeTranslationKeys::RUBY).flat_map { |code| code.scan(/(?<![\w.@$:])t\(\s*['"](#{Regexp.escape(prefix)}\.\w+)/).flatten }
                                                                    .map { |key| "#{file.delete_prefix("#{views}/")}: #{key}" }
    end
    assert_empty offenders, "A template writes its own keys relatively: t('.title') for t('events.show.title') in events/show.erb"
  end

  # Keys a page builds from a name (t("...columns.#{column}")), so they can't be common.<label>
  COMMON_LABEL_EXCEPTIONS = /\A(helpers\.(events|gatherings)_helper\.columns\.|js\.|lib\.form_builder\.things\.)/

  # app/locale/common.yml holds short labels that need no context (Search, Close, Events): a key whose text is one
  # of them in every language uses common.<label> instead. Where a language words it differently, its context
  # differs, so it keeps a key of its own (AGENTS.md, Translation)
  def test_common_labels
    languages = Translation::LOCALES.keys.to_h { |locale| [locale, locale_texts(locale)] }
    common = languages['en'].select { |key, _| key.start_with?('common.') }.keys
    long = common.reject { |key| languages['en'][key].is_a?(String) && languages['en'][key].split.size <= 3 && !languages['en'][key].match?(/[%<]/) }
    assert_empty long, 'common.yml is for short labels (three words at most, no values or HTML): give a sentence a key of its own'
    labels = common.to_h { |key| [Translation::LOCALES.keys.map { |locale| languages[locale][key] }, key] }
    framework = /\A(date|time|datetime|number|errors|support|mongoid|will_paginate|hints|attributes|common)\./
    duplicates = languages['en'].keys.grep_v(framework).grep_v(COMMON_LABEL_EXCEPTIONS).filter_map do |key|
      label = labels[Translation::LOCALES.keys.map { |locale| languages[locale][key] }]
      "#{key}: #{label}" if label
    end
    assert_empty duplicates, 'These keys say what a common label says, in every language: use t(\'common.<label>\') instead'
  end

  # app/locale mirrors app/views: a template's keys are in the file at its path (events/_nav.erb's in events/_nav.yml,
  # contact.erb's in root/contact.yml), and nothing else is, so it's plain where a key lives, and a template moved or
  # deleted leaves no file behind. Keys that aren't a template's (models, js, common...) are in one file each, named for
  # them (AGENTS.md, Translation)
  def test_locale_files_mirror_views
    views = File.join(ROOT, 'app/views')
    problems = LocaleFiles.paths.filter_map do |file|
      relative = file.delete_prefix("#{LocaleFiles::ROOT}/").delete_suffix('.yml')
      data = YAML.safe_load_file(file)
      if relative.include?('/')
        parts = relative.split('/')
        template = File.join(views, *(parts.first == 'root' ? parts.drop(1) : parts)) + '.erb'
        chain = parts.reduce([data]) { |nodes, part| nodes.last.is_a?(Hash) && nodes.last.keys == [part] ? nodes + [nodes.last[part]] : (break nil) }
        if !File.exist?(template)
          "#{relative}.yml: app/views has no #{template.delete_prefix("#{views}/")}"
        elsif !chain&.last.is_a?(Hash)
          "#{relative}.yml: must hold only #{parts.join('.')}"
        end
      elsif relative.match?(/_\d+[a-z]?\z/)
        "#{relative}.yml: one file per namespace, not numbered parts"
      elsif (namespaces = data.keys.select { |name| name == 'root' || File.directory?(File.join(views, name)) }).any?
        "#{relative}.yml: #{namespaces.join(', ')} go in a file per template (#{namespaces.first}/<template>.yml)"
      end
    end
    assert_empty problems, 'app/locale mirrors app/views, a file per template'
  end

  # A file's keys each hold their text by language, which I18n is given with the language at the top
  def test_locale_files_by_language
    data = { 'events' => { 'show' => { 'title' => { 'en' => 'Hi', 'pt-PT' => 'Olá' }, 'left' => { 'en' => { 'one' => '1', 'other' => '2' } } } } }
    assert_equal({ 'en' => { 'events' => { 'show' => { 'title' => 'Hi', 'left' => { 'one' => '1', 'other' => '2' } } } },
                   'pt-PT' => { 'events' => { 'show' => { 'title' => 'Olá' } } } }, LocaleFiles.by_language(data, 'x.yml'))
    {
      { 'events' => { 'title' => 'Hi' } } => /events\.title must have its text under each language/,
      { 'events' => { 'title' => nil } } => /events\.title must have/,
      { 'events' => { 'title' => { 'en' => 'Hi', 'dd' => 'Hallo' } } } => /events\.title has dd beside its languages/
    }.each { |bad, message| assert_match message, assert_raises(LocaleFiles::Error) { LocaleFiles.by_language(bad, 'x.yml') }.message }

    # In the order of Translation::LOCALES, so they're easy to compare
    unordered = lambda do |value, key|
      next [] unless value.is_a?(Hash)

      languages = value.keys & Translation::LOCALES.keys
      languages.any? ? (languages == Translation::LOCALES.keys & languages ? [] : [key]) : value.flat_map { |name, inner| unordered.(inner, "#{key}.#{name}") }
    end
    offenders = LocaleFiles.paths.flat_map { |file| unordered.(YAML.safe_load_file(file), file.delete_prefix("#{LocaleFiles::ROOT}/")) }
    assert_empty offenders, "List a key's languages in the order #{Translation::LOCALES.keys.join(', ')}"
  end

  # A key missing from app/locale raises only when its page renders (and in production shows the key), so a mistyped
  # key in a branch no test takes would go unnoticed: every literal key the code passes to t or I18n.t must exist, and
  # every one JavaScript passes to its t, under js (AGENTS.md, Translation)
  def test_translation_keys_exist
    keys = locale_texts('en').keys
    # A key above others counts too, as t gives its hash
    keys = keys.flat_map { |key| key.split('.').each_index.map { |i| key.split('.')[0..i].join('.') } }.to_set
    known = ->(key) { keys.include?(key) }
    missing = []
    # A template's relative keys (t('.title')) as it compiles them (RelativeTranslationKeys)
    Dir[File.join(ROOT, '{app,models,lib}/**/*.{rb,erb}')].each do |file|
      RelativeTranslationKeys.expand(File.read(file, encoding: 'UTF-8'), file).gsub(/^\s*#.*/, '').scan(/(?:(?<![\w.@$:])t|I18n\.t)\(\s*(['"])([\w.]+)\1/) do
        missing << "#{file.delete_prefix("#{ROOT}/")}: #{Regexp.last_match(2)}" unless known.(Regexp.last_match(2))
      end
    end
    Dir[File.join(ROOT, 'app/assets/javascripts/*.js')].each do |file|
      File.read(file, encoding: 'UTF-8').gsub(%r{^\s*//.*}, '').scan(/(?<![\w.$])t\(\s*(['"])([\w.]+)\1/) do
        missing << "#{file.delete_prefix("#{ROOT}/")}: js.#{Regexp.last_match(2)}" unless known.("js.#{Regexp.last_match(2)}")
      end
    end
    assert_empty missing, 'Add these keys to app/locale, or fix the key'
  end

  # Every key in app/locale has its text in every language (Translation::LOCALES), with no %{values} English lacks, the same %recipient.x%
  # variables, HTML tags and plural forms, and no keys English lacks but the frameworks' own (dates, numbers, errors,
  # Mongoid's field labels, will_paginate's), which English takes from the gems
  def test_translations_complete
    plural = LocaleFiles.method(:plural?)
    tokens = lambda do |text|
      text = text.to_s
      [text.scan(/%\{\w+\}/).uniq.sort, text.scan(/%recipient\.\w+%/).sort, text.scan(%r{</?([a-z][a-z0-9]*)}i).flatten.map(&:downcase).sort]
    end
    # A translation may leave out a %{value} its language doesn't need (a pronoun that agrees with what follows, say),
    # but not use one English doesn't pass, which would raise
    same = lambda do |english, translation|
      ours, theirs = tokens.(english), tokens.(translation)
      (theirs[0] - ours[0]).empty? && ours[1..] == theirs[1..]
    end
    framework = /\A(date|time|datetime|number|errors|support|mongoid|will_paginate|models\.errors\.template)(\.|\z)/
    english = locale_texts('en')
    # t escapes a key's text unless it ends _html, and in an email, escaped text goes through EmailHelper.untrusted,
    # which disables every Mailgun variable but the public ones: a sign in code would arrive as %recipient.token%
    # (f991ae3a). Every language has English's variables (below), so English is the one to check
    public = File.read(File.join(ROOT, 'lib/mail/email_helper.rb'))[/PUBLIC_RECIPIENT_VARIABLES = %w\[([^\]]*)\]/, 1].split
    disabled = english.reject { |key, _| key.end_with?('_html') }.flat_map do |key, value|
      (value.is_a?(Hash) ? value.values : [value]).flat_map { |text| text.to_s.scan(/%recipient\.(\w+)%/).flatten - public }.uniq.map { |name| "#{key}: %recipient.#{name}%" }
    end
    assert_empty disabled, 'A key with a %recipient.x% variable that isn\'t public (EmailHelper::PUBLIC_RECIPIENT_VARIABLES) must end _html, or t escapes it and the email shows it as text'
    (Translation::LOCALES.keys - ['en']).each do |locale|
      theirs = locale_texts(locale)
      problems = []
      english.each do |key, value|
        translation = theirs[key]
        if translation.nil? || translation.to_s.strip.empty?
          problems << "#{key}: missing"
        elsif plural.(value) != plural.(translation) || (plural.(value) && value.keys.sort != translation.keys.sort)
          problems << "#{key}: plural forms must be #{plural.(value) ? value.keys.sort.join('/') : 'none'}"
        elsif plural.(value)
          value.each { |form, text| problems << "#{key}.#{form}: #{tokens.(text)} differ" unless same.(text, translation[form]) }
        elsif !same.(value, translation)
          problems << "#{key}: #{tokens.(value)} differ from #{tokens.(translation)}"
        end
      end
      (theirs.keys - english.keys).grep_v(framework).each { |key| problems << "#{key}: not in English" }
      assert_empty problems, "Every key in app/locale must have #{locale}, with English's values, tags and plural forms"
    end
  end

  def test_untranslated_text
    [
      '<p>Hello there</p>',
      '<input placeholder="Your name">',
      '<a href="#" title="Edit <%= x %>">x</a>',
      '<img alt="Logo" src="/x.png">',
      '<button aria-label="Close"></button>',
      '<p>Your code: %recipient.token%</p>'
    ].each do |template|
      offenses = erb_offenses(template).select { |linter, _| linter == 'UntranslatedText' }
      assert_equal 1, offenses.size, "UntranslatedText on #{template}: #{offenses.inspect}"
    end
    [
      "<p><%= t('x.y') %></p>",
      '<p>&nbsp;&middot; · – 42%</p>',
      "<input placeholder=\"<%= t('x.y') %>\">",
      '<script>var a = "some words"</script>',
      '<style>.x { content: "some words" }</style>',
      '<%# A comment in words %>',
      # Email templates' Mailgun variables, which <%= %> would disable
      '<p>%recipient.token%</p>',
      "<a href=\"/x\"><%= ENV['BASE_URI'] %>/confirm_email/%recipient.token%</a>"
    ].each { |template| assert_empty erb_offenses(template).select { |linter, _| linter == 'UntranslatedText' }, template }
    # Pages only staff see aren't checked
    assert_empty(erb_offenses('<p>Hello there</p>', 'app/views/dadmin/x.erb').select { |linter, _| linter == 'UntranslatedText' })
  end

  def test_icon_first
    [
      %(<a class="btn btn-primary" href="#">Star <i class="bi bi-star"></i></a>),
      %(<button class="btn btn-sm">\n  <%= label %>\n  <i class="bi bi-qr-code"></i>\n</button>)
    ].each do |template|
      offenses = erb_offenses(template).select { |linter, _| linter == 'IconFirst' }
      assert_equal 1, offenses.size, "IconFirst on #{template}: #{offenses.inspect}"
    end

    [
      %(<a class="btn btn-primary" href="#"><i class="bi bi-star"></i> Star</a>),
      %(<a class="btn" href="#"><i class="bi bi-pencil"></i></a>), # just an icon
      %(<button class="btn">Pay <i class="bi bi-spin bi-slash-lg" style="display: none"></i></button>), # a spinner while it waits
      %(<a class="text-primary" href="#">Info <i class="bi bi-info-circle"></i></a>), # not a button
      %(<a class="btn <%= 'active' if x %>" href="#"<% if y %> rel="nofollow"<% end %>><i class="bi bi-map"></i> Map</a>), # ERB in the tag
      %(<a class="btn" href="#"><% if heart %><i class="bi bi-heart-fill"></i><% else %><%= emoji %><% end %></a>) # logic isn't text
    ].each { |template| assert_empty erb_offenses(template).select { |linter, _| linter == 'IconFirst' }, template }
  end

  def test_money_fields
    [
      %(<%= f.number_block :cost %>), %(<%= f.number_block :amount, min: 0 %>), %(<%= f.number_block(:ticket_price) %>)
    ].each do |template|
      offenses = erb_offenses(template).select { |linter, _| linter == 'MoneyFields' }
      assert_equal 1, offenses.size, "MoneyFields on #{template}: #{offenses.inspect}"
    end

    [
      %(<%= f.currency_block :cost, money_symbol: money_symbol(@gathering.currency) %>),
      %(<%= f.number_block :capacity %>), %(<%= f.number_block :worth %>), %(<%= f.number_block :costume_count %>)
    ].each { |template| assert_empty erb_offenses(template).select { |linter, _| linter == 'MoneyFields' }, template }
  end

  def test_heading_container
    [
      %(<h2>Edit rota</h2>\n<div class="container">\n  <form></form>\n</div>),
      %(<h2><%= x ? 'Create' : 'Edit' %></h2>\n<%# the form %>\n<div class="container mt-3">)
    ].each do |template|
      offenses = erb_offenses(template).select { |linter, _| linter == 'HeadingContainer' }
      assert_equal 1, offenses.size, "HeadingContainer on #{template}: #{offenses.inspect}"
    end

    [
      %(<h2>Edit rota</h2>\n<form></form>),
      %(<%= partial :'accounts/nav' %>\n<div class="container">),
      %(<h2>Teams</h2>\n<div class="container-fluid">\n<div class="my-container">)
    ].each { |template| assert_empty erb_offenses(template).select { |linter, _| linter == 'HeadingContainer' }, template }
  end

  def test_cdn_tags
    {
      '<script src="https://cdn.jsdelivr.net/npm/x@1.0.0/x.min.js"></script>' => /cdn_tag/,
      %(<script defer src='https://unpkg.com/x@1.0.0/x.js'></script>) => /cdn_tag/,
      '<link rel="stylesheet" href="https://cdn.jsdelivr.net/npm/x@1.0.0/x.css">' => /cdn_tag/,
      %(<%= cdn_tag 'https://cdn.jsdelivr.net/npm/jquery@3.7.1/dist/jquery.min.js' %>) => /Name the package and file/,
      %(<%= cdn_tag 'not-a-package', 'x.min.js' %>) => %r{isn't in frontend/package\.json},
      %(<%= cdn_tag('jquery', 'dist/jquery.js', defer: true) %>) => /rake frontend:integrity/,
      %(<%= cdn_tag 'https://cdn.jsdelivr.net/gh/x/y@abc/y.js' %>) => /rake frontend:integrity/
    }.each do |template, message|
      offenses = erb_offenses(template).select { |linter, _| linter == 'CdnTags' }
      assert_equal 1, offenses.size, "CdnTags on #{template}: #{offenses.inspect}"
      assert_match message, offenses.first.last
    end

    [
      %(<%= cdn_tag 'jquery', 'dist/jquery.min.js' %>), %(<%= cdn_tag package, f, defer: true %>),
      %(<%= cdn_tag 'https://cdn.jsdelivr.net/gh/tgdwyer/WebCola@aab7e61cd9580c4c89180cc0a30594e12743a242/WebCola/cola.min.js' %>),
      '<link rel="preconnect" href="https://cdn.jsdelivr.net">', '<script src="https://js.stripe.com/v3/" defer></script>'
    ].each { |template| assert_empty erb_offenses(template).select { |linter, _| linter == 'CdnTags' }, template }
  end

  # better_html found each script's content by ==, so a <script> the same as an earlier one went unchecked
  def test_safe_erb_checks_every_script
    {
      "<script>a()</script>\n<script>var x = <%= x %></script>" => /to_json/,
      "<script>a()</script>\n<script>\n<% if x %>a()<% end %>\n</script>" => /statement not allowed/
    }.each do |template, message|
      offenses = erb_offenses(template).select { |linter, _| linter == 'SafeErb' }
      assert_equal 1, offenses.size, "SafeErb on #{template}: #{offenses.inspect}"
      assert_match message, offenses.first.last
    end
    assert_empty erb_offenses("<script>a()</script>\n<script>var x = <%== x.to_json %></script>"), 'to_json in a second script'
  end

  def test_rubocop_tags_checks_conditions
    {
      '<% if params[:q].present? %>x<% end %>' => ['Dandelion/ParamsBlank'],
      '<% unless x.presence %>x<% end %>' => ['Dandelion/Presence'],
      '<% if a %>x<% elsif Event.live.or(b: 1).exists? %>y<% end %>' => ['Dandelion/MongoidOr', 'Dandelion/ViewQuery'],
      '<% if (x = y) %>x<% end %>' => [],
      '<% if a %>x<% else %>y<% end %>' => [],
      %(<% if a %>\n  <% if b %>x<% end %>\n<% end %>) => [],
      '<% x = 1 if y %>' => [],
      '<% events.where(a: 1).each do |e| %><%= e %><% end %>' => ['Dandelion/MongoidWhere', 'Dandelion/ViewQuery']
    }.each do |template, cops|
      flagged = erb_offenses(template).select { |linter, _| linter == 'RubocopTags' }.map { |_, message| message[/\A[\w\/]+/] }
      assert_equal cops, flagged, template
    end
  end

  # Bootstrap 5 and our stylesheets define these, so the Bootstrap 4 list mustn't flag them
  def test_bootstrap_4_list_flags_no_current_class
    css = Dir[File.join(ROOT, 'app/assets/stylesheets/*.css')].map { |f| File.read(f, encoding: 'UTF-8') }.join
    classes = css.scan(/\.(-?[a-z][\w-]*)/i).flatten.uniq
    BOOTSTRAP_4['classes'].each do |entry|
      pattern = /\A(?:#{entry['pattern']})\z/
      assert_empty classes.grep(pattern), "#{entry['pattern']} matches classes we have"
    end
  end

  # AGENTS.md, Linting: disable a check only where its rule doesn't apply, and say why in the comment
  DISABLES = {
    /rubocop:(?:disable|todo)\s/ => /rubocop:(?:disable|todo) [\w\/, ]+ -- \S/,
    /eslint-disable(?:-next-line|-line)?\s/ => /eslint-disable(?:-next-line|-line)? [\w\/@, -]+ -- \S/,
    /stylelint-disable(?:-next-line|-line)?\s/ => /stylelint-disable(?:-next-line|-line)? [\w\/, -]+ -- \S/,
    /erb_?lint:disable\s/ => /erb_?lint:disable \w+: \S/,
    /zizmor: ?ignore\[/ => /zizmor: ignore\[[\w, -]+\] -- \S/,
    # ShellCheck can't parse anything after a directive but a comment
    /shellcheck disable=/ => /shellcheck disable=[\w,]+ # \S/
  }.freeze

  # Herb's disable comments take no reason, so it goes in an ERB comment on the line above
  HERB_DISABLE = /herb:(?:disable|linter ignore)\b/
  HERB_REASON = /\A\s*<%#(?!.*herb:).*\w.*%>\s*\z/

  def test_every_disable_says_why
    output, = Open3.capture2('git', 'ls-files', '-z', chdir: ROOT)
    paths = output.split("\0").grep(%r{\.(rb|rake|erb|js|mjs|css|sh)\z|\A\.github/.+\.ya?ml\z|\A\.githooks/}).grep_v(%r{\A(app/assets/javascripts/ext/|app/assets/stylesheets/bootstrap5\.css|ckeditor/|test/lint_test\.rb)})
    missing = paths.flat_map do |path|
      lines = File.readlines(File.join(ROOT, path), encoding: 'UTF-8')
      lines.each_with_index.filter_map do |line, index|
        unexplained = DISABLES.any? { |disable, with_reason| line.match?(disable) && !line.match?(with_reason) } ||
                      (line.match?(HERB_DISABLE) && !(index.positive? && lines[index - 1].match?(HERB_REASON)))
        unexplained && "#{path}:#{index + 1}: #{line.strip}"
      end
    end
    assert_empty missing, "Say why after the rule (-- reason, or Linter: reason for erb_lint, or in an ERB comment on the line above for Herb)"
  end

  def ci_test_shards
    plan = YAML.load_file(File.join(ROOT, '.github/workflows/ruby.yml'))['jobs']['plan-tests']['steps'].find { |step| step['id'] == 'plan' }
    Integer(plan['env']['TEST_SHARDS'])
  end

  # GitHub's Free plan runs 20 jobs at once across the organisation, and a push to master also starts the lint job,
  # CodeQL's 3 and Sentry release's 1. More test jobs than this leaves some queued until others finish, as a second wave
  MAX_CI_TEST_GROUPS = 15

  def test_ci_test_jobs_fit_in_one_wave_of_jobs
    assert_operator ci_test_shards, :<=, MAX_CI_TEST_GROUPS, "Only #{MAX_CI_TEST_GROUPS} CI test jobs fit in one wave: lower TEST_SHARDS in .github/workflows/ruby.yml"
  end

  # CI's test jobs are planned from every test file (test/test_shares.rb), so each runs once, timed or not
  def test_ci_test_jobs_run_every_test_file_once
    files = Dir[File.join(ROOT, 'test/**/*_test.rb')].map { |f| f.delete_prefix(File.join(ROOT, 'test/')).delete_suffix('_test.rb') } - ['lint']
    assert_equal files.sort, TestShares.test_files
    timed, untimed = TestShares.test_files.partition.with_index { |_, index| index.even? }
    shares = TestShares.split(TestShares.weights(TestShares.test_files, timed.to_h { |name| ["test/#{name}_test.rb", 10.0] }), ci_test_shards)
    assert_equal ci_test_shards, shares.length
    assert_equal files.sort, shares.flatten.sort
    refute_empty untimed
  end

  # Slowest first, each to the share with least so far: no share is longer than the even split and the slowest file
  def test_test_shares_take_about_as_long_as_each_other
    weights = { 'a' => 50.0, 'b' => 40.0, 'c' => 30.0, 'd' => 20.0, 'e' => 20.0, 'f' => 10.0, 'g' => 10.0, 'h' => 5.0 }
    shares = TestShares.split(weights, 3)
    seconds = shares.map { |share| share.sum { |name| weights[name] } }
    assert_equal [[%w[a f h], %w[b e], %w[c d g]], [65.0, 60.0, 60.0]], [shares, seconds]
    assert_equal shares, TestShares.split(weights, 3)
    assert_equal [['a'], ['b']], TestShares.split({ 'a' => 1.0, 'b' => 1.0 }, 15)
  end

  # A file with no time yet counts as its number of tests at the average time a test of the timed files took
  def test_test_shares_weigh_an_untimed_file_by_its_tests
    timed, untimed = TestShares.test_files.select { |name| TestShares.tests_in(name).positive? }.first(2)
    weights = TestShares.weights([timed, untimed], { "test/#{timed}_test.rb" => TestShares.tests_in(timed) * 3.0, 'test/gone_test.rb' => 1000.0 })
    assert_in_delta TestShares.tests_in(untimed) * 3.0, weights[untimed]
  end

  # The copies other tools read are written from .mcp.json by rake mcp:sync, so none is edited on its own
  def test_mcp_copies_match_mcp_json
    load File.join(ROOT, 'tasks/mcp.rake')
    McpConfigFiles.files.each do |path, content|
      assert_equal content, File.read(File.join(ROOT, path), encoding: 'UTF-8'), "#{path} differs from .mcp.json: edit .mcp.json and run rake mcp:sync"
    end
  end

  # A server .mcp.json starts locally inherits every credential in the agent's environment, and npx -y would fetch it,
  # and its dependencies, at their newest releases. script/mcp-server runs it from mcp/package-lock.json, passing on
  # only the variables named with --keep: the ones the server's env gives it
  def test_local_mcp_servers_run_pinned_and_scrubbed
    require 'json'
    load File.join(ROOT, 'tasks/mcp.rake')
    bins = JSON.parse(File.read(File.join(ROOT, 'mcp/package.json')))['dependencies'].keys.flat_map do |package|
      bin = JSON.parse(File.read(File.join(ROOT, 'mcp/package-lock.json')))['packages']["node_modules/#{package}"]['bin']
      bin.is_a?(Hash) ? bin.keys : [package.split('/').last]
    end
    local = McpConfigFiles.servers.reject { |_, server| server['url'] }
    refute_empty local
    local.each do |name, server|
      assert_equal 'script/mcp-server', server['command'], ".mcp.json: run #{name} with script/mcp-server, not #{server['command']}"
      args = server['args'].dup
      kept = []
      kept << args.shift(2).last while args.first == '--keep'
      assert_equal (server['env'] || {}).keys.sort, kept.sort, ".mcp.json: #{name}'s --keep args should name exactly the variables in its env"
      assert_includes bins, args.first, ".mcp.json: #{name} runs #{args.first}, which no package in mcp/package.json provides: add it there and run npm install --before=<a week ago> in mcp"
    end
  end

  # Versions are exact, so a release can't arrive unchosen (and inside its 7-day cooldown: AGENTS.md, Dependencies)
  EXACT = /\A\d+\.\d+\.\d+\z/

  def test_dependency_versions_are_exact
    # ckeditor/ installs from its yarn.lock, which pins every version
    %w[package.json frontend/package.json mcp/package.json].each do |manifest|
      JSON.parse(File.read(File.join(ROOT, manifest))).values_at('dependencies', 'devDependencies').compact.reduce({}, :merge).each do |name, version|
        assert_match EXACT, version, "#{manifest}: pin #{name} to an exact version"
      end
    end

    packages = cdn_urls.filter_map { |url| url[%r{/npm/((?:@[^/]+/)?[^/]+)/}, 1] }
    packages += Dir[File.join(ROOT, 'tasks/*.rake')].flat_map { |f| File.read(f, encoding: 'UTF-8').scan(/'((?:@[\w.-]+\/)?[\w.-]+@[^']+)'/).flatten }
    refute_empty packages
    packages.flatten.each do |package|
      assert_match EXACT, package.rpartition('@').last, "pin #{package} to an exact version"
    end
  end

  # Every CDN file the app loads (config/frontend_dependencies.rb)
  def cdn_urls
    path = File.join(ROOT, 'config/frontend_dependencies.rb')
    Module.new.tap { |m| m.module_eval(File.read(path), path) }::FRONTEND_CDN_URLS.call(ROOT).uniq
  end

  # AGENTS.md, Dependencies: each CDN file has the hash cdn_tag writes as its integrity attribute (CdnTags checks each
  # template's own), and no hash is left over
  def test_cdn_files_have_integrity
    integrity = JSON.parse(File.read(File.join(ROOT, 'frontend/integrity.json')))
    urls = cdn_urls
    refute_empty urls
    assert_empty urls - integrity.keys, 'run rake frontend:integrity to hash these CDN files'
    assert_empty integrity.keys - urls, 'nothing loads these: run rake frontend:integrity, which drops them'
    integrity.each { |url, hash| assert_match %r{\Asha384-[A-Za-z0-9+/]{64}\z}, hash, url }

    # frontend/package.json lists only what the app loads, so no package nothing uses is kept up to date or raises security alerts
    listed = JSON.parse(File.read(File.join(ROOT, 'frontend/package.json')))['dependencies'].keys
    loaded = urls.filter_map { |url| url[%r{/npm/((?:@[^/]+/)?[^/@]+)@}, 1] }.uniq
    assert_empty listed - loaded, 'nothing loads these: remove them from frontend/package.json'
  end

  def test_doc_claims_are_the_text_before_each_marker
    source = "Intro. <!-- claim: first --> Then  more. <!-- claim: second --> Untested.\n- An item <!-- claim: item -->\n> Quoted <!-- claim: quote -->\n"
    claims = DocClaims.claims(source)
    assert_equal([['first', 'Intro.', 1], ['second', 'Then more.', 1], ['item', 'An item', 2], ['quote', 'Quoted', 3]], claims.map { |c| c.values_at(:id, :text, :line) })
    assert_equal DocClaims.hash('Intro.'), claims.first[:hash]
    assert_equal "Intro. Then  more. Untested.\n- An item\n> Quoted\n", DocClaims.strip(source)
  end

  # AGENTS.md, Docs and tests: each claim the docs mark is covered by a test, checked against the claim's current text
  def test_doc_claims_are_tested
    claims = Dir[File.join(ROOT, 'app/views/docs/md/*.md')].flat_map do |path|
      page = File.basename(path, '.md')
      DocClaims.claims(File.read(path, encoding: 'UTF-8')).map { |c| c.merge(ref: "#{page}/#{c[:id]}", at: "app/views/docs/md/#{page}.md:#{c[:line]}") }
    end
    refute_empty claims
    duplicates = claims.group_by { |c| c[:ref] }.select { |_, cs| cs.size > 1 }.keys
    assert_empty duplicates, 'Give each claim on a page its own id'
    claims = claims.to_h { |c| [c[:ref], c] }

    covers = Dir[File.join(ROOT, 'test/**/*_test.rb')].flat_map do |path|
      File.readlines(path, encoding: 'UTF-8').each_with_index.flat_map do |line, index|
        line[/\A\s*covers ('.+)/, 1].to_s.scan(/'([^']*)'/).flatten.map { |ref| [ref, "#{path.delete_prefix("#{ROOT}/")}:#{index + 1}"] }
      end
    end
    problems = covers.filter_map do |ref, at|
      id, hash = ref.split('@')
      claim = claims[id]
      if claim.nil?
        "#{at}: no claim #{id} in the docs (covers 'page/id@hash')"
      elsif hash != claim[:hash]
        "#{at}: #{claim[:at]} has changed since this test was checked against it. Check the test still tests \"#{claim[:text]}\", then cover '#{id}@#{claim[:hash]}'"
      end
    end
    assert_empty problems, problems.join("\n")
    untested = claims.values.reject { |c| covers.any? { |ref, _| ref.split('@').first == c[:ref] } }.map { |c| "#{c[:at]}: #{c[:ref]}" }
    assert_empty untested, "No test covers these claims: write one and add covers '<ref>@<hash>' to it\n#{untested.join("\n")}"
  end

  def test_route_marks_read_routes_as_controllers_write_them
    assert_equal 'app/app.rb', RouteMarks.routes['GET /'].split(':').first
    assert RouteMarks.routes.key?('GET /dadmin/edit/:model/:id'), "a named controller's get :edit, map: '/path'"
    assert RouteMarks.routes.key?('POST /e/:slug/orders/:order_id/restore_and_complete')
  end

  # AGENTS.md, Tests: a test covering a route says so (covers_route), so a new route needs a test
  def test_every_route_is_covered
    routes = RouteMarks.routes
    marks = RouteMarks.marks
    problems = marks.reject { |route, _| routes.key?(route) }.map do |route, at|
      "#{at}: covers_route '#{route}' names no route: write it as 'VERB /path', the path as the controller writes it"
    end
    assert_empty problems, problems.join("\n")
    uncovered = (routes.keys - marks.map(&:first)).map { |route| "#{routes[route]}: #{route}" }
    assert_empty uncovered, "No test covers these routes: write one starting covers_route 'VERB /path'\n#{uncovered.join("\n")}"
  end

  # AGENTS.md, Tests: a helper is defined once, in its test file or in a module in test/helpers that the files sharing
  # it include, so two files' copies can't drift apart, nor one name mean two things. Only the methods of test classes
  # and helper modules count, not of the fakes a test defines (a class RecordedEmail's header)
  def test_test_helpers_are_defined_once
    defined = Hash.new { |hash, name| hash[name] = [] }
    Dir[File.join(ROOT, 'test/**/*.rb')].each do |path|
      owner = nil
      File.foreach(path, encoding: 'UTF-8').with_index(1) do |line, number|
        owner = Regexp.last_match(1) if line =~ /\A(?:class|module) (\w+)/
        next unless owner&.match?(/(Test|Helpers|TestCase)\z/) && line =~ /\A  def (?:self\.)?(\w+[?!=]?)/

        defined[Regexp.last_match(1)] << "#{path.delete_prefix("#{ROOT}/")}:#{number}"
      end
    end
    repeated = defined.select { |_, ats| ats.map { |at| at.split(':').first }.uniq.size > 1 }
    assert_empty repeated, "Define each test helper once: share it in a module in test/helpers, or give each its own name\n#{repeated.map { |name, ats| "#{name}: #{ats.join(', ')}" }.join("\n")}"
  end

  # The helpers test classes and helper modules define: [name, file, line, body], the body without its def line or
  # comments and with its whitespace squeezed, for the methods written with an end (endless ones are a line each)
  def helper_definitions
    Dir[File.join(ROOT, 'test/**/*.rb')].flat_map do |path|
      owner = nil
      lines = File.readlines(path, encoding: 'UTF-8')
      lines.each_with_index.filter_map do |line, index|
        owner = Regexp.last_match(1) if line =~ /\A(?:class|module) (\w+)/
        next unless owner&.match?(/(Test|Helpers|TestCase)\z/) && line =~ /\A  def (?:self\.)?(\w+[?!=]?)(?!.*\) = |.* = )/

        name = Regexp.last_match(1)
        last = ((index + 1)...lines.size).find { |i| lines[i].start_with?('  end') }
        next unless last
        body = lines[(index + 1)...last].reject { |body_line| body_line.strip.start_with?('#') }.join.split.join(' ')
        [name, path.delete_prefix("#{ROOT}/"), index + 1, body]
      end
    end
  end

  # A helper copied under another name is as able to drift apart as one copied under the same name
  # (test_test_helpers_are_defined_once), so no two helpers have the same body. Bodies too short to be worth sharing
  # (a line calling another helper, say) don't count
  def test_test_helper_bodies_are_written_once
    repeated = helper_definitions.reject { |_, _, _, body| body.length < 40 }.group_by(&:last).values.select { |defs| defs.size > 1 }
    assert_empty repeated, "Write each helper once, sharing it in a module in test/helpers, rather than copying it under another name:\n" \
                           "#{repeated.map { |defs| defs.map { |name, path, line| "#{name} (#{path}:#{line})" }.join(', ') }.join("\n")}"
  end

  # AGENTS.md, Tests: each module in test/helpers is named for what it holds and its file (bookings_helpers.rb holds
  # BookingsHelpers), so test_test_helpers_are_defined_once, which finds them by name, checks them. It includes neither
  # Rack::Test::Methods nor Capybara::DSL, which the test files that use them include, so what a file includes says how
  # its tests reach the app (Dandelion/TestUnusedParadigm). Besides TestHelpers, which every test includes, each is
  # shared: a module only one test file includes belongs in that file, as does a helper only one test file calls (unless
  # another of its module's helpers calls it)
  def test_test_helper_modules
    tests = Dir[File.join(ROOT, 'test/**/*_test.rb')].to_h { |path| [path.delete_prefix("#{ROOT}/"), File.read(path, encoding: 'UTF-8')] }
    problems = Dir[File.join(ROOT, 'test/helpers/*.rb')].flat_map do |path|
      file = path.delete_prefix("#{ROOT}/")
      source = File.read(path, encoding: 'UTF-8')
      name = File.basename(path, '.rb').split('_').map(&:capitalize).join
      next ["#{file}: name it something_helpers.rb, for the SomethingHelpers it holds"] unless name.end_with?('Helpers')
      next ["#{file}: define module #{name} in it, for the file's name"] unless source.match?(/^module #{name}$/)

      included = source.scan(/^\s*include ((?:Rack::Test::Methods|Capybara::DSL))$/).flatten.map { |mixin| "#{file}: don't include #{mixin}; the test files that use it do" }
      next included if name == 'TestHelpers'

      includers = tests.select { |_, test| test.match?(/^\s*include #{name}$/) }
      next included + ["#{file}: #{includers.size} test file includes #{name}; define its helpers there"] if includers.size < 2

      helpers = source.scan(/^  def (?:self\.)?(\w+[?!=]?)/).flatten
      included + helpers.filter_map do |helper|
        called = /(?<![\w@:])#{Regexp.escape(helper)}(?![\w?!=:])/
        callers = includers.count { |_, test| test.match?(called) }
        "#{file}: fewer than two test files call #{helper}; define it in the one that does" if callers < 2 && source.scan(called).size < 2
      end
    end
    assert_empty problems, problems.join("\n")
  end

  # AGENTS.md is what every agent reads on every task, and points to the detail in docs/agents: each file there is
  # pointed to, and each pointer reaches a file
  def test_agents_md_points_to_each_agents_doc
    agents_md = File.read(File.join(ROOT, 'AGENTS.md'), encoding: 'UTF-8')
    pointed = agents_md.scan(%r{docs/agents/[\w-]+\.md}).uniq
    docs = Dir.glob('docs/agents/*.md', base: ROOT)
    assert_empty pointed - docs, 'AGENTS.md points to these, which docs/agents does not have'
    assert_empty docs - pointed, 'AGENTS.md does not point to these: add a pointer in the section they detail, saying when to read them'
  end

  # Code cites AGENTS.md by section ("AGENTS.md, Translation"), so renaming or removing a section strands its citations
  def test_agents_md_sections_cited_exist
    sections = File.read(File.join(ROOT, 'AGENTS.md'), encoding: 'UTF-8').scan(/^##+ (.+?)(?: \(.*\))?$/).flatten
    # Untracked files too (not ignored ones), so a new file's citations are checked before it's staged
    files, = Open3.capture2('git', 'ls-files', '-z', '--cached', '--others', '--exclude-standard', chdir: ROOT)
    missing = files.split("\0").uniq.flat_map do |path|
      full = File.join(ROOT, path)
      next [] if path == 'AGENTS.md' || !File.file?(full)

      File.read(full, encoding: 'UTF-8').scrub.scan(/AGENTS\.md(?:'s|,) ([A-Z].{0,40})/).flatten
          .reject { |cited| sections.any? { |section| cited.start_with?(section) } }
          .map { |cited| "#{path}: AGENTS.md has no section at the start of '#{cited}'" }
    end
    assert_empty missing
  end

  # AGENTS.md, Build/vendored code: CKEditor 38 and later show a Powered by CKEditor badge under the GPL
  def test_ckeditor_stays_on_37
    JSON.parse(File.read(File.join(ROOT, 'ckeditor/package.json'))).values_at('dependencies', 'devDependencies').compact.reduce({}, :merge).each do |name, version|
      assert_match(/\A[\^~]?37\./, version, "#{name} #{version}: keep CKEditor on 37") if name.start_with?('@ckeditor/', 'ckeditor5')
    end
  end

  def test_iframe_resizer_stays_on_4
    version = JSON.parse(File.read(File.join(ROOT, 'frontend/package.json')))['dependencies']['iframe-resizer']
    assert_match(/\A4\./, version, "iframe-resizer #{version}: keep iframe-resizer on 4")
  end

  # rake test:coverage's table of refusals no test triggered, from SimpleCov's results for a file
  def test_untaken_refusals_lists_refusals_in_branches_no_test_took
    require 'simplecov'
    require_relative 'setup/coverage'
    source = <<~RUBY
      halt 403 unless admin? || owner?
      kick! if banned?
      if missing
        # raise in a comment
        flash[:notice] = 'Not found'
        not_found
      end
      halt 404 unless found?
      redirect '/' unless signed_in?
      halt 403 unless event&.public?
    RUBY
    branch = ->(line, end_line = line) { "[:then, #{line}, #{line}, 0, #{end_line}, 10]" }
    branches = {
      '[:unless, 0, 1, 0, 1, 20]' => { branch.call(1) => 0, '[:else, 1, 1, 0, 1, 20]' => 2 },
      '[:if, 2, 2, 0, 2, 16]' => { branch.call(2) => 0 },
      '[:if, 3, 3, 0, 7, 3]' => { branch.call(4, 6) => 0 },
      '[:unless, 4, 8, 0, 8, 20]' => { branch.call(8) => 1 }, # taken, so the test triggers it
      '[:unless, 5, 9, 0, 9, 20]' => { branch.call(9) => 0 }, # untaken, but not a refusal
      # the halt ran when event was nil, so its &. never called public?
      '[:unless, 6, 10, 0, 10, 30]' => { branch.call(10) => 1 },
      '[:"&.", 7, 10, 16, 10, 30]' => { '[:then, 8, 10, 16, 10, 30]' => 0, '[:else, 9, 10, 16, 10, 30]' => 1 }
    }
    Dir.mktmpdir do |dir|
      ['app/controllers/x.rb', 'lib/ai/x.rb'].each do |path|
        FileUtils.mkdir_p(File.dirname("#{dir}/#{path}"))
        File.write("#{dir}/#{path}", source)
      end
      SimpleCov.root(dir)
      files = ['app/controllers/x.rb', 'lib/ai/x.rb'].map do |path|
        SimpleCov::SourceFile.new("#{dir}/#{path}", { 'lines' => [1] * 10, 'branches' => branches })
      end
      refusals = TestCoverage.untaken_refusals(files)
      assert_equal([['app/controllers/x.rb', 1, 'halt 403 unless admin? || owner?'], ['app/controllers/x.rb', 2, 'kick! if banned?'],
                    ['app/controllers/x.rb', 6, 'not_found']], refusals.map(&:to_a))

      summary = TestCoverage.untaken_refusals_summary(files, limit: 2)
      assert_includes summary, "\n### Untaken refusals: 3\n"
      assert_includes summary, '| app/controllers/x.rb:1 | <code>halt 403 unless admin? &#124;&#124; owner?</code> |'
      assert_includes summary, "\n…and 1 more"
      refute(summary.any? { |row| row.include?('x.rb:6') })
    end
  ensure
    SimpleCov.root(Dir.pwd)
  end

  # The map draws each point's pin from map.js's models, with its colour and icon: a model the /points route shows
  # popups for (app/controllers/map.rb) but map.js doesn't list puts no pin on the map at all
  def test_every_model_on_maps_has_a_pin
    points_models = File.read(File.join(ROOT, 'app/controllers/map.rb'))[/%w\[([^\]]+)\]\.include\?\(decrypted\[:model_name\]\)/, 1].split
    pin_models = File.read(File.join(ROOT, 'app/assets/javascripts/map.js')).scan(/\{ name: '(\w+)', color:/).flatten
    assert_includes points_models, 'Event'
    assert_empty points_models - pin_models, 'Add these models to the models in app/assets/javascripts/map.js, with a colour and icon for their pins'
  end
end

# The tests that run linters as commands. They mostly wait for them, so they run at the same time: a test here mustn't
# change anything others share (ENV, the working directory, constants, files outside its own temporary directory)
class LintCommandsTest < Minitest::Test
  parallelize_me!

  ROOT = LintTest::ROOT

  def node_modules!
    skip 'needs ESLint, Stylelint and Herb installed (npm ci)' unless %w[eslint stylelint herb-lint].all? { |tool| File.exist?(File.join(ROOT, 'node_modules/.bin', tool)) }
  end

  # Lints sources with ESLint's or Stylelint's own API, all in one Node process, as starting the linter for each case took
  # most of this file's time. Takes [source, path] pairs and returns, for each, ESLint's messages or Stylelint's rules
  NODE_LINT = <<~JS.freeze
    import { readFileSync } from 'node:fs'
    import { resolve } from 'node:path'
    const { tool, cases } = JSON.parse(readFileSync(0, 'utf8'))
    const results = []
    if (tool === 'eslint') {
      const eslint = new (await import('eslint')).ESLint()
      for (const [code, file] of cases) results.push((await eslint.lintText(code, { filePath: resolve(file) }))[0].messages.map((m) => `${m.line}:${m.column} ${m.message}`))
    } else {
      const stylelint = (await import('stylelint')).default
      for (const [code, file] of cases) results.push((await stylelint.lint({ code, codeFilename: resolve(file) })).results[0].warnings.map((w) => file.endsWith('.erb') ? `${w.line}:${w.column} ${w.rule}` : w.rule))
    }
    process.stdout.write(JSON.stringify(results))
  JS

  def node_lint(tool, cases)
    output, status = Open3.capture2('node', '--input-type=module', '-e', NODE_LINT, stdin_data: { tool: tool, cases: cases }.to_json, chdir: ROOT)
    assert status.success?, "#{tool} didn't run"
    JSON.parse(output)
  end

  def test_eslint_rules
    node_modules!
    bad = {
      %(/* global el */\nel.classList.add('d-none')) => /d-none/,
      %($('#x').html(`<span class="badge text-bg-success">${1}</span>`)) => /-success/,
      %($('#x').html('<span class="badge badge-info">')) => /badge-\*/,
      %($('#x').html('<span class="label">')) => /\.label/,
      %($('#x').addClass('mr-3')) => /ms-\*/,
      %($('#x').addClass('text-muted')) => /text-body-secondary/,
      %($('#x').html('<p class="small text-secondary">')) => /text-body-secondary/,
      %($('#x').attr('data-toggle', 'tooltip')) => /data-bs-\*/,
      %($('#x').html('<select name="y">')) => /form-select/,
      %($('#x').click(function () {})) => /\.on\('click'/,
      %(/* global save */\n$('#x').change(save)) => /\.on\('click'/,
      %($(window).scroll(() => {})) => /\.on\('click'/,
      %($('#x').show();) => /semicolon/,
      %(fetch('/x').then(function (response) { return response.text() })) => /jQuery/,
      # Text people read, from app/locale
      %($('#x').text('Loading...')) => /app\/locale/,
      %($('#x').html('<i class="bi bi-x"></i> Copied!')) => /app\/locale/,
      %(/* global ok */\n$('#x').text(ok ? 'Show names' : t('x'))) => /app\/locale/,
      %($('#x').append('<span class="y">' + t('x') + ' more</span>')) => /app\/locale/,
      %(/* global el */\nel.textContent = `${1} left`) => /app\/locale/,
      %($('#x').attr('title', 'Edit')) => /app\/locale/,
      %(alert('Done')) => /app\/locale/,
      "$('#x').show()\n" * 451 => /too many lines \(451\)/
    }
    good = <<~JS
      /* global data, el, url, rules */
      $('#x').on('click', function () { $(this).blur() }).click()
      rules.select(url)
      $('#x').html('<label class="form-label ms-2 media" data-bs-toggle="x"><select class="form-select">').addClass('text-end').removeClass('with-label')
      $('#x').text(t('loading')).attr('title', t('edit')).attr('data-x', 'Data').html('<i class="bi bi-x"></i> ').append(document.createTextNode(t('copied')))
      $('#x').html('<a href="' + url + '" class="btn">' + t('go') + '</a>').text(t('set_up').replace('%{name}', $('.card-header').text()))
      $('#x').append('<div class="col-auto"></div>').append('<img src="' + url + '" alt="">')
      data.append('audio', 'voice-note.webm')
      el.textContent = '⌛ ' + t('loading') + ' ×'
    JS
    good += "$('#x').show()\n// x\n\n" * 440 # up to max-lines, which counts neither comments nor blank lines
    *results, good_result = node_lint('eslint', [*bad.keys, good].map { |source| [source, 'app/assets/javascripts/x.js'] })
    bad.each_with_index do |(source, message), index|
      assert_equal 1, results[index].size, "ESLint on #{source}: #{results[index].inspect}"
      assert_match message, results[index].first
    end
    assert_empty good_result, 'ESLint flags Bootstrap 5 and our own classes'
  end

  # eslint.config.mjs lints a template's inline scripts and event attributes, where they are in the template
  def test_eslint_lints_templates
    node_modules!
    template = <<~ERB
      <a href="#" onclick="$(this).addClass('d-none'); return false">x</a>
      <% if x %>
        <script>
          const url = <%== '/x'.to_json %> + '<%= y %>'
          fetch(url)
        </script>
      <% end %>
      <script type="application/json">{"a": <%== 1 %>}</script>
      <script src="<%= z %>"></script>
      <button onclick="go(<%= w.to_json %>)" onmouseover="return true">y</button>
      <script type = "application/json">{"b": 2}</script>
      <a onClick = "x(&quot;y&quot;) &amp;&amp; $(this).hide()">z</a><script>fetch('/z')</script>
    ERB
    messages, = node_lint('eslint', [[template, 'app/views/x.erb']])
    assert_equal 5, messages.size, messages.inspect
    assert_match(/\A1:39 .*d-none/, messages[0])
    assert_match(/\A5:5 .*jQuery/, messages[1])
    assert_match(/\A10:18 .*'go' is not defined/, messages[2])
    # Spaced, mixed-case event attributes, with HTML entities, which move no columns
    assert_match(/\A12:15 .*'x' is not defined/, messages[3])
    assert_match(/\A12:72 .*jQuery/, messages[4])

    # Semicolons in the template, but not those put round an event attribute to lint it
    messages, = node_lint('eslint', [[%(<a onclick="$(this).hide();">x</a>\n<a onclick="$(this).hide()">y</a>), 'app/views/x.erb']])
    assert_equal 1, messages.size, messages.inspect
    assert_match(/\A1:27 .*semicolon/, messages[0])
  end

  def test_stylelint_rules
    node_modules!
    bad = {
      '.a { color: #fff; }' => 'declaration-property-value-disallowed-list',
      '.a { color: rgba(0, 0, 0, 0.5); }' => 'declaration-property-value-disallowed-list',
      '.a { color: white; }' => 'color-named',
      '.a { border-radius: 7px; }' => 'declaration-property-value-disallowed-list',
      '.a { box-shadow: 0 2px 9px var(--x); }' => 'declaration-property-value-disallowed-list',
      '.a { padding: 0 1rem; }' => 'declaration-property-value-disallowed-list',
      '.a { --bs-btn-padding-y: .25rem; }' => 'declaration-property-value-disallowed-list',
      '.a { margin-left: 4px; }' => 'declaration-property-unit-disallowed-list',
      '.a { top: 12px; }' => 'declaration-property-unit-disallowed-list',
      '.a { transition: all var(--transition-fast); }' => 'declaration-property-value-disallowed-list',
      '.a { transition-property: color, transform; }' => 'declaration-property-value-disallowed-list',
      '.a { transition: opacity 0.3s ease; }' => 'declaration-property-value-disallowed-list',
      '.a { animation: pulse 1s infinite; }' => 'declaration-property-value-disallowed-list'
    }
    good = <<~CSS
      .a { --c: #fff; color: rgba(var(--bs-black-rgb), 0.5); background: transparent; border: 1px solid var(--hairline); }
      .c { transition: opacity var(--transition-enter), translate var(--transition-enter), rotate var(--transition-fast), --fade-start var(--transition-fast); }
      .d { transition: none; animation: spin 2s linear; transform: translateY(50%); }
      .b { border-radius: 0 0 var(--bs-border-radius) 50%; box-shadow: inset 0 0 0 1px var(--x), var(--bs-box-shadow); margin: var(--space-xs) 0.375rem; }
      .e { padding: 0.625rem 5rem 3.5rem; margin: calc(1.5em + 1rem) auto; width: 1rem; }
    CSS
    cases = [*bad.keys, good].map { |source| [source, 'app/assets/stylesheets/x.css'] } << ['.a { color: var(--x); }', 'app/assets/stylesheets/email.css']
    *results, good_result, email_result = node_lint('stylelint', cases)
    bad.each_with_index { |(source, rule), index| assert_equal [rule], results[index], source }
    assert_empty good_result
    assert_equal ['declaration-property-value-disallowed-list'], email_result
  end

  # stylelint.config.mjs checks a template's <style>s and style attributes, where they are in the template
  def test_stylelint_lints_templates
    node_modules!
    template = <<~ERB
      <style>
        .a { color: #fff; margin: <%= x %>; }
        <%= 'b { c: d }' %>
      </style>
      <div style="<%= 'display: none' if y %>; border-radius: 4px; color: var(--theme-500)" class="z">
      <%# stylelint-disable-next-line declaration-property-unit-disallowed-list -- a reason %>
      <p style="padding: 3px"><p style = 'margin: <%= z %>px'>
    ERB
    email = %(<div style="color: #333; padding: 12px">\n<p style="color: var(--x)">)
    messages, email_messages = node_lint('stylelint', [[template, 'app/views/x.erb'], [email, 'app/views/emails/x.erb']])
    assert_equal ['2:15 declaration-property-value-disallowed-list', '5:57 declaration-property-value-disallowed-list'], messages
    assert_equal ['2:18 declaration-property-value-disallowed-list'], email_messages
  end

  # The rules .herb.yml turns on, and none of those it leaves off (Rails conventions and style)
  def test_herb_rules
    node_modules!
    bad = {
      '<h2>x</h1>' => 'parser-no-errors',
      "<% xs.each { |x| if x %>\n  <p>a</p>\n<% end } %>" => 'parser-no-errors',
      '<a class="a" class="b">x</a>' => 'html-no-duplicate-attributes',
      '<i class="bi bi-x" />' => 'html-no-self-closing',
      '<img src="a.png">' => 'html-img-require-alt',
      '<iframe src="/x"></iframe>' => 'html-iframe-has-title',
      '<h3></h3>' => 'html-no-empty-headings',
      '<input type="text" aria-hidden="true">' => 'html-no-aria-hidden-on-focusable',
      '<% x = 1 %>' => 'erb-no-unused-local-variable',
      "<% if x %>\n<% else %>\n  <p>a</p>\n<% end %>" => 'erb-no-empty-control-flow'
    }
    good = <<~ERB
      <% @events.each { |event| %>
        <img alt="" src="<%= event.image_url %>">
        <a href="#" data-confirm="Sure?" data-method="post">x</a>
      <% } %>
      <script>var a = 1</script>
      <% case x %>
      <% when 1 %>
        <h2 class="h4">y</h2>
      <% end %>
      <%# sheets.js fills it in %>
      <h3></h3> <%# herb:disable html-no-empty-headings %>
    ERB
    Dir.mktmpdir do |dir|
      files = [*bad.keys, good].each_with_index.map { |source, index| File.join(dir, "_#{index}.erb").tap { |f| File.write(f, source) } }
      output, = Open3.capture2('npx', '--no-install', 'herb-lint', '--config-file', '.herb.yml', '--force', '--json', *files, chdir: ROOT)
      offenses = JSON.parse(output)['offenses'].group_by { |offense| File.basename(offense['filename']) }
      bad.each_with_index do |(source, rule), index|
        assert_equal [rule], offenses.fetch("_#{index}.erb", []).map { |offense| offense['code'] }.uniq, source
      end
      assert_nil offenses["_#{bad.size}.erb"], 'Herb flags Rails conventions or a disabled line'
    end
  end

  def lint(*args)
    # LINT_TEST, as script/lint sets when it runs this file, so that a test giving it script/lint doesn't run this file again
    Open3.capture2e({ 'LINT_TEST' => '1' }, File.join(ROOT, 'script/lint'), *args, chdir: ROOT)
  end

  def test_script_lint_usage
    [[], %w[--staged x.rb], %w[--all --only nonsense], %w[--only]].each do |args|
      output, status = lint(*args)
      refute status.success?, args.inspect
      assert_match(/Usage/, output)
    end
  end

  def test_script_lint_runs_each_linter_on_its_files
    node_modules!
    files = %w[script/lint app/views/contact.erb app/assets/javascripts/utils.js app/assets/stylesheets/docs.css]
    output, status = lint(*files)
    assert status.success?, output
    assert_match(/Passed: RuboCop, erb_lint, ESLint, Stylelint, Herb/, output)
  end

  def test_script_lint_fails_on_a_built_file_without_its_source
    # --only eslint leaves these no files to lint, so only the check for built files runs
    output, status = lint('--only', 'eslint', 'app/assets/stylesheets/bootstrap5.css')
    refute status.success?, output
    assert_match(/bootstrap5.css is built from bootstrap5.scss/, output)
    output, status = lint('--only', 'eslint', 'app/assets/javascripts/ext/ckeditor.js')
    refute status.success?, output
    assert_match(/ckeditor.js is built from ckeditor/, output)
    output, status = lint('--only', 'eslint', 'app/assets/javascripts/ext/jquery-ui-autocomplete.min.js')
    refute status.success?, output
    assert_match(/jquery-ui-autocomplete.min.js is built from jQuery UI/, output)

    [%w[app/assets/stylesheets/bootstrap5.css app/assets/stylesheets/bootstrap5.scss], %w[app/assets/javascripts/ext/ckeditor.js ckeditor/yarn.lock],
     %w[app/assets/javascripts/ext/jquery-ui-autocomplete.min.js tasks/build.rake]].each do |files|
      output, status = lint('--only', 'eslint', *files)
      assert status.success?, output
    end
  end

  def test_script_lint_fails_on_an_offense
    Dir.mktmpdir do |dir|
      bad = File.join(dir, 'bad.rb')
      File.write(bad, "def x\n  y = 1\nend\n") # Lint/UselessAssignment, a warning
      output, status = lint(bad, 'script/lint')
      refute status.success?, output
      assert_match(/Failed: RuboCop/, output)
    end
  end

  def test_script_lint_runs_shellcheck
    skip 'needs uv installed' unless ENV['PATH'].split(File::PATH_SEPARATOR).any? { |dir| File.executable?(File.join(dir, 'uvx')) }
    Dir.mktmpdir do |dir|
      bad = File.join(dir, 'bad.sh')
      File.write(bad, "#!/bin/sh\necho $1\n") # SC2086, unquoted
      output, status = lint(bad)
      refute status.success?, output
      assert_match(/SC2086/, output)

      good = File.join(dir, 'good.sh')
      File.write(good, "#!/bin/sh\n# shellcheck disable=SC2086 # splits on purpose\necho $1\n")
      output, status = lint(good)
      assert status.success?, output
    end
  end

  def test_script_lint_runs_actionlint
    skip 'needs uv installed' unless ENV['PATH'].split(File::PATH_SEPARATOR).any? { |dir| File.executable?(File.join(dir, 'uvx')) }
    Dir.mktmpdir do |dir|
      # A workflow in a copy of the checkout's script/ and actionlint config, as script/lint runs from its parent, made
      # a git repository, where actionlint looks for its config. Git exports GIT_DIR and others to hooks, so in the
      # pre-commit hook git init would reinitialise the checkout's own repository (setting core.bare in its config) and
      # actionlint would look there: both run without them
      no_git_env = ENV.keys.grep(/\AGIT_/).to_h { |key| [key, nil] }
      _, status = Open3.capture2e(no_git_env, 'git', 'init', '-q', dir)
      assert status.success?
      assert File.directory?(File.join(dir, '.git'))
      FileUtils.mkdir_p(File.join(dir, '.github/workflows'))
      FileUtils.cp_r(File.join(ROOT, 'script'), dir)
      FileUtils.cp(File.join(ROOT, '.github/actionlint.yaml'), File.join(dir, '.github'))
      bad = File.join(dir, '.github/workflows/bad.yml')
      File.write(bad, <<~YAML)
        on: push
        jobs:
          x:
            runs-on: ubuntu-latest
            steps:
              - uses: $/.github/actions/ours
              - run: echo ${{ github.event.nope.x }} >> $GITHUB_ENV
      YAML
      output, status = Open3.capture2e(no_git_env, 'script/lint', '--only', 'actionlint', '.github/workflows/bad.yml', chdir: dir)
      output = output.force_encoding('UTF-8') # actionlint underlines with ^~~
      refute status.success?, output
      assert_match(/SC2086/, output) # ShellCheck, on the run: script
      refute_match(%r{actions/ours}, output) # the $/ self-repository syntax is fine
    end
  end
end
