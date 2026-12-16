# Dandelion

Dandelion (canonical install https://dandelion.events) is a Ruby/Mongo app based on the Padrino framework, which is in turn based on Sinatra. (It is NOT a Rails app.)

The ORM is Mongoid, not ActiveRecord.

Code map: controllers in `app/controllers`, views in `app/views`, CSS/JS in `app/assets`; models in `models`, with shared model code in `models/concerns`; view helpers in `app/helpers`; other library code in `lib` (form builder, payments, mail, auth); boot and config in `config`; rake tasks in `tasks`; tests in `test`. Background jobs use delayed_job (`handle_asynchronously` or `.delay`), run by the `worker` process in `Procfile`.

## Crucial restrictions

The rules that must never be broken, whatever the task. The section each names says why:

- Never attempt to access ENV vars on Render
- Never attempt to write to the production database, including with the MongoDB MCP's write tools (MCP servers)
- Never skip the pre-commit hook with `--no-verify` (Linting)
- Never stage or commit another session's changes: no `git add -A` or `git commit -a` (Committing)
- Never attempt to run the full test suite (Tests)
- Never edit built or vendored files: `ext/ckeditor.js`, `bootstrap5.css`, the jQuery UI builds (Build/vendored code)
- Never use a gem or JS package version released less than 7 days ago (Dependencies)

## Many agents

Dandelion is built with many coding agents (Claude Code, Codex, opencode and others), on our own machines and in the cloud, and often several at once in the same checkout. It's set up so that any of them can work on it equally well, with nothing that only works for one:

- Instructions: this file is the instructions for every agent. Write what an agent needs to know here, for any agent, rather than in a tool's own file (`CLAUDE.md`, `.github/copilot-instructions.md`...), which other agents wouldn't read and which would drift from this one. Claude Code reads this file itself when there's no `CLAUDE.md`
- Memories: don't save what you learn to a tool's own memory (Claude Code's memory files, Codex's memories...), which only that tool reads, on one machine. If it's worth remembering, add it here
- Rules: a rule that code can check gets a check (Linting), not just a line here, so it holds whichever agent wrote the code. The checks run where every agent passes: the pre-commit hook (Linting), as every agent commits with git, and CI. Don't rely on one tool's hooks or settings to enforce a rule
- Setup: `script/agent-env/` installs and starts everything for any environment, and each tool's own config only calls it (Cloud agents)
- MCP servers: defined once in `.mcp.json` and copied into each tool's format by `rake mcp:sync` (MCP servers)
- Shared checkouts: other sessions may be editing the same files, so commit only your own changes (Committing)
- Automation: workflows in `.github/workflows` run Claude, Codex and opencode on daily bug reviews, and Claude on new issues and on drafting replies to users' emails. Read `.github/workflows/README.md` before changing one, its prompt (`.github/prompts`) or its models (`.github/models.env`). This repo's workflow logs are public, so keep emails and query results out of anything its workflows print

## Committing

Commit only the changes you made: other sessions may be editing the same checkout, so stage your files by name rather than with `git add -A` or `git commit -a`.

To find a pushed commit's CI runs, give `gh run list --commit` the full SHA (`gh run list --commit "$(git rev-parse HEAD)"`). It matches only the full 40 characters, and a short SHA lists nothing rather than failing, so a script that waits for runs to appear or finish waits forever while CI fails unnoticed.

## Linting

`script/lint` runs our linters, each on the files of its kind: RuboCop, with our own cops (`.rubocop/dandelion/`), also on the Ruby in templates through erb_lint; erb_lint (`.erb_linters/`); ESLint (`eslint.config.mjs`) and Stylelint (`stylelint.config.mjs`), also on the scripts and styles in templates; Herb (`.herb.yml`); zizmor and actionlint (`.github/actionlint.yaml`) on `.github`; ShellCheck; and `test/lint_test.rb`, which tests our checks and the rules no linter covers. Each rule's message says what to do instead, and its config or code says why. CI's lint job runs it, so it is the one place their commands and flags are set. Run it on the files you add or change as you go, and fix what it reports:

```bash
script/lint <files>
```

- A linter's config among the files runs that linter on everything, as CI does; `--all` runs them all, and `--only <linter>` just one. Run `npm ci` first if `node_modules` is missing, and install uv (https://docs.astral.sh/uv/) if `uvx` is
- The pre-commit hook (`.githooks/pre-commit`) runs `script/lint --staged`, on the staged version of each file (and `test/lint_test.rb` in a copy of the index, as it reads the whole checkout), so another session's unstaged edits don't count. Git runs it once `core.hooksPath` is `.githooks` (`script/agent-env/install.sh` sets it; otherwise run `git config core.hooksPath .githooks` once). If it fails, fix the offenses and commit again. Never skip it with `--no-verify`
- Disable a check only where its rule genuinely doesn't apply, and say why (`test_every_disable_says_why`): `# rubocop:disable Dandelion/... -- reason`, `<%# erb_lint:disable DesignClasses: reason %>`, `// eslint-disable-next-line <rule> -- reason`, `/* stylelint-disable-line <rule> -- reason */` (or `<%# stylelint-disable-next-line <rule> -- reason %>` in a template), `# zizmor: ignore[<audit>] -- reason`, `# shellcheck disable=SC2086 # reason`, and for Herb the reason in an ERB comment on the line above. actionlint has no disable comments: add an `ignore` pattern to its config, saying why
- Scripts in templates share the page's globals, so a library or a function another file or template defines needs adding to `libraries` or `shared` in `eslint.config.mjs`
- A rule that code can check gets a check: a cop, linter or config rule, or a test in `test/lint_test.rb`, with cases there (each cop's `@example`, good and bad, is tested as it stands). It doesn't boot the app: `bundle exec ruby -I test test/lint_test.rb`

## Running the app

- The app needs libvips (`brew install vips`, or `libvips-tools` on Debian and Ubuntu), which draws and processes every image (Dragonfly's, avatars, YouTube thumbnails)
- Run `foreman run bundle exec rake db:seed` to seed the database
- Run `foreman start -e .env web` to start the web process (Puma on port 3000) if it is not already running. In a cloud environment it starts on boot (Cloud agents)
- Login with `SEED_ACCOUNT_EMAIL` and `SEED_ACCOUNT_PASSWORD` in `.env`

## MCP servers

- Project MCP servers come from the committed `.mcp.json`, which Claude Code reads, its `${VAR}`s filled from your shell. Other tools don't read it, so each has its own committed copy of the same servers, with secrets read from the environment rather than written in: `.codex/config.toml` (`env_vars` and `bearer_token_env_var`; Codex only reads it in trusted projects) and `.opencode/opencode.json` (`{env:VAR}`), which `rake mcp:sync` writes from it. Variables in `.mcp.json` can't have defaults (`${VAR:-x}`), as the others can't express them
- Local (stdio) servers run through `script/mcp-server`, never `npx -y`: it installs `mcp/package-lock.json` (npm ci, no install scripts) when it changes and runs the server from it, so neither the server nor its dependencies can be a release inside the cooldown (Dependencies), and it clears the environment but for the basics and the variables named with `--keep`, so a server doesn't get every other credential in a cloud environment (`test_local_mcp_servers_run_pinned_and_scrubbed`). To add or bump one, pin it in `mcp/package.json` and run `npm install --before=<the date a week ago> --ignore-scripts` in `mcp`
- MongoDB MCP: `.mcp.json` runs `mongodb-atlas-mcp-remote`, a proxy to the Atlas Managed MCP Server (`https://mcp.mongodb.com`), with read-only access to production. The server lists write tools (`insert-many`, `update-many`, `delete-many`, `drop-*`, `atlas-create-*`); never call them

## Mongo

- We set `Mongoid.raise_not_found_error = false` in `boot.rb` so `Model.find(id)` returns `nil` for invalid ids
- Nil booleans are converted to false using `after_initialize :convert_nil_booleans_to_false` and `before_validation :convert_nil_booleans_to_false`
- Defaults (`Dandelion/CallbackDefault`): give a field a constant default with `default:` on its `field`, which is set when a record is built or loaded without the field. Fill it in a `before_validation` callback (`self.worth = 1 unless worth`) only when a form can blank the field (a blank Integer or Float casts to nil), so blank means the default, with a disable saying so. A default that depends on other fields (`self.currency ||= default_currency`) goes in the callback. `default:` doesn't stop code setting nil, so a field that's `inc`'d or summed must never be set to nil
- Mongo indexes are created directly in the database, and are not defined in model files (`Dandelion/MongoidIndex`)
- `Event.hinted(index_name)` makes MongoDB skip query planning, for queries it can't cache a plan for (e.g. an organisation's events `$or`, ~300 ms to plan: `events_including_cohosted.hinted(Event::HOSTS_INDEX)`). Hint only at call sites that need it, since it overrides more selective indexes. Index existence is checked once per process: dropping a hinted index needs a restart (or the queries fail), renaming one a code change
- Dates and times: `Time.zone` is the viewer's in a request (`set_time_zone`), and the app's default outside one. Mongoid queries a Date against a time field as midnight in `Time.zone`, but a Date compared with a time in Ruby, sent in a raw query or aggregation, or `mongoize`d counts as midnight UTC, so turn it into a time first (`date.in_time_zone`). Today is `Time.zone.today`, or `Time.now.utc.to_date` where UTC is meant, never the server's `Date.today` (`Dandelion/DateToday`)
- A check that counts and then writes (tickets left, an option's capacity, a member limit, a discount code's uses, credit) races with another request doing the same, so it runs holding a lock on what's being filled: `RecordLock.hold(record) { ... }`, or `include RecordLock.on_insert(:parent)` for a model whose validations count its parent's records (`lib/record_lock.rb`). "One each" rules need a unique index instead (below)
- Short-lived counters and caches live in Redis (`REDIS_URL`), not Mongo: Rack::Attack's cache (its throttles, blocklists, `RecipientLimit` and `AccountLimit`, read on every request), the WhatsApp webhook dedup and `Location.bounds_for`. Rack::Attack's cache was once a Mongo-backed store, and it used a lot of Atlas bandwidth, so keep it in Redis
- Unique indexes:
  - Back every `validates_uniqueness_of` with a unique index
  - If nil is allowed, filter it with `partialFilterExpression: { field: { $type: '<BSON type>' } }`, never `$exists: true` (Mongoid stores explicit nulls, which would clash). If nil isn't allowed, use a plain unique index with no filter, but only if every document has the field: documents missing it count as nulls and would clash
  - Beside every `$type`-filtered index, keep a plain non-unique index on the same fields (e.g. `slug_1` beside `slug_1_unique`) unless another plain index starts with them: the planner can't use the filtered one for plain `{ field: x }` queries, including the validation's own. Never drop that plain index, and don't add a `$type` condition to the validation instead
  - Random values that can't clash, like UUIDs and other `SecureRandom` tokens (`token`, `ics_key`, `link_token`, `DragonflyJob#uid`), get a unique index but no `validates_uniqueness_of` or `exists?` loop, which would cost a query on every create. Short or derived values (`evm_secret`, `DragonflyJob#signature`) keep the validation
  - Check index use with the slow query log or `$indexStats` (0 ops means unused)

## Tracing

- Every request is traced, but `before_send_transaction` (`config/sentry_config.rb`) saves it to the `traces` collection (`Trace`) and returns nil: Sentry gets only errors and logs, never transactions or profiles. For performance data, query `traces` (e.g. with the MongoDB MCP), not Sentry: `name` (route), `duration_ms`, `http_status`, `release`, `started_at`
- Requests matching no route and `GET /health` aren't saved. Mongo queries become spans via `SentryMongoCommandSubscriber`, and outgoing HTTP requests (Stripe, Google...) `http.client` spans via Sentry's `:http` patch, with secret query values filtered and no trace headers sent
- Spans are zstd-compressed in `spans_zstd`, so Mongo queries can't read them; use `Trace#spans` in Ruby. Atlas Search pipelines and timings are also stored uncompressed in `search_spans`

## Tests

Choose how a test reaches the app by who is on the other end of the request:

- Nobody (permissions, pricing, validations, callbacks): call the models directly
- A program (webhooks, MCP, Zapier, JSON, ICS and CSV, status codes, redirects and headers): Rack (`Rack::Test::Methods`: `get`, `post`, `last_response`, `sign_in_with_rack`)
- Someone forging a request the UI can't make (another account's ids, `protected_attributes`, `$` operators, a route whose control is hidden from them): Rack
- A person (what they see, click and fill in, and what happens next): the browser (Capybara with Cuprite: `visit`, `click_on`, `sign_in`). Submit a form by filling it in, not by posting its params by hand in Rack, which keeps passing when the form's fields change
- A rule about what someone can't do gets both: a browser test that they aren't offered it, and a Rack test that the route refuses it anyway

A test uses one or the other (`Dandelion/TestOneParadigm`): they don't share a session. A program's request in the middle of a person's flow, like Stripe's webhook after a checkout, is the exception, with a disable saying so. Older Rack tests that check what a server-rendered page says can stay; write new ones of those in the browser.

Test files are in a folder per area (`test/events/hosts_test.rb`, `test/bookings/rules_test.rb`...), and a few that fit none are in `test/` itself. You can use the following command structure to test a single file, `$1` being its path in `test/` without `_test.rb` (e.g. `events/hosts`): `foreman run -e .env.test bundle exec ruby -I test test/$1_test.rb`

To run only certain tests in a file, add `--include /pattern/` (`-i`; matches the method name, with spaces as underscores; Minitest 6 renamed it from `-n`, which still works for now) e.g. `foreman run -e .env.test bundle exec ruby -I test test/$1_test.rb --include /youtube_titles/`. To run the test on a line, use Minitest's own command: `foreman run -e .env.test bundle exec minitest test/$1_test.rb:42`. If a test passes alone but fails after the others in its file, `minitest --bisect test/$1_test.rb` finds which earlier test it depends on

Assertions: keep `assert_equal true, x` and `assert_equal false, x` where the value must be exactly that: `assert x` passes on any truthy value and `refute x` on nil

Each test run gets its own database (`dandelion_test_<pid>`, dropped when the run ends) and a free port, set in `config/boot.rb`, so runs can go at the same time, in one checkout or several. To run several files at once, start each in its own process, e.g. `printf '%s\n' accounts/accounts events/events | xargs -P 2 -I{} sh -c 'mkdir -p tmp/$(dirname {}) && foreman run -e .env.test bundle exec ruby -I test test/{}_test.rb > tmp/{}.log 2>&1'`; each browser run starts its own Chrome, so keep to 3 or 4 at once. Test files take minutes, so if your tool can run commands in the background, start test runs there and keep working until they finish. Each run saves its screenshots to `capybara/<pid>/`, kept for an hour after the run ends.

Browser tests don't reach the internet (`test/setup/cdn_cache.rb`), so they pass on any network, including one that throttles the ~27 outside connections each page would open. Requests to jsDelivr and Google Fonts (`CdnCache::CACHED_HOSTS`) are answered from `tmp/cdn_cache` (gitignored), each file downloaded once, by URL, through `HTTPS_PROXY` when it's set, and checked against `frontend/integrity.json`; CI keeps the folder between runs with actions/cache. Maps, Turnstile, Stripe.js, Iframely and the analytics tags' scripts (`CdnCache::BLOCKED_URLS`) are refused at once, so pages must work without them: tests that pay replace `window.Stripe` (`record_stripe_redirect`), and those of places.js fake the Places library. Another outside host is still reached, with a warning: add it to one list or the other. It's Ferrum's request interception, not the driver's `url_blacklist`, which would send every request it doesn't block to the network. A file that comes back wrong from the CDN isn't cached; delete `tmp/cdn_cache` to download everything again. Nor does the app reach outside in tests (`test/setup/outside_services.rb`): Mailgun is refused, email domains aren't looked up, geocoding answers Gamla Stan, and currencies convert at fixed rates (`FixedExchangeRatesInTests`, per 1 USD), so a converted price is the same every run; a test that needs other rates stubs `Money.default_bank.get_rate`.

CI shares the test files between its test jobs, so they take about as long as each other, as the slowest sets how long CI takes: its plan-tests job splits them by how long each took in the last run (`test/test_shares.rb`, from the times the test-times job caches), a new file counting as its number of tests at the average time a test took, so a new test file needs adding nowhere. Each job splits its share between two processes at once the same way (`rake test:parallel`, `TEST_PROCESSES`), each running its files in one process (`rake test:files`). GitHub's Free plan runs 20 jobs at once across the organisation, and a push also starts the lint job, CodeQL and Sentry release, so there are at most 15 test jobs (`TEST_SHARDS` in `.github/workflows/ruby.yml`, `MAX_CI_TEST_GROUPS` in `test/lint_test.rb`) and they all start together. No job can be quicker than its slowest file, so keep test files to a minute or so, splitting a slower one. Dragonfly runs libvips (`lib/dragonfly_vips.rb`), and tests run it for real, as it's in-process and fast: every test job installs it. `without_libvips` fails a test whose block hands libvips a file. In CI a failing test runs up to 3 times before it counts as failed (`TEST_ATTEMPTS` in `test/test_config.rb`), and one that passes on a later attempt gets a Flaky test warning on the run's summary; locally each test runs once. The file itself runs again only if it times out.

Coverage: CI measures, when run with coverage ticked (Run workflow on the Ruby workflow, or `gh workflow run Ruby -f coverage=true`), which lines and branches of the app's Ruby and templates the tests run (SimpleCov, `test/setup/coverage.rb`), and its coverage job puts the totals, the files with the most uncovered lines and untaken branches, and the untaken refusals (a `halt 4xx`, `kick!`, `not_found`, `raise`, `errors.add` or `*_required!`/`*_only!` in a branch no test took, `TestCoverage::REFUSALS`) in the run's summary and the whole report in its `coverage` artifact. To see what a file of tests covers locally, run it with `COVERAGE=1` and open `coverage/index.html`; runs at the same time merge their results there. Lines a test runs aren't necessarily lines it checks, but lines none runs are untested: look there for what's missing tests. Likewise a branch none takes is a condition only tested one way, often a permission check or guard; the branch percentage is lower than the line one, and a list to work through rather than a number to raise. The untaken refusals are the place to start: each is a rule no test has seen refuse.

Routes and tests: a test that's about a route starts with `covers_route 'VERB /path'` (one per route, the path as the controller writes it, e.g. `covers_route 'POST /orders/:id/transfer'`), beside any `covers`. `test/lint_test.rb` reads the routes from `app/app.rb` and `app/controllers` (`lib/route_marks.rb`) and fails on a route no test covers, and on a `covers_route` naming no route. So a new route needs a test that covers it. Each run records which routes each test requests (`test/setup/route_recording.rb`), and a test that passes fails if it never requested a route it marks, so a mark can't sit on a test that calls the model instead, or on a route since renamed. The marks were first written from those recordings (RECORD_ROUTES=1 saves them to `tmp/routes`, or Run workflow on the Ruby workflow with record routes ticked), so some sit on a test that only requested the route on the way: move a mark to a better test when you write one.

GETs don't write: the session cookie is `SameSite=Lax`, so another site's link, or an `<img src="/...">` in rich text on our own pages, makes a viewer's browser send a GET with their session. So every test fails if a GET or HEAD it made wrote to Mongo outside `GetWrites::ALLOWED` (`test/setup/get_writes.rb`), the writes a GET should make (page views, `last_active`, caches filled on read, signing in by link token or code), each with its reason. A Rack middleware marks the thread handling the request and only its commands count, so the test thread's own writes in a browser test aren't blamed on the app; a job the GET queues counts (its insert), but not what the job writes when the test runs it. When it fails, make the route a POST (its links `data-method="post"` or a form; a GET that people have links to, like an email's unsubscribe link, can show a page whose button POSTs, one block for both verbs: `confirm_by_post!`), or, if the write really is one a GET should make, add an entry as narrow as you can (collection, and route, fields or params), with the reason. Never widen an entry to make a test pass. The check can't see a GET that changes only the session (as sign out did): it's a POST too.

