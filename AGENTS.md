# Dandelion

Dandelion (canonical install https://dandelion.events) is a Ruby/Mongo app based on the Padrino framework, which is in turn based on Sinatra. (It is NOT a Rails app.)

The ORM is Mongoid, not ActiveRecord.

Code map: controllers in `app/controllers`, views in `app/views`, CSS/JS in `app/assets`; models in `models`, with shared model code in `models/concerns`; view helpers in `app/helpers`; other library code in `lib` (form builder, payments, mail, auth); boot and config in `config`, with every AI model we use, the app's and the workflows', in `config/models.yml`; rake tasks in `tasks`; tests in `test`. Background jobs use delayed_job (`handle_asynchronously` or `.delay`), run by the `worker` process in `Procfile`.

This file is what every agent needs on every task. The detail behind some sections is in `docs/agents/`, and each section says when to read it.

## Crucial restrictions

The rules that must never be broken, whatever the task. Each gives its reason, or names the section that does:

- Never attempt to access ENV vars on Render, including with the Render MCP: they're production's keys, which give access to sensitive data and to services we pay for by use (Stripe, Mailgun, OpenAI...)
- Never attempt to write to the production database, including with the MongoDB MCP's write tools (MCP servers)
- Never skip the pre-commit hook with `--no-verify` (Linting)
- Never stage or commit another session's changes: no `git add -A` or `git commit -a` (Committing)
- Never attempt to run the full test suite (Tests)
- Never edit built or vendored files: `ext/ckeditor.js`, `bootstrap5.css`, the jQuery UI builds (Build/vendored code)
- Never use a gem or JS package version released less than 7 days ago (Dependencies)

## When you add…

Checklists for the most common changes. Each step's section says more.

**A field on a model**
- A constant default goes in `default:` on the `field` (Mongo)
- A field forms mustn't set (a cache, a flag only admins or code set) goes in `protected_attributes` (Security reviews)
- Its label in `mongoid.attributes.<model>.<field>` (`mongoid.yml`) and any hint in `hints.<model>.<field>` (`hints.yml`), in every language (Translation)
- A uniqueness validation needs a unique index, created in the database (Mongo)

**A route**
- A test that starts `covers_route 'VERB /path'` (Tests)
- A GET mustn't write to Mongo; make it a POST (Tests: GETs don't write)
- Find records by slug with the `*_from_params` helpers (Conventions); gathering routes say who may use them (Conventions)
- A check that counts then writes holds a lock (Mongo)

**UI text**
- `t('.key')` in templates, `I18n.t('full.key')` in Ruby, `t('key')` in scripts, and the key's text in every language (Translation)
- Run `script/i18n_verify <templates>` on templates whose text you moved to keys

**An email**
- Send it with `Mailer.deliver` and a template in `app/views/emails`, with a translated subject as a lambda (Conventions, Translation)
- Add a case to `test/messages/email_templates_test.rb`

**A gem or package**
- Check `Gemfile` and `frontend/package.json` for one that already does the job, then pick a version at least 7 days old (Dependencies)

**Something the docs describe**
- Update `app/views/docs/md`, mark the rules it states as claims and cover them with tests (Docs and tests)

## Many agents

Dandelion is built with many coding agents (Claude Code, Codex, opencode and others), on our own machines and in the cloud, and often several at once in the same checkout. Any of them can work on it equally well, with nothing that only works for one:

- Instructions: this file is the instructions for every agent. Write what an agent needs to know here (or in `docs/agents/`, pointed to from here), not in a tool's own file (`CLAUDE.md`, `.github/copilot-instructions.md`...), which other agents wouldn't read
- Memories: don't save what you learn to a tool's own memory, which only that tool reads, on one machine. If it's worth remembering, add it here
- Rules: a rule that code can check gets a check (Linting), not just a line here, so it holds whichever agent wrote the code. The checks run in the pre-commit hook and CI, not in one tool's hooks or settings
- Setup: `script/agent-env/` installs and starts everything for any environment, and each tool's own config only calls it (Cloud agents)
- Automation: workflows in `.github/workflows` run Claude, Codex and opencode on daily bug reviews, and Claude on new issues and on drafting replies to users' emails. Read `.github/workflows/README.md` before changing one, its prompt (`.github/prompts`) or its models (`config/models.yml`). This repo's workflow logs are public, so keep emails and query results out of anything its workflows print

