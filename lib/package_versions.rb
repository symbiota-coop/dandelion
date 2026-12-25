# The versions of what we depend on, for /stats/packages: the gems, npm packages and GitHub Actions the app and its
# workflows use, and Ruby, each with the release we have and those we could upgrade to, asked of RubyGems, npm, GitHub and
# ruby-lang.org as the page loads.
#
# Each list is of hashes: name, version, available_versions (the releases out of the cooldown, missing if the registry
# couldn't say), release_date, latest_release_date, downloads, homepage, source_code, info, and what only its tab shows.
#
# script/update_packages.rb, which updates the same packages, has its own lookups: it runs on the standard library
# alone, before bundle install, so it can't use this
module PackageVersions
  class << self
    # The Ruby and the gems the Gemfile names (but not GitHub gems, which aren't on RubyGems)
    def gems
      gemfile_content = File.read(Padrino.root('Gemfile'), encoding: 'UTF-8')
      gem_names = gemfile_content.each_line.filter_map do |line|
        next if line.strip.start_with?('#') || line.include?('github:')

        line[/gem ['"]([^'"]+)['"]/, 1]
      end.uniq

      look_up([:ruby] + gem_names) do |gem_name|
        gem_name == :ruby ? ruby_info(gemfile_content[/^ruby ['"]([^'"]+)['"]/, 1]) : gem_info(gem_name)
      end
    end

    # Each npm package the app loads from the CDN (FRONTEND_CDN_URLS), with its files' URLs for the size column, and where
    # it's loaded: on every page (FRONTEND_DEPENDENCIES and the layout's own, jQuery) or by the templates that name its files
    def frontend
      shared = FRONTEND_DEPENDENCIES.flat_map { |package, files| files.split.map { |f| FRONTEND_NPM_URL.call(package, f) } }
      views = "#{Padrino.root('app/views')}/"
      templates = Dir["#{views}**/*.erb"].to_h { |f| [f.delete_prefix(views).delete_suffix('.erb'), FRONTEND_TEMPLATE_CDN_URLS.call(File.read(f, encoding: 'UTF-8'))] }
      packages = FRONTEND_CDN_URLS.call(Padrino.root).uniq.group_by { |url| url[%r{/npm/((?:@[^/]+/)?[^/]+)/}, 1] }.except(nil)

      look_up(packages.to_a) do |path, file_urls|
        loaded_on = file_urls.intersect?(shared) ? [] : templates.select { |_, urls| urls.intersect?(file_urls) }.keys
        loaded_on = [] if loaded_on == ['layouts/_dependencies']
        npm_package(path).merge(file_urls: file_urls, loaded_on: loaded_on)
      end
    end

    # The npm packages installed from a package.json rather than loaded from the CDN: the linters' (package.json) and the
    # local MCP servers' (mcp/package.json), each a dependency or an override (a pin on a package's own dependency), with
    # the file that pins it. script/update_packages.rb updates the same ones
    def npm
      pins = ['package.json', 'mcp/package.json'].flat_map do |file|
        json = JSON.parse(File.read(Padrino.root(file), encoding: 'UTF-8'))
        %w[dependencies devDependencies overrides].flat_map do |key|
          (json[key] || {}).filter_map do |name, version|
            { name: name, version: version, file: file, override: key == 'overrides' } if version.is_a?(String)
          end
        end
      end

      look_up(pins) do |pin|
        npm_package("#{pin[:name]}@#{pin[:version]}").merge(file: pin[:file], override: pin[:override])
      end
    end

    # Each action the workflows and our own actions in .github use (uses: owner/repo[/path]@sha # v1.2.3), by repository,
    # with the releases their comments name (less the v, as the other tabs show versions) and the files that use it. Actions in this repository ($/...) aren't listed
    def github_actions
      uses = Dir[Padrino.root('.github/{workflows/*,actions/*/action}.{yml,yaml}')].flat_map do |file|
        File.read(file, encoding: 'UTF-8').scan(%r{uses:\s*([\w.-]+/[\w.-]+)[^@\s]*@(\S+)(?:\s*#\s*(\S+))?}).map do |repo, ref, version|
          { repo: repo, version: (version || ref).delete_prefix('v'), file: file.delete_prefix("#{Padrino.root}/") }
        end
      end

      look_up(uses.group_by { |use| use[:repo] }.to_a) do |repo, repo_uses|
        github_action(repo, repo_uses.map { |use| use[:version] }.uniq).merge(used_in: repo_uses.map { |use| use[:file] }.uniq)
      end
    end

    def gem_info(gem_name)
      response = registry_get("https://rubygems.org/api/v1/gems/#{gem_name}.json")
      return { name: gem_name } unless response.status == 200

      data = JSON.parse(response.body)
      version = installed_gem_version(gem_name) || data['version']
      versions = rubygems_versions(gem_name) || []
      # The lockfile names a platform gem's platform too (nokogiri 1.18.0-arm64-darwin)
      released = versions.find { |entry| [entry['number'], "#{entry['number']}-#{entry['platform']}"].include?(version) }
      # A version's first platform's release, as each platform's gem is pushed separately
      releases = releases_outside_cooldown(versions.group_by { |entry| entry['number'] }.transform_values { |entries| entries.map { |entry| Time.parse(entry['created_at']) }.min })
      {
        name: data['name'],
        version: version,
        available_versions: releases.keys,
        release_date: released && Time.parse(released['created_at']),
        latest_release_date: latest_release(releases),
        downloads: data['downloads'],
        homepage: data['homepage_uri'],
        source_code: data['source_code_uri'],
        info: data['info']&.to_s&.split('.')&.first
      }
    rescue StandardError
      { name: gem_name }
    end

    private

    # Runs the block on each item in its own thread, returning the non-nil results newest latest release first (unknown
    # dates at the bottom), as the tables sort them
    def look_up(items, &)
      items.map { |item| Thread.new(item, &) }.filter_map(&:value).sort_by { |package| -package[:latest_release_date].to_i }
    end

    # Of a package's releases ({ version => release time }), those out of the 7-day cooldown on new versions (AGENTS.md's
    # Dependencies): the ones we can upgrade to, so the tables offer only these
    def releases_outside_cooldown(releases)
      releases.select { |_, released_at| released_at && released_at <= 7.days.ago }
    end

    # The highest version of a package's releases, and its release time
    def latest_release(releases)
      releases.filter_map do |version, released_at|
        [Gem::Version.new(version), released_at]
      rescue ArgumentError
        nil
      end.max_by(&:first)&.last
    end

    # Puma has few threads, so a registry that stops answering can't hold one for long
    def registry_get(url)
      Faraday.get(url) do |request|
        request.options.open_timeout = 5
        request.options.timeout = 10
      end
    end

    # A gem's stable releases, newest first, each with its number, platform and created_at
    def rubygems_versions(gem_name)
      response = registry_get("https://rubygems.org/api/v1/versions/#{gem_name}.json")
      return nil unless response.status == 200

      JSON.parse(response.body).reject { |entry| entry['prerelease'] }
    rescue Faraday::Error, JSON::ParserError
      nil
    rescue StandardError => e
      # The gem's row goes on without its releases
      ErrorReporting.capture_exception(e, context: { gem: gem_name })
      nil
    end

    def installed_gem_version(gem_name)
      gemfile_lock_path = Padrino.root('Gemfile.lock')
      return nil unless File.exist?(gemfile_lock_path)

      content = File.read(gemfile_lock_path)
      # Look for all gem entries in Gemfile.lock format: "gem_name (version)"
      # Actual installed gems are at 4 spaces indentation and have simple version numbers
      # Dependency requirements are at 6+ spaces and have constraints like ">= 5.0"
      matches = content.scan(/^(\s+)#{Regexp.escape(gem_name)}\s+\(([^)]+)\)/)

      matches.each do |indent, version|
        # Actual gem entries are at 4 spaces, and version should look like a version number
        # (not contain operators like >=, ~>, <, etc.)
        return version if indent.length == 4 && !version.match?(/[<>=~]/)
      end

      # Fallback: return the last match (actual gems come after dependencies)
      matches.last&.last
    end

    # A row for the gems table: the running Ruby against ruby-lang.org's list of releases, and the Ruby the Gemfile asks for
    def ruby_info(gemfile_version)
      ruby = { name: 'ruby', url: 'https://www.ruby-lang.org/en/downloads/releases/', version: RUBY_VERSION, gemfile_version: gemfile_version,
               homepage: 'https://www.ruby-lang.org', source_code: 'https://github.com/ruby/ruby', info: I18n.t('lib.package_versions.ruby_info') }
      response = registry_get('https://raw.githubusercontent.com/ruby/www.ruby-lang.org/master/_data/releases.yml')
      return ruby unless response.status == 200

      releases = YAML.safe_load(response.body, permitted_classes: [Date]).to_h do |release|
        [release['version'].to_s, release['date']&.then { |date| Time.utc(date.year, date.month, date.day) }]
      end
      stable_releases = releases_outside_cooldown(releases.reject { |version, _| version.include?('-') })
      ruby.merge(available_versions: stable_releases.keys, release_date: releases[RUBY_VERSION], latest_release_date: latest_release(stable_releases))
    rescue StandardError
      ruby
    end

    def npm_package(path)
      # jsDelivr npm format: 'package@version' => 'files' (the package may be scoped: '@scope/package@version')
      name, _, version = path.rpartition('@')

      response = registry_get("https://registry.npmjs.org/#{name.gsub('/', '%2F')}")
      return { name: name, version: version, source: 'npm' } unless response.status == 200

      data = JSON.parse(response.body)
      released_at = data.dig('time', version)
      stable_versions = data['versions']&.keys&.reject { |v| v.include?('-') } || []
      releases = releases_outside_cooldown(stable_versions.to_h { |v| [v, data.dig('time', v)&.then { |time| Time.parse(time) }] })

      {
        name: name,
        version: version,
        available_versions: releases.keys,
        release_date: released_at && Time.parse(released_at),
        latest_release_date: latest_release(releases),
        downloads: npm_weekly_downloads(name),
        source: 'npm',
        homepage: data['homepage'],
        source_code: data.dig('repository', 'url')&.sub(/\Agit\+/, '')&.sub(%r{\A(git|ssh)://(git@)?}, 'https://')&.sub(/\.git\z/, ''),
        info: data['description']&.split('.')&.first
      }
    rescue StandardError => e
      ErrorReporting.capture_exception(e, context: { package: name })
      { name: name, version: version, source: 'npm' }
    end

    # npm's downloads over the last week, the figure npmjs.com shows
    def npm_weekly_downloads(name)
      response = registry_get("https://api.npmjs.org/downloads/point/last-week/#{name.gsub('/', '%2F')}")
      JSON.parse(response.body)['downloads'] if response.status == 200
    rescue Faraday::Error, JSON::ParserError
      nil
    rescue StandardError => e
      # The package's row goes on without its downloads
      ErrorReporting.capture_exception(e, context: { package: name })
      nil
    end

    # An action's repository and its releases (the latest 100, so an old pin of an action that releases often may have no
    # release date), against the first of the releases we pin it to
    def github_action(repo, versions)
      data = Github.get("repos/#{repo}")
      published = Github.get("repos/#{repo}/releases", per_page: 100).reject { |release| release['draft'] || release['prerelease'] }
      tags = published.to_h { |release| [release['tag_name'].delete_prefix('v'), Time.parse(release['published_at'])] }
      releases = releases_outside_cooldown(tags)
      version = versions.first
      {
        name: repo,
        version: version,
        versions: versions,
        available_versions: releases.keys,
        release_date: tags[version],
        latest_release_date: latest_release(releases),
        downloads: data['stargazers_count'],
        homepage: data['homepage'],
        source_code: data['html_url'],
        info: data['description']&.split('.')&.first
      }
    rescue StandardError
      { name: repo, version: versions.first, versions: versions }
    end
  end
end
