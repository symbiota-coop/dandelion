# Dependencies: the detail

The detail behind AGENTS.md's Dependencies section. Read it before adding or bumping a gem, an npm package, a CDN file or a GitHub Action.

## Nightly updates

Each night `.github/workflows/package-updates.yml` runs `script/update_packages.rb`, which updates the gems, frontend packages, the linters' and MCP servers' npm packages, and actions `/stats/packages` lists to their newest releases out of the cooldown, and opens (or refreshes) a pull request from the `package-updates` branch. To keep a package on a major version, add it to `HOLD` in the script (or give a gem a constraint in the Gemfile).

While the repository variable `PACKAGE_UPDATES_AUTO_MERGE` is `true` (GitHub's Settings > Secrets and variables > Actions > Variables), `.github/workflows/package-updates-merge.yml` rebase-merges that pull request once all its checks pass, with nobody reviewing it. It leaves one with a failing check, or with commits the nightly workflow didn't make, for someone to merge. If a check or the merge fails, it comments on the pull request, mentioning the maintainer in its `NOTIFY`. Unset the variable, or set it to anything else, to merge them all by hand.

The nightly updates bump the exact pins in both `package.json` files, their `overrides` included, then run `npm update --before=<a week ago> --ignore-scripts`, which moves the packages' own dependencies in the lockfiles within their ranges, as `bundle lock --update` does for gems'.

## How each kind keeps the cooldown

- Gems: the Gemfile's source has `cooldown: 7`, so Bundler enforces it
- GitHub Actions are pinned to a commit of a release at least 7 days old, with the release as a comment (zizmor's `unpinned-uses`), but for ruby/setup-ruby when the Gemfile's Ruby is newer than that release knows: then it's the first release that knows it. zizmor's, actionlint's and ShellCheck's own versions are in `script/lint`, and uv's in `.github/workflows/ruby.yml` and `script/agent-env/install.sh`
- `rake bootstrap:build` runs `npm install` with `--before` set to 7 days ago
- The one deliberate exception: the daily Codex review installs `@openai/codex@latest`, so a new Codex model (`config/models.yml`) works as soon as a CLI supporting it is out. Don't report it as a cooldown bug or change it to `--before` (the opencode review does use `--before`)
- `mcp/package.json` is the MCP servers `.mcp.json` runs locally, installed from its `package-lock.json` like the linters below. To add or bump one, pin it in `mcp/package.json` and run `npm install --before=<the date a week ago> --ignore-scripts` in `mcp`
- The root `package.json` is only linters: ESLint, Stylelint, the PostCSS parser Stylelint reads templates with, and Herb's linter. It installs from `package-lock.json` (`npm ci`): when adding or bumping one, run `npm install --before=<the date a week ago>` so its own dependencies are a week old too
- `ckeditor/` installs from its `yarn.lock`. Yarn 1 has no cooldown, so when refreshing the lockfile (`yarn upgrade`), check the new versions' release dates (`npm view <package> time`) and pin back any that are under a week old

## Frontend packages and CDN files

The packages the app loads from jsDelivr have their versions in `frontend/package.json`, and only there: nothing installs them, `config/frontend_dependencies.rb` reads them. `FRONTEND_DEPENDENCIES` there lists the packages every page loads and their files; a page that needs one of its own loads it with `cdn_tag`. Like gems, they're bumped by hand (`/stats/packages` lists what's outdated, for both), and GitHub's security alerts read the same file.

CDN files load with `cdn_tag` (`CdnTags`), whose `integrity` attribute makes the browser refuse a file that's changed since we chose it. After adding or bumping one (CI's lint job fails until you do), run `rake frontend:integrity`, which hashes each CDN file that has no hash yet into `frontend/integrity.json` and drops those nothing loads any more. It keeps the hashes it has rather than trusting the CDN again, and refuses to hash a version of an npm package released less than 7 days ago, as a hash pins whatever the version is. Load a file the package ships: jsDelivr minifies a `.min` file a package lacks on the fly, and the task refuses one, as that output can change.

iframe-resizer stays on 4 (4.4.5 is MIT): 5 and later are GPL-3.0, or a paid licence. The embed code in `app/views/docs/md/events.md` loads its parent script at the same version.