Never attempt to run the full test suite. Your default posture should be to run only added/modified tests and any other clearly relevant tests, unless the change is substantial, in which case it may be appropriate to run whole files.

Use `create_event(as: :event1)` when a test needs more than one event.

The how-to videos (`app/assets/videos`) are made by the tour tests (`test/tours`) run with `CREATE_VIDEO=1` and an `OPENAI_API_KEY` for the narration (`VideoNarrationHelpers`), e.g. `CREATE_VIDEO=1 foreman run -e .env.test bundle exec ruby -I test test/tours/how_to_create_an_event_test.rb`. `.github/workflows/videos.yml` makes them again each month and opens a pull request from the `videos` branch.

Keep each test file to one subject, in its area's folder, splitting it when it grows past several hundred lines (e.g. `events/events`, `events/hosts`, `events/listings`): the files a CI process runs share it, so more files cost nothing. Give each file a test class named for its area and subject (`EventHostsTest`): any files may share a CI process, so two classes with the same name would merge. Helpers only one file uses are defined in it; helpers the files on a subject share go in a module in `test/helpers`, named for what it holds (e.g. `BookingsHelpers` in `bookings_helpers.rb`), which each file requires and includes. `test/lint_test.rb` checks how they're shared. Before writing a helper, look in `test/helpers` for one that does the job: `Dandelion/TestSharedHelper` flags tests that sign Stripe webhooks (`deliver_stripe_webhook`), count Mongo commands (`mongo_commands_during`) or find queued jobs by their handler (`queued_jobs`, `run_jobs`, `emails_sent_by_jobs`) themselves. Helpers every test needs are in `TestHelpers` (`test/helpers/test_helpers.rb`), which every test includes; `test/test_config.rb` is only setup: it boots the app, loads `test/setup` (Capybara, the fakes and refusals of outside services, clearing up after runs, route recording, coverage) and says how each test runs.

