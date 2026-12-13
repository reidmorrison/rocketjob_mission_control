# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

`rocketjob_mission_control` is a **mountable Rails Engine** (namespace `RocketJobMissionControl`) that provides the web UI for managing [Rocket Job](https://rocketjob.reidmorrison.com/). It is packaged as a gem and mounted into a host Rails app via `mount RocketJobMissionControl::Engine => 'rocketjob'`. Data is persisted in MongoDB through Mongoid; the engine reads and mutates `RocketJob::Job`, `RocketJob::Server`, `RocketJob::Worker`, and `RocketJob::DirmonEntry` documents. It defines no database tables of its own.

## Sister projects (local checkouts)

RJMC is one of a family of gems by the same author, all checked out one directory up (`../`). When a change touches one of these dependencies, read its source directly rather than the installed gem:

- `../rocketjob`: the batch job engine RJMC manages (`RocketJob::Job`, `Server`, `Worker`, `DirmonEntry`).
- `../semantic_logger`, `../rails_semantic_logger`: logging (`JobsController#error_occurred` special-cases `SemanticLogger::Logger`).
- `../iostreams`: streaming file I/O used by Rocket Job batch jobs.
- `../symmetric-encryption`: encryption used for encrypted slices/fields.

Rocket Job Pro and Enterprise functionality has been rolled into `rocketjob` itself; there are no separate `rocketjob_pro` / `rocketjob_enterprise` gems. To develop against a local copy of any dependency, point `rjmc/Gemfile` at `path: "../<gem>"`.

RJMC's `main` is the 7.2 line: it depends on Rocket Job 7.2 (`rocketjob ~> 7.2`), which requires IOStreams 2.2. Both are bundled from rubygems.org. Their `v7` and `v2` branches hold those releases; their `main` branches are Rocket Job 8 and IOStreams 3, so read the `v7` and `v2` branches of the local checkouts, or the `v2.2.0` tag, not their `main`. A Rocket Job or IOStreams API that is only on their `main` cannot be used in RJMC until a Rocket Job or IOStreams release that RJMC depends on has it.

## Commands

Testing uses [Appraisal](https://github.com/thoughtbot/appraisal) to run against multiple Rails/Mongoid combinations (see `Appraisals`: rails_7.2, rails_8.0, rails_8.1). Gems install into the global gem list.

```bash
bundle install
appraisal install                     # generate gemfiles/*.gemfile, install using existing *.lock
appraisal update                      # re-resolve every appraisal to latest allowed versions, regenerate *.lock

bundle exec rake                      # run tests against ALL appraisals (default task)
appraisal rails_8.1 rake              # run tests for one Rails version

# single test file / single test case (must run under an appraisal)
appraisal rails_8.1 ruby -I'test' test/controllers/rocket_job_mission_control/jobs_controller_test.rb
appraisal rails_8.1 ruby -I'test' test/controllers/rocket_job_mission_control/jobs_controller_test.rb -n "/PATCH #update/"

bundle exec rubocop                   # lint
```

After changing gemspec/Gemfile dependencies (e.g. adding a gem), run `bundle update` then `appraisal update` so both the root lock and every `gemfiles/*.gemfile.lock` pick up the change; `appraisal install` alone will reuse stale appraisal locks.

Note: `bundle exec rake` with no `APPRAISAL_INITIALIZED`/`TRAVIS` env var runs `app:appraisal`, iterating every appraisal. Set `APPRAISAL_INITIALIZED=1` (or run inside `appraisal <name>`) to run the plain `test` task once.

CI (`.github/workflows/ci.yml`) runs the same appraisals on GitHub Actions with a MongoDB service container: Rails 7.2 on Ruby 3.2, Rails 8.0 on Ruby 3.4, Rails 8.1 on Ruby 4.0. A lint job also runs `bundle exec rubocop --parallel` and `bundle exec bundle-audit check --update`, so run both before pushing. Dependabot (`.github/dependabot.yml`) proposes gem and GitHub Actions updates.

### Dummy app (`rjmc/`)

`rjmc/` is a full dummy Rails app used both as the test harness (`test/test_helper.rb` boots `rjmc/config/environment`) and for running RJMC standalone during development.

```bash
cd rjmc
bundle
bin/rake db:seed        # seed jobs in various states (run repeatedly for more data)
bin/rails s             # start the web UI
bin/rails c             # console
bin/rocketjob           # start a Rocket Job server with 10 workers (processes queued jobs)
```

To develop against a local checkout of Rocket Job, edit `rjmc/Gemfile` to point `rocketjob` at `path:` instead of `github:`. Seed jobs `AllTypesJob`, `CSVJob`, `KaboomBatchJob` live in the dummy app for DirmonEntry / batch / error-path testing.

#### Visual verification with headless Chrome

There is no JS/system test suite, so CSS/markup regressions (Bootstrap version, DataTables styling, etc.) are invisible to `rake`. If the dummy app's dev server is already running (check with `ps aux | grep puma` / `lsof -i :3000` before starting a second one), screenshot and measure it directly instead of guessing at CSS:

```bash
# The engine mounts at "/" in the dummy app (see rjmc/config/routes.rb), not "/rocketjob".
open -a "Google Chrome" # or use the path below directly

# Get a real job id to view (states: queued/scheduled/running/paused/failed/completed/aborted):
cd rjmc && bin/rails runner 'puts RocketJob::Job.where(state: :failed).first&.id'

# Screenshot a page:
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
  --headless=new --disable-gpu --hide-scrollbars --window-size=1280,1600 \
  --screenshot=/tmp/page.png "http://127.0.0.1:3000/jobs/<id>"
# Then use the Read tool on /tmp/page.png to view it.
```

For pixel measurements (e.g. comparing gaps between sections, confirming a CSS rule actually applied), use `puppeteer-core` driving the same Chrome binary instead of screenshotting-and-eyeballing:

```bash
cd <scratchpad dir> && npm init -y && npm install puppeteer-core
```

```js
const puppeteer = require('puppeteer-core');
(async () => {
  const browser = await puppeteer.launch({
    executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
    headless: 'new', args: ['--no-sandbox']
  });
  const page = await browser.newPage();
  await page.setViewport({width: 1280, height: 1600});
  await page.goto('http://127.0.0.1:3000/jobs/<id>', {waitUntil: 'networkidle0'});
  const result = await page.evaluate(() => {
    // e.g. return getBoundingClientRect()/getComputedStyle() for the elements in question
  });
  console.log(JSON.stringify(result, null, 2));
  await browser.close();
})();
```

This caught two real bugs during the Bootstrap 5 migration that CSS reading alone missed: the DataTables Bootstrap-5 integration renames its own layout row class (so a selector targeting the documented `.dt-layout-row` matched nothing — the real class was `.row.mt-2`), and a "fixed" zebra-striping rule that was technically applied but visually imperceptible (`#f7f7f7` vs `#fff`). Reading the vendored `datatables.min.js` and `.min.css` is essential for finding the actual class names the Bootstrap 5 integration emits (`grep -oE` for the literal strings) rather than assuming the upstream docs' names still apply after minification/rebuild.

## Architecture

### Request flow: DataTables + AJAX

The four resources (jobs, servers, active_workers, dirmon_entries) all render server-side [DataTables](https://datatables.net). Each state view (running/paused/failed/etc.) renders an HTML shell, then the browser issues a JSON request back to the same action (`format: "json"`). The JSON branch is served by a **Datatable** object in `app/datatables/`:

- `AbstractDatatable` (`as_json`) produces the `{draw, recordsTotal, recordsFiltered, data}` payload DataTables expects, and translates DataTables request params (search value, column ordering, `start`/`length` pagination) into a `Query`.
- Concrete datatables (`jobs_datatable.rb`, etc.) define the column sets (e.g. `JobsDatatable::RUNNING_COLUMNS`, `RUNNING_FIELDS`) and a `map(record)` that turns one Mongoid document into a table row.
- `Query` (`app/models/`) wraps a Mongoid scope and applies text search (case-insensitive regex over `search_columns`, `$or` across multiple; the search term is `Regexp.escape`d), sorting, and skip/limit pagination. `count` is post-filter, `unfiltered_count` is pre-filter.

When adding a column to a table, update both the `*_COLUMNS` (display) and `*_FIELDS` (the Mongoid `.only(...)` projection) constants, plus `map`.

### Authorization

Uses [access-granted](https://github.com/chaps-io/access-granted). Three pieces:

- `AccessPolicy` (`app/models/`) defines role → permission rules over the `RocketJob::*` classes. Roles: `admin, editor, operator, manager, dirmon, user, view`. The policy class is overridable per host via `Config.access_policy_class` (a Class, or a String/Symbol that is constantized).
- `Authorization` (`app/models/`) is the "current user" object. Roles are **hierarchical**: constructing it with a role also grants all lower-privilege roles (`inherit_less_privilege_roles`, ordering defined by `ROLES`). The `user` role is scoped so a user may only act on jobs whose `login` matches.
- `ApplicationController#current_policy` builds the policy from `Config.authorization_callback`. The host app sets this callback (via `config.rocket_job_mission_control.authorization_callback`) returning `{roles:, login:}`. **When no callback is configured, the default is full admin (`{roles: [:admin]}`)**: auth is opt-in by the host.

Controllers call `authorize! :action, Resource` (provided by access-granted through the policy). `AccessGranted::AccessDenied` is rescued and surfaced as a flash message.

### Parameter sanitizing for dynamic job types

Rocket Job jobs have user-defined fields, so strong-params lists are computed at runtime, not hardcoded:

- `JobsController#job_fields` / `job_params` build permitted params from `job_class.user_editable_fields` and each field's Mongoid type (Array fields permit arrays).
- `JobSanitizer` / `DirmonSanitizer` (`app/models/`) coerce submitted values by field type: normalize CRLF in Strings, `JSON.parse` Hash fields (adding a model error on parse failure), strip blanks from multi-select Arrays, and null-out blanks. They also fold `input_categories_attributes` / `output_categories_attributes` (batch job I/O category nested forms) into `input_categories` / `output_categories`.

### Routing

`config/routes.rb` roots at `jobs#running`. Each resource exposes one collection action per lifecycle state (jobs: running/scheduled/completed/queued/paused/failed/aborted) plus member actions for state transitions (`abort`, `fail`, `pause`, `resume`, `retry`, `run_now` for jobs; `stop`/`pause`/`resume` for servers; `enable`/`disable`/`copy`/`replicate` for dirmon entries). The `running` jobs action deliberately filters out just-started jobs (`started_at <= now - 0.1`) to hide throttled jobs.

### Engine wiring

`lib/rocket_job_mission_control/engine.rb` `isolate_namespace`s the engine, requires `rocketjob`, and exposes `config.rocket_job_mission_control` → `RocketJobMissionControl::Config` (`mattr_accessor`s: `authorization_callback`, `access_policy_class`).

### Front-end assets

All JS/CSS libraries are vendored files under `app/assets/` (no npm, importmap, or CDN). Current versions: jQuery 3.7.1, Turbo 8.0.23 (`turbo.min.js`, the `@hotwired/turbo` UMD build; drives every job/server/dirmon action link via `data-turbo-method`/`data-turbo-confirm`, replacing rails-ujs), Bootstrap 5.3.3 (vendored `bootstrap.min.css` + `bootstrap.bundle.min.js` with Popper bundled; BS components need no jQuery and are driven by `data-bs-*` attributes), a DataTables 2.3.8 downloader bundle with Bootstrap 5 styling and the Responsive 3.0.8 extension only (`responsive: true` is the sole extension the app uses; rebuild it via the datatables.net download builder URL in the file header, e.g. the `/v/bs5/dt-2.3.8/r-3.0.8/` combined CDN path), tom-select 2.4.3 (vanilla JS, no jQuery; `tom-select.complete.min.js` + the `tom-select.default.min.css` theme, both dropped in from the jsDelivr `tom-select@2.4.3/dist` CDN; initialized by `tom_select_init.js` over every `select.tom-select`), jquery.json-viewer 1.5.0 (vendored verbatim; upgrade by replacing the file, theming lives in `json_tree.css`), and Font Awesome 7.3.0 (free; woff2-only webfonts under `app/assets/stylesheets/rocket_job_mission_control-webfonts/`, vendored as plain `fontawesome-all.min.css` with `url()` refs rewritten to relative `../rocket_job_mission_control-webfonts/...` paths; upgrade by dropping in the new release's `all.min.css` + woff2 and re-applying that rewrite). FA7 keeps every FA5 icon name as an alias, so existing `fas fa-*` classes still resolve.

A `url()` in a stylesheet is written `../<dir>/<file>`, with the file in a folder directly under `app/assets/stylesheets` (`rocket_job_mission_control-images/`, `rocket_job_mission_control-webfonts/`), never through ERB, `image_path` or `font_path`. That is the only form that Sprockets and Propshaft both resolve the same way: Sprockets searches every asset root for a bare path, while Propshaft resolves a path only relative to the stylesheet's own folder.

The dark "cosmic" theme is the `--cosmic-*` custom properties in `base.css`, applied over Bootstrap 5. The active sidebar item is bold white text, as `navbar-dark` marks the active top-nav item. Some of `base.css` still targets Bootstrap 3 classes that no markup uses, see Known tech debt. No test checks styling, so check a CSS or markup change in headless Chrome (see Visual verification).

The layout (`app/views/layouts/rocket_job_mission_control/application.html.erb`) links every vendored CSS/JS file individually via multi-argument `stylesheet_link_tag`/`javascript_include_tag` calls, in dependency order: `jquery-3.7.1.min` comes before the scripts that need jQuery, `datatables.min`, `datatable_init`, `dirmon_entries`, `jquery.json-viewer`, `json_tree_init` and `backtrace`. Turbo, Bootstrap 5 and tom-select do not need it. There is no `//= require` bundle: `application.css`/`application.js` manifest files were removed since Propshaft has no directive processor and would otherwise serve the raw `//= require` comments as-is. Every individually-linked file must have a matching exact-logical-path entry in `config/initializers/assets.rb`'s `config.assets.precompile` array: Sprockets' runtime "was this precompiled?" check (`Sprockets::Rails::Helper`) looks up one exact logical path at a time and does not consult `app/assets/config/manifest.js`'s `link_directory` globs (those only drive the `assets:precompile` rake task, a separate code path). This has been verified end-to-end against the dummy app under Sprockets (all tags resolve, zero console errors, DataTables/tom-select/Bootstrap JS all load) but not against a real Propshaft-based host app, since the dummy app itself still runs Sprockets, see Known tech debt.

## Security-sensitive rendering paths

- The flash partial (`app/views/layouts/rocket_job_mission_control/partials/_flash.html.erb`) escapes every message. Keep it that way: never call `html_safe` on a flash message or in that partial. Commit 3dee9b6 fixed a reflected XSS from unsanitized `params[:id]` in flash messages, back when the partial called `html_safe`.
- Datatable `map` methods build HTML strings by hand; every dynamic cell value must go through `h(...)` (`AbstractDatatable` delegates `h` to `ERB::Util`) because DataTables renders cells as raw HTML.
- Paths and urls can hold credentials, such as `sftp://user:password@host/file.csv`. Show them through the owning model or Rocket Job, rather than parsing the string in RJMC: `RocketJob::Job#display_attributes` for a job's attributes (a job declares its path fields with `path: true`), `RocketJob::DirmonEntry#pattern_display_name` / `#archive_directory_display_name` / `#display_properties`, a category's `.display_properties` (see `JobsHelper#job_category_file_name`), or `RocketJob.path_display_name` for any other path (see `JobsHelper#job_upload_file_name`). Only edit and copy forms show the raw value, so the Dirmon entries list only searches the raw `pattern` for a role that can edit an entry (`DirmonEntriesController#dirmon_search_columns`), since a search term could otherwise find a password one letter at a time.
- Several `rescue_from` handlers start with `raise exception if Rails.env.development? || Rails.env.test?`, so their recovery branches only ever execute in production and are invisible to the test suite. Treat changes to those branches as untested until exercised manually.

## Known tech debt

Remove items from this list as they are fixed. Fixed work is in the git history and its pull requests.

1. The engine has not been verified against a Propshaft host app (see Front-end assets). Until it is, host apps on Rails 8+ add `sprockets-rails`.
2. The not-found and rescue redirects of the job, server and Dirmon entry actions are a plain 302, not `status: :see_other`: `find_job_or_redirect`, `find_server_or_redirect`, `find_entry_or_redirect`, `JobsController#error_occurred`, and the `AccessGranted::AccessDenied` rescues of `ServersController` and `DirmonEntriesController`. Turbo keeps the verb of an action link across a 302, so a PATCH to a job that was deleted in another tab is redirected as a PATCH to `/jobs`, which has no such route.
3. `base.css` still styles Bootstrap 3 classes that no markup uses: `navbar-default`, which holds the starfield banner, `btn-default`, `row-offcanvas`, `sidebar-offcanvas` and `panel-*`. So the header is a plain `bg-dark` bar without the banner.
4. `JobsController#exception` calls `redirect_to` without returning, so a blank `error_type` with no failed slices redirects twice and raises `AbstractController::DoubleRenderError`.
5. The full test suite fails for some seeds, such as `--seed=14463`, and passes when each failing file runs on its own: the system tests share MongoDB with the tests that run beside them in the same process.

## Conventions

- Ruby >= 3.2 required. RuboCop enforces trailing dot position, `lf` line endings, and table-aligned hashes; match the heavy column alignment already used throughout the codebase.
- Tests are Minitest via `minispec-rails`; controller tests include the engine's route helpers and set `@routes = RocketJobMissionControl::Engine.routes`. `test/system/` holds Capybara system tests driven by Cuprite (`test/system_test_case.rb`), using the same vendored-Chrome binary as the manual headless-Chrome verification workflow above; they boot the dummy app for real and click through the UI, so they're the only tests that exercise the vendored JS (Turbo, DataTables, tom-select) end to end.
- Gem version lives in `lib/rocket_job_mission_control/version.rb`.
- An action link uses `data: {turbo_method:, turbo_confirm:}`, never `method:` or `data: {confirm:}`, which render `data-method` and `data-confirm`, rails-ujs attributes that Turbo ignores. The action it calls redirects with `status: :see_other` (303) when it succeeds (its other redirects do not yet, see Known tech debt). Turbo sends the link with `fetch` and its real verb, and a 301 or 302 keeps a PUT, PATCH or DELETE, so the redirect would reach the wrong action, such as `#update` instead of `#show`.
- A vendored script in the layout that sets up elements of the page body listens for `turbo:load`, not `DOMContentLoaded` or `$(document).ready`, which fire only on the first page load and not on later Turbo Drive visits. A handler delegated on `document`, such as in `backtrace.js`, is bound once, as it is: binding it on each `turbo:load` would add another handler on each visit. Turbo runs a view's own inline scripts again on each visit.
- A form action that renders its form again to show why it could not be saved uses `status: FORM_ERROR_STATUS` (422, see `ApplicationController`). Turbo Drive ignores a 200 response to a form submission, so the errors would never appear. Controller tests do not run Turbo, so only a system test catches this.
- Per the global writing-style rule, avoid em dashes in prose and comments.
