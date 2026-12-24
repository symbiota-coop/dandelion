# Tests: how runs and CI work

The detail behind AGENTS.md's Tests section. Read it when a test run behaves oddly, a page in a browser test reaches outside, or you change CI, coverage or the test setup (`test/setup`, `test/test_config.rb`, `test/test_shares.rb`, `.github/workflows/ruby.yml`).

## Runs at the same time

Each test run gets its own database (`dandelion_test_<pid>`, dropped when the run ends) and a free port, set in `config/boot.rb`, so runs can go at the same time, in one checkout or several. To run several files at once, start each in its own process:

```bash
printf '%s\n' accounts/accounts events/events | xargs -P 2 -I{} sh -c 'mkdir -p tmp/$(dirname {}) && foreman run -e .env.test bundle exec ruby -I test test/{}_test.rb > tmp/{}.log 2>&1'
```

Each browser run starts its own Chrome, so keep to 3 or 4 at once. Test files take minutes, so if your tool can run commands in the background, start test runs there and keep working until they finish. Each run saves its screenshots to `capybara/<pid>/`, kept for an hour after the run ends.

## Nothing reaches outside

Browser tests don't reach the internet (`test/setup/cdn_cache.rb`), so they pass on any network, including one that throttles the ~27 outside connections each page would open.

- Requests to jsDelivr and Google Fonts (`CdnCache::CACHED_HOSTS`) are answered from `tmp/cdn_cache` (gitignored), each file downloaded once, by URL, through `HTTPS_PROXY` when it's set, and checked against `frontend/integrity.json`; CI keeps the folder between runs with actions/cache. A file that comes back wrong from the CDN isn't cached; delete `tmp/cdn_cache` to download everything again
- Maps, Turnstile, Stripe.js, Iframely and the analytics tags' scripts (`CdnCache::BLOCKED_URLS`) are refused at once, so pages must work without them: tests that pay replace `window.Stripe` (`record_stripe_redirect`), and those of places.js fake the Places library
- Another outside host is still reached, with a warning: add it to one list or the other
- It's Ferrum's request interception, not the driver's `url_blacklist`, which would send every request it doesn't block to the network

Nor does the app reach outside in tests (`test/setup/outside_services.rb`): Mailgun is refused, email domains aren't looked up, geocoding answers Gamla Stan, and currencies convert at fixed rates (`FixedExchangeRatesInTests`, per 1 USD), so a converted price is the same every run; a test that needs other rates stubs `Money.default_bank.get_rate`.

## CI

CI shares the test files between its test jobs so they take about as long as each other, as the slowest sets how long CI takes:

- Its plan-tests job splits them by how long each took in the last run (`test/test_shares.rb`, from the times the test-times job caches), a new file counting as its number of tests at the average time a test took, so a new test file needs adding nowhere
- Each job splits its share between two processes the same way (`rake test:parallel`, `TEST_PROCESSES`), each running its files in one process (`rake test:files`)
- GitHub's Free plan runs 20 jobs at once across the organisation, and a push also starts the lint job, CodeQL and Sentry release, so there are at most 15 test jobs (`TEST_SHARDS` in `.github/workflows/ruby.yml`, `MAX_CI_TEST_GROUPS` in `test/lint_test.rb`) and they all start together
- No job can be quicker than its slowest file, so keep test files to a minute or so, splitting a slower one
- Dragonfly runs libvips (`lib/dragonfly_vips.rb`), and tests run it for real, as it's in-process and fast: every test job installs it. `without_libvips` fails a test whose block hands libvips a file
- A failing test runs up to 3 times before it counts as failed (`TEST_ATTEMPTS` in `test/test_config.rb`), and one that passes on a later attempt gets a Flaky test warning on the run's summary; locally each test runs once. The file itself runs again only if it times out

## Coverage

CI measures, when run with coverage ticked (Run workflow on the Ruby workflow, or `gh workflow run Ruby -f coverage=true`), which lines and branches of the app's Ruby and templates the tests run (SimpleCov, `test/setup/coverage.rb`). Its coverage job puts the totals, the files with the most uncovered lines and untaken branches, and the untaken refusals in the run's summary, and the whole report in its `coverage` artifact.

To see what a file of tests covers locally, run it with `COVERAGE=1` and open `coverage/index.html`; runs at the same time merge their results there.

Lines a test runs aren't necessarily lines it checks, but lines none runs are untested: look there for what's missing tests. Likewise a branch none takes is a condition only tested one way, often a permission check or guard; the branch percentage is lower than the line one, and a list to work through rather than a number to raise. The untaken refusals (a `halt 4xx`, `kick!`, `not_found`, `raise`, `errors.add` or `*_required!`/`*_only!` in a branch no test took, `TestCoverage::REFUSALS`) are the place to start: each is a rule no test has seen refuse.

## Route marks

`test/lint_test.rb` reads the routes from `app/app.rb` and `app/controllers` (`lib/route_marks.rb`). Each run records which routes each test requests (`test/setup/route_recording.rb`), and a test that passes fails if it never requested a route it marks, so a mark can't sit on a test that calls the model instead, or on a route since renamed. The marks were first written from those recordings (`RECORD_ROUTES=1` saves them to `tmp/routes`, or Run workflow on the Ruby workflow with record routes ticked), so some sit on a test that only requested the route on the way: move a mark to a better test when you write one.

## How GET writes are caught

A Rack middleware marks the thread handling the request and only its commands count, so the test thread's own writes in a browser test aren't blamed on the app (`test/setup/get_writes.rb`). A job the GET queues counts (its insert), but not what the job writes when the test runs it. The check can't see a GET that changes only the session (as sign out did): that's a POST too.

## How-to videos

The how-to videos (`app/assets/videos`) are made by the tour tests (`test/tours`) run with `CREATE_VIDEO=1` and an `OPENAI_API_KEY` for the narration (`VideoNarrationHelpers`):

```bash
CREATE_VIDEO=1 foreman run -e .env.test bundle exec ruby -I test test/tours/how_to_create_an_event_test.rb
```

`.github/workflows/videos.yml` makes them again each month and opens a pull request from the `videos` branch.