Straight after a click or submit, assert something on the new page before checking something isn't there, or that check can pass on the old page (`Dandelion/CapybaraHasNoAfterClick`; and check with `assert page.has_no_*`, as `Dandelion/CapybaraRefuteHas` says).

### Tests that can fail

A test is worth what it would catch, and a test that passes with its feature broken is worse than none, as it says the feature works. An audit of this suite found tests like that (fed0f73c8, b01cd4728); these are the ways they went wrong:

- Make sure it can fail: before finishing, break what it checks and see it fail. Break it in memory, not by editing the app, as other sessions share the checkout: `foreman run -e .env.test bundle exec ruby -I test -e "require './test/events/evergreen_test'; Event.prepend(Module.new { def evergreen? = false })" -- --include /made_evergreen/`
- Stub what's outside, never what's under test: Stripe's, PayPal's or Bluesky's API, Faraday and Mailgun, not our own check. The organisation's Stripe webhook tests stubbed `construct_event`, so its signature check never ran. A fake service must also be able to say no: one that only ever answers well never tests the refusals
- Don't hand the code its answer: a test passing in the value that decides its result (`credit: false` in a test that credit is only for the buyer) tests only that value
- Show the allowed case too: a refusal needs the same request succeeding when allowed, or a 403 or redirect from something else (not signed in, a missing record) passes. After a refusal, check nothing changed (the record, the session token, no email sent)
- Check what happened, not that something ran: who an email went to and what it says, not that a job was queued; the record a webhook completed, not the 200
- Check the setup holds: a boost that starts in two hours isn't live, an `Event.new` with no organisation is refused for that reason first, and a stub on a method the code no longer calls (`find_by`, where it calls `find_one_and_update`) does nothing. Assert the precondition, or that the gate or stub was reached
- Watch for checks that can't fail: assertions only inside a loop over what may be empty, or behind `if`, `unless` or `&.`; an absence check before the page or pagelet has loaded; a fake that raises before it records a request the app then rescues
- Never weaken a test to make it pass: not by loosening an expectation, deleting an assertion, adding a stub or `skip`, or widening an allowlist. If the app is wrong, fix the app; if the test was wrong, say why in the commit
- Say what you ran: which tests passed, which failed and which you didn't run, and don't call something verified that wasn't