## Committing

Commit only the changes you made: other sessions may be editing the same checkout, so stage your files by name rather than with `git add -A` or `git commit -a`.

To find a pushed commit's CI runs, give `gh run list --commit` the full SHA (`gh run list --commit "$(git rev-parse HEAD)"`). A short SHA lists nothing rather than failing, so a script waiting on it waits forever.

## Linting

`script/lint` runs our linters, each on the files of its kind: RuboCop, with our own cops (`.rubocop/dandelion/`), also on the Ruby in templates through erb_lint; erb_lint (`.erb_linters/`); ESLint (`eslint.config.mjs`) and Stylelint (`stylelint.config.mjs`), also on the scripts and styles in templates; Herb (`.herb.yml`); zizmor and actionlint (`.github/actionlint.yaml`) on `.github`; ShellCheck; and `test/lint_test.rb`, which tests our checks and the rules no linter covers. CI's lint job runs it, so it is the one place their commands and flags are set. Run it on the files you add or change, and fix what it reports; each rule's message says what to do instead:

```bash
script/lint <files>
```

- `--all` runs every linter, `--only <linter>` just one; a linter's config among the files runs that linter on everything. Run `npm ci` first if `node_modules` is missing, and install uv (https://docs.astral.sh/uv/) if `uvx` is
- The pre-commit hook (`.githooks/pre-commit`) runs `script/lint --staged`, on the staged version of each file, so another session's unstaged edits don't count. It runs `test/lint_test.rb` (about 10 seconds) on every commit, as its checks (every translation key in every language, `app/locale` mirroring `app/views`, routes and docs claims covered by tests, the design guide matching the site...) read nearly every file; it reads the whole checkout, so it runs in a copy of the index. The hook runs once `core.hooksPath` is `.githooks` (`script/agent-env/install.sh` sets it; otherwise `git config core.hooksPath .githooks`). If it fails, fix the offenses and commit again. Never skip it with `--no-verify`
- Sizes have limits, so that what's been split up doesn't grow back: methods in `.rubocop.yml` (`Metrics`), scripts in `eslint.config.mjs` (`max-lines`) and other files in `FILE_LIMITS` in `test/lint_test.rb`. Comments and blank lines don't count. Over one, split it into named steps, or into files by what each part does; never raise a limit to fit, and disable one only where splitting would make the code harder to follow
- Disable a check only where its rule genuinely doesn't apply, and say why (`test_every_disable_says_why`): `# rubocop:disable Dandelion/... -- reason`, `<%# erb_lint:disable DesignClasses: reason %>`, `// eslint-disable-next-line <rule> -- reason`, `/* stylelint-disable-line <rule> -- reason */` (or `<%# stylelint-disable-next-line <rule> -- reason %>` in a template), `# zizmor: ignore[<audit>] -- reason`, `# shellcheck disable=SC2086 # reason`, and for Herb the reason in an ERB comment on the line above. actionlint has no disable comments: add an `ignore` pattern to its config, saying why
- Scripts in templates share the page's globals, so a library or a function another file or template defines needs adding to `libraries` or `shared` in `eslint.config.mjs`
- A rule that code can check gets a check: a cop, linter or config rule, or a test in `test/lint_test.rb`, with cases there (each cop's `@example`, good and bad, is tested as it stands). It doesn't boot the app: `bundle exec ruby -I test test/lint_test.rb`

## Running the app

- The app needs libvips (`brew install vips`, or `libvips-tools` on Debian and Ubuntu), which draws and processes every image
- Seed the database with `foreman run bundle exec rake db:seed`
- Start the web process (Puma on port 3000) with `foreman start -e .env web` if it is not already running. In a cloud environment it starts on boot (Cloud agents)
- Log in with `SEED_ACCOUNT_EMAIL` and `SEED_ACCOUNT_PASSWORD` in `.env`

## MCP servers

- Defined once in `.mcp.json` and copied into each other tool's format by `rake mcp:sync`
- Local (stdio) servers run through `script/mcp-server`, never `npx -y`, so they're pinned and don't see other credentials
- The MongoDB MCP has read-only access to production, but the server lists write tools (`insert-many`, `update-many`, `delete-many`, `drop-*`, `atlas-create-*`): never call them

How the copies, pinning and scrubbing work, and how to add a server: `docs/agents/CLOUD.md`.

## Mongo

- `Mongoid.raise_not_found_error = false` (`boot.rb`), so `Model.find(id)` returns `nil` for invalid ids
- Nil booleans are converted to false by `after_initialize` and `before_validation :convert_nil_booleans_to_false`
- Defaults (`Dandelion/CallbackDefault`): give a field a constant default with `default:` on its `field`. Use a `before_validation` callback (`self.worth = 1 unless worth`) only when a form can blank the field (a blank Integer or Float casts to nil), with a disable saying so, or when the default depends on other fields (`self.currency ||= default_currency`). `default:` doesn't stop code setting nil, so a field that's `inc`'d or summed must never be set to nil
- Indexes are created directly in the database, not defined in model files (`Dandelion/MongoidIndex`)
- `Event.hinted(index_name)` makes MongoDB skip query planning, for queries it can't cache a plan for (e.g. `events_including_cohosted.hinted(Event::HOSTS_INDEX)`, ~300 ms to plan). Hint only at call sites that need it, as it overrides more selective indexes. Index existence is checked once per process: dropping a hinted index needs a restart, renaming one a code change
- Dates and times: `Time.zone` is the viewer's in a request (`set_time_zone`), and the app's default outside one. Mongoid queries a Date against a time field as midnight in `Time.zone`, but a Date compared with a time in Ruby, sent in a raw query or aggregation, or `mongoize`d counts as midnight UTC, so turn it into a time first (`date.in_time_zone`). Today is `Time.zone.today`, or `Time.now.utc.to_date` where UTC is meant, never `Date.today` (`Dandelion/DateToday`)
- A check that counts and then writes (tickets left, an option's capacity, a member limit, a discount code's uses, credit) races with another request doing the same, so it runs holding a lock on what's being filled: `RecordLock.hold(record) { ... }`, or `include RecordLock.on_insert(:parent)` for a model whose validations count its parent's records (`lib/record_lock.rb`). "One each" rules need a unique index instead
- Short-lived counters and caches live in Redis (`REDIS_URL`), not Mongo, in a store from `RedisCache.store(namespace)` (`Dandelion/RedisStore`): Rack::Attack's cache (its throttles, blocklists, `RecipientLimit` and `SiteLimit`), the WhatsApp webhook dedup, `Location.bounds_for` and the embeddings of searches (`Searchable.query_embedding`). A Mongo-backed Rack::Attack cache once used a lot of Atlas bandwidth
- Unique indexes:
  - Back every `validates_uniqueness_of` with a unique index
  - If nil is allowed, filter it with `partialFilterExpression: { field: { $type: '<BSON type>' } }`, never `$exists: true` (Mongoid stores explicit nulls, which would clash). If nil isn't allowed, use a plain unique index, but only if every document has the field: documents missing it count as nulls and would clash
  - Beside every `$type`-filtered index, keep a plain non-unique index on the same fields (e.g. `slug_1` beside `slug_1_unique`) unless another plain index starts with them: the planner can't use the filtered one for plain `{ field: x }` queries, including the validation's own. Never drop that plain index, and don't add a `$type` condition to the validation instead
  - Random values that can't clash (UUIDs and other `SecureRandom` tokens: `token`, `ics_key`, `link_token`, `DragonflyJob#uid`) get a unique index but no `validates_uniqueness_of` or `exists?` loop, which would cost a query on every create. Short or derived values (`evm_secret`, `DragonflyJob#signature`) keep the validation
  - Check index use with the slow query log or `$indexStats` (0 ops means unused)

## Tracing

For performance data, query the `traces` collection (`Trace`, e.g. with the MongoDB MCP), not Sentry: every request is saved there, and Sentry gets only errors and logs. Fields, spans and what isn't saved: `docs/agents/TRACING.md`.

## Tests

Read `docs/agents/TESTS.md` when a run behaves oddly, a browser test reaches outside, or you change CI, coverage or the test setup.

### Choosing Rack or the browser

Choose by who is on the other end of the request:

- Nobody (permissions, pricing, validations, callbacks): call the models directly
- A program (webhooks, MCP, Zapier, JSON, ICS and CSV, status codes, redirects and headers): Rack (`Rack::Test::Methods`: `get`, `post`, `last_response`, `sign_in_with_rack`)
- Someone forging a request the UI can't make (another account's ids, `protected_attributes`, `$` operators, a route whose control is hidden from them): Rack
- A person (what they see, click and fill in, and what happens next): the browser (Capybara with Cuprite: `visit`, `click_on`, `sign_in`). Submit a form by filling it in, not by posting its params in Rack, which keeps passing when the form's fields change
- A rule about what someone can't do gets both: a browser test that they aren't offered it, and a Rack test that the route refuses it anyway

