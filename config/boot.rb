RACK_ENV = ENV['RACK_ENV'] ||= 'development' unless defined?(RACK_ENV)
PADRINO_ROOT = File.expand_path('..', __dir__) unless defined?(PADRINO_ROOT)
EMAIL_REGEX = /\A[^@\s]+@[^@\s]+\.[^@\s]+\z/
MAP_POINTS_LIMIT = 1000
# The default theme colour, Dandelion's green (--color-green-500 in app.css)
DEFAULT_THEME_COLOR = '#00af5e'.freeze
CACHEBUST_DIGESTS = {} # rubocop:disable Style/MutableConstant -- a per-process cache, filled as it goes; a race only works a value out twice
LIBRARY_CACHE = {} # rubocop:disable Style/MutableConstant -- a per-process cache, filled as it goes; a race only works a value out twice
# Our files are UTF-8, whatever the host's locale: Ruby otherwise reads them in the locale's encoding, US-ASCII where
# LANG isn't set, and Padrino no longer sets this. Email templates with a ✓ or £ would then fail to render
Encoding.default_external = Encoding::UTF_8

# Each test run gets its own database, which test/setup/cleanup.rb drops afterwards, and a free port, so runs at the
# same time (in one checkout or several) can't wipe each other's data or clash on the port
if RACK_ENV == 'test'
  require 'socket'
  ENV['TEST_DATABASE'] = "dandelion_test_#{Process.pid}"
  # Capybara binds the port seconds later, so a port the OS picks now could be taken by another run by then.
  # Instead, each run takes the first free port in its own block of 10, set by its process ID. The blocks stay
  # below 32768, where Linux starts the ephemeral ports it gives the local end of outgoing connections (macOS
  # starts at 49152): a pooled Mongo connection on the chosen port would stop Capybara's Puma binding it
  port_free = lambda do |port|
    TCPServer.new('127.0.0.1', port).close
    true
  rescue Errno::EADDRINUSE, Errno::EACCES
    false
  end
  block = 10_000 + ((Process.pid % 2000) * 10)
  port = (block...(block + 10)).find(&port_free)
  raise "No free port in #{block}-#{block + 9}" unless port
  ENV['PORT'] = port.to_s
  # The how-to videos (CREATE_VIDEO) show the links people will use, and Gravatar must fetch the avatar fallback from a
  # host it can reach, so they use the canonical install's (no route redirects to BASE_URI, so the run stays local)
  ENV['BASE_URI'] = ENV['CREATE_VIDEO'] ? 'https://dandelion.events' : "http://127.0.0.1:#{ENV['PORT']}"
end

require 'rubygems' unless defined?(Gem)
require 'bundler/setup'
require 'active_support/time'
require 'active_support/security_utils'
require 'will_paginate/array'
require 'will_paginate/mongoid'
require 'csv'
Bundler.require(:default, RACK_ENV)

# The AI models the app and the how-to videos use
AI_MODELS = YAML.safe_load_file("#{PADRINO_ROOT}/config/models.yml", symbolize_names: true, freeze: true)

Mongoid.load!("#{PADRINO_ROOT}/config/mongoid.yml")
Mongoid.raise_not_found_error = false
Mongoid.autosave_saves_unchanged_documents = false

# Padrino loads each glob shallow-first, so models/*.rb would run before
# models/concerns and every model would NameError on CoreExtensions and reload.
models_glob = Padrino.dependency_paths.index("#{Padrino.root}/models/**/*.rb") || Padrino.dependency_paths.length
Padrino.dependency_paths.insert(models_glob, "#{Padrino.root}/models/concerns/**/*.rb")

require_relative 'test_safe_load' if Padrino.env == :test

Padrino.load!

require_relative 'sentry_config'
require_relative 'dragonfly_config'
require_relative 'frontend_dependencies'

# Fetch the library's books and films as the app boots, so no request waits on GitHub for them
Library.books && Library.films unless Padrino.env == :test

# POST too, so Bluesky's request phase can take only a POST: OmniAuth checks a POST's authenticity_token first
# (its default request_validation_phase), and its other providers' links stay GETs
OmniAuth.config.allowed_request_methods = %i[get post]
OmniAuth.config.logger = Logger.new(IO::NULL)

Delayed::Worker.max_attempts = 1
Delayed::Worker.max_run_time = 15.minutes
Delayed::Worker.destroy_failed_jobs = false

# Cost 12 takes ~275 ms a hash, and every account the test factory creates hashes a password.
# The cost is stored in each hash, so hashes made here still verify anywhere
BCrypt::Engine.cost = BCrypt::Engine::MIN_COST if %i[test development].include?(Padrino.env)

# UI text is in app/locale, each key with its text in every language, which LocaleFiles turns into I18n's layout
# (AGENTS.md, Translation). Padrino loads it when the app is set up, but the worker, rake tasks and scripts send emails
# without that, so it's loaded here too. padrino-helpers' own locale files are for other languages than ours, so they're
# not available; framework.yml has Portuguese for the gems
require_relative '../lib/locale_files'
I18n::Backend::Simple.prepend(LocaleFiles::I18nBackend)
I18n.load_path |= LocaleFiles.paths
I18n.available_locales = %i[en de es fr pt-PT sv]
I18n.default_locale = :en
# A key a translation lacks shows its English rather than failing (test_translations_complete keeps them complete)
require 'i18n/backend/fallbacks'
I18n::Backend::Simple.include(I18n::Backend::Fallbacks)
I18n.fallbacks = I18n::Locale::Fallbacks.new(:en)
# Country names in each language (Account.countries). The countries gem names Portuguese pt, and has no pt-PT
ISO3166.configure { |config| config.locales = %i[en de es fr pt sv] }

Money.default_currency = ENV['DEFAULT_CURRENCY']
Money.default_bank = DandelionBank.new
Money.locale_backend = :currency
Money.rounding_mode = BigDecimal::ROUND_HALF_UP

if Padrino.env == :production
  begin
    MaxMinder.download
    MaxMinder.reader
  rescue StandardError => e
    ErrorReporting.capture_exception(e)
  end
end

Time.zone = ENV['DEFAULT_TIME_ZONE']

Geocoder.configure(
  lookup: :google,
  google: {
    api_key: ENV['GOOGLE_MAPS_API_KEY'] || 'missing_api_key'
  }
)

Timezone::Lookup.config(:google) do |c|
  c.api_key = ENV['GOOGLE_MAPS_API_KEY'] || 'missing_api_key'
end