## Conventions

- Controllers are `Dandelion::App.controller` blocks with `erb` / `partial` / `cp` (`Dandelion/RailsController` checks for Rails habits)
- URLs name organisations, gatherings, events, activities, local groups, private sessions and accounts by slug, never by id: find them with `organisation_from_params`, `event_from_params` (`event_from_params(Event.unscoped)` to include deleted events), `gathering_from_params`, `activity_from_params`, `local_group_from_params`, `private_session_from_params` and `account_from_params`, which 404 when there is none, so need no `|| not_found`, or with `find_by_slug_or_id` (`Dandelion/SlugLookup`). Ids from forms and query strings are fine, and a route for an old URL that named one by id redirects with `redirect_to_slug_url`
- Gathering routes (`/g/:slug/...`): find the gathering with `gathering_from_params` and its records through it (`@gathering.shifts.find(...)`, `Dandelion/GatheringScope`), and say who may use the route (`Dandelion/GatheringPermission`): `membership_required!` (which sets `@membership`), `gathering_admins_only!`, `own_or_gathering_admins_only!(record)` for someone's own shift, teamship or optionship, or `halt 403`
- `cp` caches a partial's HTML in Mongo (`Fragment`, for an hour by default) for every viewer, so a cached partial shows no times in the viewer's zone: event cards show theirs with `local_time_tag`, which the browser rewrites in the viewer's zone (erb_lint's `CachedViewerZone`), and its key has no zone in it (`Dandelion/CacheKeyZone`)
- `cp` caches only in production, and its keys don't change with a deploy, so pages keep serving the previous release's version of the partial until it expires. Usually that's harmless, but it breaks pages when the same change removes something the old HTML needs (a script, library, CSS class or route): e.g. the cached organisations carousel kept calling Slick after Slick was removed. When a change does that, say so, so that after the deploy an admin opens `/fragments/delete/<part of the key>` and presses Delete, which deletes the fragments whose keys contain it (never delete them from the production database yourself)
- Files in lib are auto-loaded by Padrino.load!. No explicit require is necessary.
- Emails go through `Mailer.deliver` (`lib/mail/mailer.rb`): a template in `app/views/emails` (or `content:`, `html:`, `text:`), `to:` accounts (each gets `Account#mail_variables`) or `[email, variables]` pairs, and `stream:`, `via:` an organisation, `attachments:`. It picks the Mailgun domain and sender, sends only in production, and builds the `Mailgun::BatchMessage` that `EmailHelper::RecipientVariables` makes safe and tests record (`recorded_email`). Don't build a Mailgun message yourself (`Dandelion/MailgunDirect`)
- Prefer helpers, models and concerns to `lib`: code only controllers and views call goes in a helper, and code about a model on the model or in a concern (`models/concerns`, as `AppModels.all` takes every file in `models` itself for a model). `lib` is for what fits neither: framework glue and patches, API clients, service objects, and code that models, tasks or boot share with helpers
- `lib/form_builder.rb` defines the `_block` helpers like `text_block`, `wysiwyg_block` etc.
- You can find documentation at app/views/docs/md. Keep it up to date.