A test uses one or the other (`Dandelion/TestOneParadigm`): they don't share a session. A program's request in the middle of a person's flow, like Stripe's webhook after a checkout, is the exception, with a disable saying so. Older Rack tests that check what a server-rendered page says can stay; write new ones in the browser.

### Running tests

Never run the full test suite. Run the tests you added or changed and any others clearly relevant; for a substantial change, whole files.

```bash
foreman run -e .env.test bundle exec ruby -I test test/events/hosts_test.rb
foreman run -e .env.test bundle exec ruby -I test test/events/hosts_test.rb --include /youtube_titles/
foreman run -e .env.test bundle exec minitest test/events/hosts_test.rb:42
```

- `--include` (`-i`) matches the method name, with spaces as underscores
- If a test passes alone but fails after the others in its file, `minitest --bisect test/<file>_test.rb` finds which earlier test it depends on
- Each run gets its own database and port, so runs can go at the same time (3 or 4 browser runs at most). Test files take minutes: run them in the background if your tool can
- Tests reach nothing outside: CDN files come from a cache, Maps, Stripe.js and the like are refused, Mailgun is refused and currencies convert at fixed rates. Pages must work without the refused scripts

### Writing tests

- Test files are in a folder per area (`test/events/hosts_test.rb`, `test/bookings/rules_test.rb`...), a few that fit none in `test/` itself. Keep each to one subject, splitting it past several hundred lines or about a minute's run, with a class named for its area and subject (`EventHostsTest`), as two classes with the same name in one CI process would merge
- Helpers only one file uses are defined in it; helpers the files on a subject share go in a module in `test/helpers` named for what it holds (`BookingsHelpers` in `bookings_helpers.rb`), which each file requires and includes; `test/lint_test.rb` checks how they're shared. Helpers every test needs are in `TestHelpers` (`test/helpers/test_helpers.rb`), which every test includes; `test/test_config.rb` is only setup: it boots the app, loads `test/setup` (Capybara, the fakes and refusals of outside services, clearing up after runs, route recording, coverage) and says how each test runs. Before writing a helper, look in `test/helpers`: `Dandelion/TestSharedHelper` flags tests that sign Stripe webhooks (`deliver_stripe_webhook`), count Mongo commands (`mongo_commands_during`) or find queued jobs (`queued_jobs`, `run_jobs`, `emails_sent_by_jobs`) themselves
- Use `create_event(as: :event1)` when a test needs more than one event
- Keep `assert_equal true, x` and `assert_equal false, x` where the value must be exactly that: `assert x` passes on any truthy value and `refute x` on nil
- Straight after a click or submit, assert something on the new page before checking something isn't there, or that check can pass on the old page (`Dandelion/CapybaraHasNoAfterClick`), and check with `assert page.has_no_*` (`Dandelion/CapybaraRefuteHas`)

### Routes and tests

A test that's about a route starts with `covers_route 'VERB /path'` (one per route, the path as the controller writes it, e.g. `covers_route 'POST /orders/:id/transfer'`), beside any `covers`. `test/lint_test.rb` fails on a route no test covers and on a `covers_route` naming no route, so a new route needs a test that covers it. A passing test fails if it never requested a route it marks.

### GETs don't write

The session cookie is `SameSite=Lax`, so another site's link, or an `<img src="/...">` in rich text on our own pages, makes a viewer's browser send a GET with their session. So every test fails if a GET or HEAD it made wrote to Mongo outside `GetWrites::ALLOWED` (`test/setup/get_writes.rb`), the writes a GET should make (page views, `last_active`, caches filled on read, signing in by link token or code), each with its reason.

When it fails, make the route a POST (its links `data-method="post"` or a form; a GET that people have links to, like an email's unsubscribe link, can show a page whose button POSTs, one block for both verbs: `confirm_by_post!`), or, if the write really is one a GET should make, add an entry as narrow as you can (collection, and route, fields or params), with the reason. Never widen an entry to make a test pass. A GET that changes only the session is a POST too.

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
- Link to an event or organisation with `event.path` and `organisation.path` (`"#{event.path}/edit"`), and `event.url` and `organisation.url` for the full URL in emails and feeds, never by hand (`Dandelion/HandBuiltPath`); activities, local groups and private sessions have `path` too
- Gathering routes (`/g/:slug/...`): find the gathering with `gathering_from_params` and its records through it (`@gathering.shifts.find(...)`, `Dandelion/GatheringScope`), and say who may use the route (`Dandelion/GatheringPermission`): `membership_required!` (which sets `@membership`), `gathering_admins_only!`, `own_or_gathering_admins_only!(record)` for someone's own shift, teamship or optionship, or `halt 403`
- `cp` caches a partial's HTML in Mongo (`Fragment`, for an hour by default) for every viewer, so a cached partial shows no times in the viewer's zone: event cards use `local_time_tag`, which the browser rewrites in the viewer's zone (erb_lint's `CachedViewerZone`), and its key has no zone in it (`Dandelion/CacheKeyZone`)
- `cp` caches everywhere but development, tests included: a test that changes what a cached partial shows after it's been rendered (the notifications dropdown, a minute) must expire its fragment first, as time passing would. Its keys don't change with a deploy, so pages keep serving the previous release's partial until it expires. That breaks pages when a change removes something the old HTML needs (a script, library, CSS class or route). When a change does that, say so, so that after the deploy an admin opens `/fragments/delete/<part of the key>` and presses Delete, which deletes the fragments whose keys contain it (never delete them from the production database yourself)
- Files in `lib` are auto-loaded by `Padrino.load!`; no require is needed
- Emails go through `Mailer.deliver` (`lib/mail/mailer.rb`): a template in `app/views/emails` (or `content:`, `html:`, `text:`), `to:` accounts (each gets `Account#mail_variables`) or `[email, variables]` pairs, and `stream:`, `via:` an organisation, `attachments:`. It picks the Mailgun domain and sender, sends only in production, and builds the `Mailgun::BatchMessage` that `EmailHelper::RecipientVariables` makes safe and tests record (`recorded_email`). Don't build a Mailgun message yourself (`Dandelion/MailgunDirect`)
- Templates don't build queries (`Dandelion/ViewQuery`: `and`, `pluck`, `aggregate`, `only`...): put a query in a model method or class method, which runs on whatever criteria it's called on (`@event.attendees.gender_counts`), or a helper, and call that. Sorting what a template is given with `order('name asc')`, paging it with `paginate` and `find_by(account: current_account)` are fine
- Prefer helpers, models and concerns to `lib`: code only controllers and views call goes in a helper, and code about a model on the model or in a concern (`models/concerns`, as `AppModels.all` takes every file in `models` itself for a model). `lib` is for framework glue and patches, API clients, service objects, and code that models, tasks or boot share with helpers
- `lib/form_builder.rb` defines the `_block` helpers like `text_block`, `wysiwyg_block` etc.
- User documentation is in `app/views/docs/md`. Keep it up to date