## Translation

UI text is in `app/locale/en`, and translated into German, Spanish, French, European Portuguese and Swedish, each in a folder of `app/locale` (`Translation::LOCALES` in `lib/translation.rb` lists the languages).

- Languages: a page is in the signed in account's language (`Account#locale`, on the profile form), or the one picked from the sidebar's language menu (`POST /locale`, kept in the session and on the account), or the first the browser asks for (Accept-Language), or English (`set_locale`). Emails are in each recipient's account language, or the current one: `Mailer.deliver` sends a batch per language, so give a translated subject as a lambda (`subject: -> { I18n.t('...') }`), which it calls in each. `cp` keeps a fragment per language (`Fragment.localized_key`), so clear a fragment with `Fragment.in_every_locale(key)`
- Every key must be in every language: when you add or change an English key, add or change it in every other language's folder too (the file of the same name), following that folder's `README.md` (its style and glossary). `test_translations_complete` in `test/lint_test.rb` fails on a key missing from a language, or whose placeholders, tags or plural forms differ from English
- Dates and times: `to_s(:format)` (`lib/patches/date_formats.rb`) builds them from `dandelion_dates` in `app/locale/*/dates.yml` (ordinal days and 12-hour times in English, neither in the others) and the month and day names from each language's `date` keys

- Files: one per folder of `app/views`, named for it (`app/locale/en/event_feedbacks.yml` for `app/views/event_feedbacks`), and `app/locale/en/root.yml` for the templates directly in `app/views`. A big folder can be split into numbered files (`events_1.yml`, `events_2.yml`), each holding some of its templates' keys, all under `events`. Padrino loads them all
- Keys: the template's path, then a short snake_case name for the text: `event_feedbacks.report.no_feedback` in `event_feedbacks/report.erb`, `events._ticket_type.change` in the partial `events/_ticket_type.erb`, `root.contact.title` in `contact.erb`. Write the full key: `t` has no relative keys. Don't share a key between templates
- Show it with `t('key')`: `<%= t('...') %>` in text, `title="<%= t('...') %>"` in an attribute, `link_to t('...'), path` in Ruby. A key missing from `app/locale` raises outside production, so tests catch a mistyped one
- Keep sentences whole: translators need the whole sentence, as word order differs between languages. A sentence with a link or markup in it is one key ending `_html`, with the HTML in the YAML (`download_html: <a href="/x">Download it</a> to read later`). Values that change go in as `%{name}` (`t('events.show.hosted_by_html', link: link_to(organisation.name, path))`): `t` escapes them unless they're `html_safe`, and marks the result `html_safe`. Only `_html` keys may hold HTML; any other key's text is escaped like any string
- Counts: `one:` and `other:` under the key, and `t('key', count: n)`, rather than `pluralize`
- Outside templates: Ruby that isn't in a view (models, lib, mailers) uses `I18n.t('key')`, keyed by its file (`models.event.sold_out`, `controllers.events.not_found`). Scripts in `app/assets/javascripts` use `t('key')` (`utils.js`), which reads `js.<key>` from `app/locale/en/js.yml`, sent to each page in `window.translations`; a script in a template runs before that file, so it uses `<%== t('...').to_json %>`
- `test_translation_keys_exist` in `test/lint_test.rb` fails on a literal key that `t`, `I18n.t` or a script's `t` uses and `app/locale/en` doesn't have
- Not UI text, so stays as it is: what people wrote (names, descriptions) and other data, and what only staff see: `dadmin` and the design guide (`design.erb`)
- Emails: Mailgun fills `%recipient.x%` per recipient, but text output with `<%= %>` in an email goes through `EmailHelper.untrusted`, which disables every variable but the public ones (`PUBLIC_RECIPIENT_VARIABLES`), so a sign in code arrived as `%recipient.token%` (f991ae3a). Leave such variables as bare text in the template, or put them in an `_html` key (`test_translations_complete` fails on one in any other key). `test/messages/email_templates_test.rb` sends every email in every language and fails on a disabled variable, a tag shown as text or a magic tag left in, so a new email needs a case there
- Quote YAML values that start with a quote, `%`, `@`, `` ` ``, `{`, `[`, `!`, `&`, `*`, `|`, `>` or `-`, contain `: ` or ` #`, or are `yes`, `no`, `true`, `false` or `null`
- erb_lint's `UntranslatedText` (`.erb_linters/untranslated_text.rb`) flags text between tags and in `placeholder`, `title`, `alt`, `aria-label` and `data-confirm` attributes. It can't see text in Ruby (`link_to 'Delete'`, `submit_block button_text: 'Save'`), so read for those too. Only the staff pages are excluded (`.erb_lint.yml`): never add one back
- `script/i18n_verify <templates>` puts each `t(...)` back as its English and compares the template with its last commit (`--base <ref>` for another), ignoring whitespace, quotes and HTML escaping. Run it on each template you change: it should say OK, and where it can't (a plural, or a `link_to` that was an `<a>`), check the page by hand or with its tests

## Docs and tests

What the docs (`app/views/docs/md`) say the app does is checked by tests, through claims (`lib/doc_claims.rb`):

- Mark a rule the docs state with `<!-- claim: some-id -->` straight after it. The claim is the text before the marker, back to the start of its line (after any list bullet or quote marker) or the marker before it, so put untested sentences after the last marker on a line, not between two. Markers come out before the docs render. Mark rules about what happens (a refund, an email, which ticket goes first), not how to click through the UI
- A test that checks a claim starts with `covers 'page/some-id@hash'` (one or more), the hash being of the claim's text. `test/lint_test.rb` fails when a claim has no test, a test covers a claim that's gone, or a claim's text has changed since its tests were checked against it: then read the new text, make sure each test still tests it (or change the test), and update the hash the message gives
- When you add or change what the docs say, mark the rules it states and cover them

## Security reviews

- Every model runs `sanitize_fields` (`models/concerns/core_extensions.rb`) before validation: it strips tags and drops `<` and `>` from `name`, `title` and `subject` (`CoreExtensions::SANITIZED_FIELDS`). So a view or helper that outputs one of these unescaped (e.g. `dropdown_nav`, `ul_nav`, `"#{x.name}".html_safe`, Tribute's mention menu) is not an XSS on its own. Before reporting one, show a write path that skips validation (`set`, `update_one`, `save(validate: false)`) or a field outside that list, and check whether a form can set the field at all (`mass_assigning`, below)
- `mass_assigning` (`app/helpers/helpers.rb`) decides which keys a form can set in two steps:
  - By kind of setter, it's an allowlist: only the model's `form_attributes` (`models/concerns/core_extensions.rb`) get through. These are its own fields, less ids, timestamps, foreign keys and attachment storage fields (`image_uid` etc.), plus what the model lists: `assignable_foreign_keys`, attachments and `remove_<attachment>`, nested attributes (each nested record is filtered the same way with its own model) and `virtual_attributes` (setters that aren't fields, like TicketType's `price_or_range`). Everything else is dropped: every other setter Mongoid or Dragonfly generates, like has_many `<name>_ids=` (which re-parents the given records) or `retained_<attachment>=`, and any `attr_accessor` not in `virtual_attributes`
  - By field, it's still a denylist: a form can set any of the model's own fields unless it's in `protected_attributes`, which raise. So a new field that forms mustn't set (a cache, a flag only admins or code set) needs adding to `protected_attributes`. List only fields there: keys `form_attributes` already leaves out don't need it (a test in `test/events/permissions_test.rb` checks this)
  - A model that lists `permitted_attributes` (Account, EventBoost) uses that list instead of `form_attributes`, so it's an allowlist by field too; Account's includes the `attr_accessor`s `postcode` and `country`
- `<%= %>` escapes by default (Padrino `SafeErubi`); look at `<%==`, `.html_safe` and `raw` for XSS
- Uploads reach libvips (through Dragonfly, `lib/dragonfly_vips.rb`) only once `ImageSignature` has seen JPEG, PNG, GIF, WebP or HEIC bytes, and the plugin refuses any other loader libvips has (SVG, PDF, TIFF...) and blocks its untrusted ones. Anything new that hands a user's file to libvips needs the same check first. We don't use ImageMagick, which needed a policy to deny SVG, MSL, URL fetches and Ghostscript
- Don't rate limit by IP (`Dandelion/IpRateLimit`): serious attacks come through residential proxies, from a new IP each request. Limit by what the attacker can't rotate as cheaply: the account making the request (`AccountLimit.allow?(:kind, current_account)`, `lib/security/account_limit.rb`), or the person or address on the receiving end (`RecipientLimit`). A route that costs us money or work for each request (an AI call, an email) needs one, and so needs someone signed in
- `app/helpers/param_helpers.rb` strips Mongo `$` operators from form params (not from JSON request bodies)

## Build/vendored code

- CKEditor is our own build in `ckeditor/`, on CKEditor 37.1.0: 38 and later show a Powered by CKEditor badge under the GPL. Never edit `app/assets/javascripts/ext/ckeditor.js`: change `ckeditor/src/ckeditor.js` and run `rake ckeditor:build` (needs Node)
- Never edit `bootstrap5.css` (compiled vendor CSS): change Bootstrap's variables in `bootstrap5.scss` and run `rake bootstrap:build` (needs Node)
- jQuery UI is built from just the modules we use, not loaded whole from the CDN: `ext/jquery-ui-autocomplete.min.js` on every page (the header search, messages search and location fields) and `ext/jquery-ui-interactions.min.js` (sortable, draggable, droppable) on the pages that drag things, which load it with `<script ... defer>` after the first. Its theme CSS isn't loaded: the few rules the autocomplete needs are in `app.css`. Never edit the built files: change the modules or the version in `tasks/build.rake` and run `rake jquery_ui:build` (needs Node). A widget not in them (`datepicker`, `dialog`, `tooltip`...) isn't loaded

## Design

The design guide (`/design`, `app/views/design.erb`) shows the colours, type, spacing, components and their classes. Check it before styling anything, and keep it up to date when you change them. The rules it doesn't spell out are below, apart from those with a check (showing and hiding, success and badge classes, colours, spacing), which the linters check:

- Stylesheets are plain CSS. Override Bootstrap in `app.css` (see Build/vendored code for changing its variables). Page-specific styles go in their own file loaded only by those pages (e.g. `docs.css`, `messages.css`)
- Bootstrap 5 with jQuery: `mb-3` between fields (its `data-bs-*` attributes, logical spacing and `form-select` are checked by erb_lint)
- Filter forms above lists and tables use `.form-inline` and `.form-group` (kept in `app.css`) inside `.searchForm`; add `.submitOnChange` to submit when a field changes. Date fields take `.datepicker` or `.datetimepicker`, which `forms.js` wires up
- Tooltips are `data-bs-toggle="tooltip"` and a `title`; `app.js` handles them for the whole page, so content loaded later needs no setup
- Motion: shows where things come from and go, and is otherwise kept out of the way. State changes fade over `--transition-fast`; things that float (dropdown menus, the confirm popover, flash toasts) fade in over `--transition-enter`, moving at most `--space-2xs`; modals keep Bootstrap's slide; chevrons on things that open in place turn. Nothing bounces or reveals on scroll; what transitions may animate, their durations and looping are checked by Stylelint
- Avatars: `partial :'accounts/square', locals: { account:, size: :xs }` (`:xs` to `:2xl`, default `:sm`, or `:fill`). For a bare `<img>` of an account, use `class="avatar avatar-sm"` rather than a width

## Dependencies

Cooldown: never use a gem or JS package version released less than 7 days ago. This guards against supply-chain attacks on freshly published versions. If a version that was just released can't be found, that's why: wait until it's a week old rather than removing or shortening the cooldown.

Each night `.github/workflows/package-updates.yml` runs `script/update_packages.rb`, which updates the gems, frontend packages, the linters' and MCP servers' npm packages, and actions `/stats/packages` lists to their newest releases out of the cooldown, and opens (or refreshes) a pull request from the `package-updates` branch. To keep a package on a major version, add it to `HOLD` in the script (or give a gem a constraint in the Gemfile).

- Gems: the Gemfile's source has `cooldown: 7`, so Bundler enforces it
- GitHub Actions are pinned to a commit of a release at least 7 days old, with the release as a comment (zizmor's `unpinned-uses`), but for ruby/setup-ruby when the Gemfile's Ruby is newer than that release knows: then it's the first release that knows it. zizmor's, actionlint's and ShellCheck's own versions are in `script/lint`, and uv's in `.github/workflows/ruby.yml` and `script/agent-env/install.sh`
- `rake bootstrap:build` runs `npm install` with `--before` set to 7 days ago
- The one deliberate exception: the daily Codex review installs `@openai/codex@latest`, so a new `CODEX_MODEL` (`.github/models.env`) works as soon as a CLI supporting it is out. Don't report it as a cooldown bug or change it to `--before` (the opencode review does use `--before`)
- `mcp/package.json` is the MCP servers `.mcp.json` runs locally (MCP servers), installed from its `package-lock.json` like the linters below
- The root `package.json` is only linters (Linting): ESLint, Stylelint, the PostCSS parser Stylelint reads templates with, and Herb's linter. It installs from `package-lock.json` (`npm ci`): when adding or bumping one, run `npm install --before=<the date a week ago>` so its own dependencies are a week old too
- The nightly updates bump the exact pins in both `package.json` files, their `overrides` included, then run `npm update --before=<a week ago> --ignore-scripts`, which moves the packages' own dependencies in the lockfiles within their ranges, as `bundle lock --update` does for gems'
- `ckeditor/` installs from its `yarn.lock`. Yarn 1 has no cooldown, so when refreshing the lockfile (`yarn upgrade`), check the new versions' release dates (`npm view <package> time`) and pin back any that are under a week old
- The packages the app loads from jsDelivr have their versions in `frontend/package.json`, and only there: nothing installs them, `config/frontend_dependencies.rb` reads them. `FRONTEND_DEPENDENCIES` there lists the packages every page loads and their files; a page that needs one of its own loads it with `cdn_tag`. Like gems, they're bumped by hand (`/stats/packages` lists what's outdated, for both), and GitHub's security alerts read the same file. When adding or bumping a package, or a version in a rake task, pick a version at least 7 days old (`rake frontend:integrity` refuses a newer one)
- iframe-resizer stays on 4 (4.4.5 is MIT): 5 and later are GPL-3.0, or a paid licence. The embed code in `app/views/docs/md/events.md` loads its parent script at the same version
- CDN files load with `cdn_tag` (`CdnTags`), whose `integrity` attribute makes the browser refuse a file that's changed since we chose it. After adding or bumping one (CI's lint job fails until you do), run `rake frontend:integrity`, which hashes each CDN file that has no hash yet into `frontend/integrity.json` and drops those nothing loads any more. It keeps the hashes it has rather than trusting the CDN again, and refuses to hash a version of an npm package released less than 7 days ago (the cooldown), as a hash pins whatever the version is. Load a file the package ships: jsDelivr minifies a `.min` file a package lacks on the fly, and the task refuses one, as that output can change

Before adding a gem or a frontend package, check whether one we already have does the job: `Gemfile`, `frontend/package.json`.

## Cloud agents (Claude Code on the web)

What differs in a cloud agent's environment.

Shared setup lives in `script/agent-env/`: `system-deps.sh` (apt packages, Chromium, MongoDB), `ruby.sh` (the Gemfile's Ruby, for images without it), `node.sh` (the Node in `.nvmrc`, which CI's setup-node also reads, for images without its major; installed at a prefix of its own rather than over the image's Node), `browser-path.sh` (prints the Chromium for `BROWSER_PATH`), `install.sh` (bundle install, npm ci for the linters and uv for zizmor, actionlint and ShellCheck, which only warn if they fail, `.env` files, the pre-commit hook), `start-services.sh` (starts MongoDB) and `start-web.sh` (starts Puma in the background, logging to `log/web.log`, for environments with no terminal to keep it in). A tool's own setup only calls these, plus anything that applies to that tool alone (Claude Code's proxy CA and `CLAUDE_ENV_FILE`).

- Claude Code on the web: a `SessionStart` hook in `.claude/settings.json` runs `.claude/remote-setup.sh`
- The web process: Claude Code on the web starts it on boot, in the background (`script/agent-env/start-web.sh`) with logs in `log/web.log`. Puma takes about 20 seconds to boot, so if port 3000 isn't answering yet, check the log or wait rather than starting a second copy
- MCP servers: Claude Code on the web fills `.mcp.json`'s `${VAR}`s from the cloud environment's variables.
- Browsing the app with Playwright (Claude Code on the web): Chromium ignores `HTTPS_PROXY`, so pass it or CDN assets (jQuery etc.) won't load and nothing works: `chromium.launch({ executablePath: process.env.BROWSER_PATH, args: ['--proxy-server=' + process.env.HTTPS_PROXY] })`. Don't use Playwright's `proxy` option: it sends localhost through the proxy too, which rejects it. The setup script trusts the proxy's CA in Chromium's NSS store (`~/.pki/nssdb`); never ignore certificate errors instead. Cuprite gets the proxy from `test/setup/capybara.rb`