## Translation

UI text is in `app/locale`, each key with its English and its German, Spanish, French, European Portuguese and Swedish together (`Translation::LOCALES` in `lib/translation.rb`). Read `docs/agents/TRANSLATION.md` when you work on how languages are picked, emails, validation messages, form labels and hints, a library's own text, or the untranslated-text checks.

- A key holds its text by language, in the order `en`, `de`, `es`, `fr`, `pt-PT`, `sv`, and a plural's `one:` and `other:` go under each language. `LocaleFiles` (`lib/locale_files.rb`) turns that into I18n's own layout, with the language at the top:

  ```yaml
  events:
    _nav:
      view_event:
        en: View event
        de: Veranstaltung ansehen
  ```

- Every key must be in every language: when you add or change its English, add or change the others beside it, following each language's style and glossary in `docs/agents/translation/<locale>.md`. `test_translations_complete` fails on a missing one, or one whose placeholders, tags or plural forms differ from English
- Files: `app/locale` mirrors `app/views`, a file per template holding just its keys (`app/locale/events/_nav.yml` for `events/_nav.erb`), so moving, renaming or deleting a template does the same to its file (`test_locale_files_mirror_views`). Keys that aren't a template's go in one file per namespace (`models.yml`, `controllers.yml`, `helpers.yml`, `js.yml`, `common.yml`...)
- Keys: the template's path, then a short snake_case name (`events._ticket_type.change`). A template writes its own keys relatively, `t('.change')`; another template's key, and any key in Ruby, is written in full. Don't share a key between templates, but for the short labels in `common.yml` (`t('common.search')`)
- Show it with `t('key')`: `<%= t('...') %>` in text, `title="<%= t('...') %>"` in an attribute, `link_to t('...'), path` in Ruby. Outside templates, Ruby uses `I18n.t('key')`, keyed by its file (`models.event.sold_out`); scripts in `app/assets/javascripts` use `t('key')`, which reads `js.<key>` from `js.yml`; a script in a template uses `<%== t('...').to_json %>`
- Keep sentences whole, as word order differs between languages. A sentence with a link or markup in it is one key ending `_html`, with the HTML in the YAML. Values that change go in as `%{name}` (`t('events.show.hosted_by_html', link: link_to(...))`): `t` escapes them unless they're `html_safe`. Only `_html` keys may hold HTML
- Counts: `one:` and `other:` under each language, and `t('key', count: n)`, rather than `pluralize`
- Validation messages: `errors.add(:field, :name)`, with a message in `errors.yml`; use an existing one that says what you mean before adding a key (`test_validation_messages_shared`)
- Dates: `to_s(:format)` or `I18n.l(time, format: '...')`, never `strftime` with month or day names, which are always English
- Emails: give a translated subject as a lambda (`subject: -> { I18n.t('...') }`). Leave `%recipient.x%` variables as bare text in the template or in an `_html` key, as `<%= %>` disables them
- Not UI text, so stays as it is: what people wrote (names, descriptions) and other data, and what only staff see: `dadmin` and the design guide (`design.erb`)
- Quote YAML values that start with a quote, `%`, `@`, `` ` ``, `{`, `[`, `!`, `&`, `*`, `|`, `>` or `-`, contain `: ` or ` #`, or are `yes`, `no`, `true`, `false` or `null`
- `script/i18n_verify <templates>` puts each `t(...)` back as its English and compares the template with its last commit (`--base <ref>` for another). Run it on each template you change: it should say OK, and where it can't (a plural, or a `link_to` that was an `<a>`), check the page by hand or with its tests

## Docs and tests

What the docs (`app/views/docs/md`) say the app does is checked by tests, through claims (`lib/doc_claims.rb`):

- Mark a rule the docs state with `<!-- claim: some-id -->` straight after it. The claim is the text before the marker, back to the start of its line (after any list bullet or quote marker) or the marker before it, so put untested sentences after the last marker on a line, not between two. Markers come out before the docs render. Mark rules about what happens (a refund, an email, which ticket goes first), not how to click through the UI
- A test that checks a claim starts with `covers 'page/some-id@hash'` (one or more), the hash being of the claim's text. `test/lint_test.rb` fails when a claim has no test, a test covers a claim that's gone, or a claim's text has changed: then read the new text, make sure each test still tests it (or change the test), and update the hash the message gives
- When you add or change what the docs say, mark the rules it states and cover them

## Security reviews

Read `docs/agents/SECURITY.md` before reporting a vulnerability, and when you change what forms can set, what reaches libvips, or a rate limit. In short:

- `name`, `title` and `subject` are stripped of tags before validation (`sanitize_fields`), so outputting one unescaped isn't an XSS on its own without a write path that skips validation
- Forms set only a model's `form_attributes` (or `permitted_attributes`), less its `protected_attributes`. A new field forms mustn't set goes in `protected_attributes`
- `<%= %>` escapes; look at `<%==`, `.html_safe` and `raw` for XSS. Templates show rich text with `rich_text(html)`, not Sanitize (`Dandelion/RichText`). Form params have `$` operators stripped; JSON bodies don't
- A user's file reaches libvips only after `ImageSignature` has seen image bytes; anything new that hands one to libvips needs the same check
- Never rate limit by IP or by account (`Dandelion/IpRateLimit`): cap costly routes for everyone at once (`SiteLimit`), and emails by the receiving address (`RecipientLimit`)

## Build/vendored code

- CKEditor is our own build in `ckeditor/`, on CKEditor 37.1.0: 38 and later show a Powered by CKEditor badge under the GPL. Never edit `app/assets/javascripts/ext/ckeditor.js`: change `ckeditor/src/ckeditor.js` and run `rake ckeditor:build` (needs Node)
- Never edit `bootstrap5.css` (compiled vendor CSS): change Bootstrap's variables in `bootstrap5.scss` and run `rake bootstrap:build` (needs Node)
- jQuery UI is built from just the modules we use: `ext/jquery-ui-autocomplete.min.js` on every page and `ext/jquery-ui-interactions.min.js` (sortable, draggable, droppable) on the pages that drag things, loaded with `<script ... defer>` after the first. Its theme CSS isn't loaded: the few rules the autocomplete needs are in `app.css`. Never edit the built files: change the modules or the version in `tasks/build.rake` and run `rake jquery_ui:build` (needs Node). A widget not in them (`datepicker`, `dialog`, `tooltip`...) isn't loaded

## Design

The design guide (`/design`, `app/views/design.erb`) shows the colours, type, spacing, components and their classes. Check it before styling anything, and keep it up to date when you change them: `test_design_guide_matches_the_site` fails when it names a class, token or template that's gone, says a colour is unused that isn't, or leaves out a token of ours. The linters check showing and hiding, success and badge classes, secondary text, h6, tabs, colours and spacing; the rest:

- Stylesheets are plain CSS. Override Bootstrap in `app.css` (see Build/vendored code for changing its variables). Page-specific styles go in their own file loaded only by those pages (e.g. `docs.css`, `messages.css`)
- Bootstrap 5 with jQuery: `mb-3` between fields
- Filter forms above lists and tables use `.form-inline` and `.form-group` inside `.searchForm`; add `.submitOnChange` to submit when a field changes. Date fields take `.datepicker` or `.datetimepicker`, which `forms.js` wires up
- A card's header is a plain `.card-header` by default. Adding `text-bg-primary` is only for booking and paying (choosing tickets, your details, payment, the waitlist, and the confirmation or orders that result), in the templates `DesignClasses` lists, and `text-bg-danger` for a failure in that flow
- Tooltips are `data-bs-toggle="tooltip"` and a `title`; `app.js` handles them for the whole page, so content loaded later needs no setup
- Motion shows where things come from and go, and is otherwise kept out of the way. State changes fade over `--transition-fast`; things that float (dropdown menus, the confirm popover, flash toasts) fade in over `--transition-enter`, moving at most `--space-2xs`; modals keep Bootstrap's slide; chevrons on things that open in place turn. Nothing bounces or reveals on scroll
- Avatars: `partial :'accounts/square', locals: { account:, size: :xs }` (`:xs` to `:2xl`, default `:sm`, or `:fill`). For a bare `<img>` of an account, use `class="avatar avatar-sm"` rather than a width

## Dependencies

Cooldown: never use a gem or JS package version released less than 7 days ago. This guards against supply-chain attacks on freshly published versions. If a version that was just released can't be found, that's why: wait until it's a week old rather than removing or shortening the cooldown.

Read `docs/agents/DEPENDENCIES.md` before adding or bumping a gem, an npm package, a CDN file or a GitHub Action. In short:

- Before adding a gem or a frontend package, check whether one we already have does the job: `Gemfile`, `frontend/package.json`
- Gems: Bundler enforces the cooldown (`cooldown: 7`). npm: install with `--before=<the date a week ago>`. Yarn (`ckeditor/`) has no cooldown: check release dates yourself
- Packages loaded from jsDelivr have their versions in `frontend/package.json` only, and load with `cdn_tag`. After adding or bumping one, run `rake frontend:integrity`
- A nightly workflow opens a pull request updating everything to the newest releases out of the cooldown, which merges itself once CI passes while the repository variable `PACKAGE_UPDATES_AUTO_MERGE` is `true`; to keep a package on a major version, add it to `HOLD` in `script/update_packages.rb`
- CKEditor stays on 37 and iframe-resizer on 4, for their licences
- The daily Codex review installs `@openai/codex@latest` on purpose: don't report it as a cooldown bug

## Cloud agents (Claude Code on the web)

`script/agent-env/` sets up any environment, and each tool's own setup only calls it. In Claude Code on the web, the web process starts on boot in the background, logging to `log/web.log`: Puma takes about 20 seconds, so wait rather than starting a second copy. To browse the app with Playwright, pass the proxy as a Chromium arg, never Playwright's `proxy` option, and never ignore certificate errors. Read `docs/agents/CLOUD.md` for the scripts, the Playwright launch line and the proxy setup.
