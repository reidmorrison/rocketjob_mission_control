# Change Log

All notable changes to this project will be documented in this file.
This project adheres to [Semantic Versioning](http://semver.org/).

## [Unreleased]

Mission Control 8 goes with Rocket Job 8.

### Breaking changes

- Require Ruby 3.3 or later, `rocketjob` ~> 8.0 and `iostreams` ~> 3.0. Rocket Job 8 requires Ruby 3.3.1 or later and
  `semantic_logger` 6.
- The job and Dirmon entry pages no longer show the schema that Rocket Job 7 proposes to replace each
  category's deprecated options, since Rocket Job 8 removes those options and `RocketJob::SchemaProposal`.
  Upgrade to Mission Control 7.3 and Rocket Job 7.3 first, to see the proposals and apply them with
  `bin/rails rocket_job:upgrade:apply`.
- The job and Dirmon entry forms no longer edit the category options that Rocket Job 8 removes, which a
  category's `schema` replaces: `columns`, `format_options` and an input category's `skip_unknown`. The
  job page no longer shows them, nor an input category's `header_cleanser`, `allowed_columns` and
  `required_columns`. It still shows the `columns` that an input category was saved with. A Dirmon entry
  keeps the ones that it was saved with.
- Rocket Job 8 checks the properties of a Dirmon entry whenever the entry is saved, including when it is
  enabled or disabled. An entry whose category still sets an option that Rocket Job 8 removes, such as
  `allowed_columns`, or whose properties cannot build its job, shows why it cannot be saved, and keeps its
  state when it cannot be enabled or disabled. Its form does not show the removed options, so replace them
  with a schema before upgrading, with Rocket Job 7.3's `bin/rails rocket_job:upgrade:apply`, or in a console.
  A saved `mode` of `:hash` or `:line` needs no change, since Rocket Job 8 reads it as `validate_rows`.
  Previously an entry was checked as it was saved before the form changed it.

### New features

- The job and Dirmon entry forms, and the job details page, show the `encoding` of the files of each input
  and output category, such as `Windows-1252`, and what an upload does with characters that are not valid
  in it, `invalid_characters`, which Rocket Job 8 adds. So a Dirmon entry can read the files of a partner
  who sends Windows-1252 without changing the job.
- The encoding is picked from a list of the common encodings, such as `UTF-8`, `Windows-1252` and
  `IBM037`, or any other that Ruby knows is typed in. The `source_encoding` and `target_encoding` of a
  `CopyFileJob` are picked the same way, as is any field that a job validates as an encoding, see
  `RocketJob::EncodingValidator`.
- An encoding, or what to do with invalid characters, that is left blank on the job form clears it back
  to its default.
- A Dirmon entry whose storage, such as an SFTP server, cannot be reached shows when it became
  unavailable. Rocket Job 8 scans such an entry again on each run, and only fails it once its storage
  has been unavailable for an hour, see `RocketJob::DirmonEntry.max_unavailable_seconds`, so until then
  it is still shown as enabled.

### Fixes

- Replicating a Dirmon entry no longer copies when the storage of the original became unavailable,
  which could fail the copy before its own storage had been unavailable for an hour.
- Editing or deleting a record of a failed slice asks the slice to replace or remove it, see Rocket Job's
  `Sliced::Slice#replace_record` and `#delete_record`, so that the slice keeps the header row of the file that it
  holds the rows of, which Rocket Job 8 stores for an input category with a format, and is read by it when it is
  retried. Deleting a record before the record that failed leaves the slice on the record that failed, which it is
  retried from, rather than on the record after it.
- The failed slice page lists the records of a slice that holds the rows of a file, which Rocket Job 8 stores
  as an `IOStreams::Slice`, by asking the slice for them, and numbers each record as the slice numbers it, see
  `Sliced::Slice#record_number_at`, so that a record keeps its number once a record before it is removed. A
  record's Edit link and form name the record number that its page showed, so that once another tab deletes a row
  before it, editing or deleting it leaves the slice as it is and says so, rather than changing the row that took
  its place, even one equal to it. A page shown before the upgrade names no record number, so its Edit, Save and
  Delete change nothing and say so. The page of a slice that failed after its last record, such as in an
  `after_slice` callback, no longer raises a JavaScript error when it focuses the failed record, which the slice does
  not hold.
- The job details page, and the log entry for an edited or deleted record of a failed slice, read the
  upload file name of a batch job from its input category, since Rocket Job 8 removes the
  `upload_file_name` of a batch job, an alias for that file name.

### Internal

- Remove the appraisal `rails_8.1_semantic_logger_6`: every appraisal runs on Semantic Logger 6, which Rocket Job 8
  requires. The appraisal `rails_8.1` adds Rails Semantic Logger 6, so that its tests log through it, as those of
  `rails_8.1_semantic_logger_6` did.

## [7.3.0] 2026-12-13

Mission Control 7.3 goes with Rocket Job 7.3, which lists and makes the changes to the database that Rocket Job 8
needs, and runs on Semantic Logger 6 as well as 5.

### Breaking changes

- Depend on `rocketjob` ~> 7.3.

### New features

- The proposed schemas of a job or Dirmon entry say how to apply them with Rocket Job 7.3's
  `bin/rails rocket_job:upgrade:apply`, which makes the changes that need no change of code:
  `bin/rails rocket_job:upgrade:apply ONLY=<id>` shows what it would change, and with `CONFIRM=true` makes the
  changes. They also name `bin/rails rocket_job:upgrade:check`, which lists everything to change before upgrading to
  Rocket Job 8. They said to apply each one by hand.
- Runs on Semantic Logger 6 and Rails Semantic Logger 6, which Rocket Job 7.3 allows, as well as on 5. While they
  are pre-releases, Bundler chooses them only when the Gemfile asks for them, such as with
  `gem "rails_semantic_logger", "~> 6.0.0.beta1"`.

### Fixes

- A job, server or Dirmon entry action redirects with a 303 when its record is not found, when the role may not act
  on it, or when a job action fails, such as pausing a job that has just completed, so that Turbo follows the
  redirect with a GET. With a 302, Turbo sent the action link's PATCH, PUT or DELETE again to where it was
  redirected, such as back to the job's page, which reached the job's update.
- The "Access not authorized." message of the server and Dirmon entry pages is styled as an alert: its flash key
  `alert` rendered the class `alert-alert`, which is not one of Bootstrap's.
- The pages and actions of a failed slice redirect to the job, and say why, when the slice is gone, such as after
  the job was retried in another tab, rather than raising. Saving or deleting a record that the slice no longer
  holds leaves the slice as it is: saving one past the last record added it, and deleting one said that it was
  removed.
- A job's failures page without an exception class redirects once, rather than raising `DoubleRenderError`.
- Enabling or disabling a Dirmon entry that cannot be changed shows why on the entry's page: its state, or its
  errors. When its state did not allow it, such as an entry enabled in another tab, the message was sent with a 200,
  which Turbo ignores, so it only appeared on a later page, and did not say why. When the entry was not valid, such
  as one whose job class was removed, it raised.
- The Dirmon entry and Copy forms show each of their errors on its own line, as Rocket Job wrote it, rather than as
  a Ruby array such as `job_class_name: ["Job Foo must be defined ..."]`. The errors of the Dirmon entry and job
  forms are styled as an alert: their `alert-alert` class is not one of Bootstrap's.
- A copy of a Dirmon entry whose form gives a value that is not valid, such as a schema that is not valid JSON, is
  not saved, and the Copy form says why, with the entry's saved properties, as the Edit form shows them. It was
  saved without that value, and the error was never shown.
- Format options that are not valid JSON are shown as an error of the job, Dirmon entry and Copy forms, as a schema
  that is not valid JSON is, rather than raising. So are format options whose JSON is not an object, such as `[1]`,
  which cleared the saved format options. Leaving a job's format options blank clears them, rather than keeping
  them.
- A Dirmon entry or copy whose job class is not a job, such as a job class name changed on the New form after it
  showed the properties of another class, or a class removed after the entry was saved, shows why it cannot be
  saved, rather than raising.
- A job action that the job's state no longer allows, such as Pause on a page shown before the job completed, says
  so on the job's page, rather than "Error loading jobs.".
- Editing or deleting a failed record finds its slice by its id, and leaves the slice as it is when the record is not
  the one that its page showed, rather than changing whichever record took its place. A slice was found by its place
  among the failed slices, and a record by its place in the slice, so a page shown before a slice before it was
  retried, or before a record before it was deleted in another tab, changed another record. Saving, deleting and
  the Cancel button of a record's edit page return to its slice's page, wherever the slice now is among the failed
  slices. Cancel returned to the first failed slice.
- A job's own Time fields show in the application's time zone, and its Date fields show their date. Both showed the
  time in UTC that MongoDB stores, which for a date is midnight.

### Internal

- Run the tests on Semantic Logger 6 and Rails Semantic Logger 6, in the appraisal `rails_8.1_semantic_logger_6`.

## [7.2.0] 2026-11-17

Mission Control 7.2 goes with Rocket Job 7.2, which prepares an application for Rocket Job 8.

### Breaking changes

- Depend on `rocketjob` ~> 7.2.
- Replicating a Dirmon entry creates a pending entry, through Rocket Job's `DirmonEntry#replicate`.
  Previously the copy kept the state of the original, and why it failed.
- The job and Dirmon entry forms edit an input category's `validate_rows` in place of its `mode`,
  which Rocket Job 7.2 deprecates and Rocket Job 8 removes: `validate_rows: true` replaces `mode: :hash`,
  and parses each line of a file while it is uploaded. Left blank, it is cleared on a job, and left to
  the job class on a Dirmon entry. A category without it whose upload validates its lines anyway, such
  as one with `mode: :hash` and a schema, shows it as true, as Rocket Job 8 reads it. Editing a Dirmon
  entry saves that true only when the entry's own properties, such as a saved `mode: :hash`, are what
  validate the lines, rather than its job class. The `mode` is kept as it is saved. The job
  details page shows "Validate Rows" when an upload validates the lines, rather than the `mode`.

### New features

- The job and Dirmon entry pages show the schema that Rocket Job 7.2 proposes to replace each category's
  deprecated options, which Rocket Job 8 removes: the settings that replace them, what to check before
  applying them, or why they cannot be translated, see `RocketJob::SchemaProposal`. They are only shown
  when there is one, and for a job only while it can still run, and change nothing.

### Security

- Paths are shown without the user name, password or query of a url, such as
  `sftp://user:password@host/file.csv`, as Rocket Job 7.2 shows them: the upload file name on the job
  details page, and in the log entry for an edited or deleted record of a failed slice, each attribute of
  the job that its class declares as a path, with `path: true` or the type `IOStreams::Path`, such as
  the `source_url` and `target_url` of a `CopyFileJob`, the secrets in a `CopyFileJob`'s arguments and
  streams, such as an SFTP password or PGP passphrase, the paths in an `UploadFileJob`'s properties, the
  file name of each input and output category and the path or url of its schema, and a Dirmon entry's
  pattern, archive directory and the paths in its properties, on its details page and in the Dirmon
  entries list. A value that Rocket Job cannot read as a path is shown as stored, or as
  `(not a valid path)` when it holds an `@` or a `?`, which could be credentials. The edit and copy forms
  still show the full value, so that it can be changed, and so the Dirmon entries list only searches
  the pattern for a role that can edit an entry. Mission Control 7.0 and 7.1 showed them as stored.

### Fixes

- The job and Dirmon entry forms save the line breaks of a text field as `\n`. Previously they were
  saved as the `\r\n` that a browser posts, except when editing a Dirmon entry.
- Editing or copying a Dirmon entry keeps the properties that its form does not show, such as an input
  category's `allowed_columns`, `header_cleanser` or `file_name`, or an output category's `nils`.
  Previously the entry was saved with only what the form posted, so they were lost, and an edit whose
  form posted no properties, such as for a job class without user editable fields, removed them all. A
  property that the form shows is still removed when it is cleared, or set to the job class's default.
  A category with a schema, its own or its job class's, loses the options that the schema replaces
  and that the form does not show, such as `allowed_columns`, since Rocket Job does not accept them
  with one.
- A Dirmon entry saves a category's values with the type of their field, such as `skip_unknown` as a
  Boolean and `slice_size` as an Integer. Previously they were saved as the text that the form posts,
  such as `"true"` and `"10"`.
- The edit and copy forms of a Dirmon entry whose properties cannot build its job, such as one naming a
  category that only a subclass of its job class defines, which Rocket Job 7.2 rejects, show why, and
  still edit its other attributes. Previously the page failed with an error.

### Internal

- Run the tests on Minitest 6, with the `minitest-mock` gem that now holds `stub`, except for the Rails 7.2
  appraisal, whose test runner needs Minitest 5.

## [7.1.0] 2026-11-07

Mission Control 7.1 goes with Rocket Job 7.1, which moves to IOStreams 2.2, and edits the new `schema` of a
category.

### Breaking changes

- Depend on `rocketjob` ~> 7.1, which requires IOStreams 2.2.

### New features

- The job and Dirmon entry forms, and the job details page, show the `schema` of each input and output category,
  which describes the fields of its files and the type of each one: a schema as JSON, or the path or url of the
  JSON file that holds it. A schema is edited as JSON, or as such a path or url, and cleared when it is left blank.
  JSON that is not valid is reported, and the schema is not changed.
- The job form shows why each category is not valid, such as a schema that is not valid, in that category.
  Previously it only said that the categories were not valid.

### Fixes

- The job, new Dirmon entry, edit Dirmon entry and copy Dirmon entry forms show why they could not be
  saved. Previously Turbo Drive ignored the form that was rendered again, since it had a 200 status, so
  nothing appeared to happen. They are now rendered with 422.
- Saving a Dirmon entry for a batch job without changing its properties, such as only its pattern,
  raised `NoMethodError`. It is saved.
- Editing a record of a failed slice only changes that record, and keeps its type. Previously every
  record of the slice was saved as text, so a Hash or Array record, such as one uploaded in `:hash` or
  `:array` mode, or the range of an integer range upload, became the text of its Ruby `inspect`, such as
  `{"name" => "Jack"}`, which the job then could not process. A record that is not text is now shown,
  and edited, as MongoDB Extended JSON, so that values such as a time keep their types.
- Deleting a record of a failed slice only removes that record. Previously it removed every record in
  the slice that was equal to it.
- Remove a Ruby 4.0 frozen string literal warning when listing stopping servers.

### Internal

- Remove the unused nested fields helper and script, and the Dirmon entry category partials that nothing
  renders.
- Pin `json` < 3 for the Rails 7.2 and 8.0 appraisals, whose `JSON.generate` calls json 3 rejects.
- Add a test coverage badge to the readme.

## [7.0.0] 2026-09-05

### Breaking changes

- Depend on `rocketjob` ~> 7.0.
- Raise the minimum dependency versions: Ruby 3.2, Rails/`railties` 7.2.
- Replace Bootstrap 3.4.1 (EOL, unpatched carousel XSS CVE-2024-6484) with Bootstrap
  5.3.3. The layout, navbar, panels (now cards), forms, buttons, and utility classes
  were all ported to BS5 markup; the custom BS3 `row-offcanvas` sidebar and Glyphicons
  were dropped. Host apps with custom CSS targeting the old BS3 classes will need to
  update them.
- Replace rails-ujs with Turbo Drive. Every job/server/dirmon action link (pause,
  resume, abort, fail, retry, run_now, destroy, enable, disable, copy, replicate, stop)
  now uses `data-turbo-method`/`data-turbo-confirm` instead of `data-method`/
  `data-confirm`. Redirects following these actions now respond `303 See Other` so the
  browser doesn't replay a non-GET verb against the redirect target.
- Replace Selectize with tom-select. The `.selectize` CSS class is now `.tom-select`;
  host apps with custom styling targeting the old class will need to update it.
- Rebuild the vendored DataTables bundle on 2.3.8 with Bootstrap 5 styling, dropping
  JSZip, pdfmake, the Flash export button, and every other unused extension.
- Upgrade Font Awesome 5.0.6 -> 7.3.0. FA7 keeps every FA5 icon name as an alias, so
  existing `fas fa-*` classes continue to resolve.
- Drop the Sprockets `//= require` asset bundles (`application.css`/`application.js`)
  in favor of individually linked vendored files, for Propshaft compatibility. Verified
  end-to-end against the Sprockets-based dummy app; not yet verified against a real
  Propshaft host app.

### New features

- Support Rails 8.0 and 8.1, and Mongoid 9.1.
- Add a cosmic dark theme (navbar banner, links/buttons, state colors) across every
  page, including the sidebar and category/slice/exception views.
- Show the reason a job is throttled: the triggered throttle's `description:` is
  surfaced via new `throttled_by`/`throttled_at` fields on jobs.
- Make the access policy class configurable via
  `Config.access_policy_class` (a Class, or a String/Symbol that is constantized).
- Add a progress bar for batch job slices.
- Render Array/Hash job fields as a collapsible JSON tree instead of a flat dump.
- Add a "Show Workers" button to the batch job view.
- Improve failed batch record inspection and repair, including returning to the
  edited slice after saving or deleting a record.
- Add a Capybara + Cuprite system test suite (driven by the same vendored-Chrome
  binary used for manual visual verification) covering the job/server/dirmon action
  links end to end; this is the only test coverage that exercises the vendored JS
  (Turbo, DataTables, tom-select).

### Fixes

- Fix reflected XSS in flash messages: the flash partial no longer calls `html_safe`,
  so messages are auto-escaped and call sites no longer need to sanitize interpolated
  values themselves.
- Fix job edit forms discarding user input on a validation error; the form now
  re-renders with the submitted values alongside the error messages.
- Fix a Zeitwerk eager-load failure for `CSVJob` under CI.
- Fix numerous Bootstrap 5 migration regressions: zebra striping on list tables,
  DataTables toolbar whitespace, sidebar link stacking, detail-page section spacing,
  narrow content width, DataTable row stacking, and server collection-action buttons
  disappearing under DataTables 2.x.

### Documentation

- Add `CLAUDE.md`; refresh the README and drop references to the now-defunct
  `rocketjob_pro`/`rocketjob_enterprise` gems (their functionality moved into
  `rocketjob` itself).
- Document the headless-Chrome / Puppeteer visual verification workflow used to catch
  CSS/markup regressions that the test suite can't see.
- Point the gemspec URLs, the navbar brand link, and every documentation link at
  `https://rocketjob.reidmorrison.com/`; the Rocket Job documentation site has moved
  from `rocketjob.io`.

### Internal

- Raise test coverage from 89.1% to 95.9% (SimpleCov); add Solargraph for development.
- Enforce RuboCop in CI and apply safe and reviewed-unsafe autocorrections.
- Remove dead code: an unused datatable duration column and an unrouted dirmon action.
- Bump `actions/checkout` 4 -> 7 and `browser-actions/setup-chrome` 1 -> 2; add
  bundler-audit to CI.
- Expand the dummy app's seed data to exercise every Mission Control view, including
  large/nested Array and Hash fields, and make seeding idempotent.

## [6.0.6] 2021-11-30

- Use the fully qualified `RocketJobMissionControl::AccessPolicy` class name.

## [6.0.5] 2021-11-10

- Remove blank entries from Rails-converted arrays when using multi-select input.

## [6.0.4] 2021-11-04

- Make Dirmon Entry pages consistent with the Jobs pages.

## [6.0.3] 2021-10-12

- Fix duplicate screen elements in the datatable.
- Fix Array-type field handling (part 2).

## [6.0.2] 2021-09-20

- Fix Array-type fields and DirmonEntry error handling.

## [6.0.1] 2021-09-20

- Temporarily require `jquery-rails` and `turbolinks` pending a Webpack release.

## [6.0.0] 2021-08-25

- Upgrade Bootstrap to 3.4.1 (XSS fix) and jQuery 1 -> 3.5.1; drop `jquery-rails`.
- Fix reflected XSS: flash messages no longer output unsanitized `params[:id]`.
- Fix an XSS warning on the Dirmon Entry Name field.
- Use Amazing Print to render arbitrary field types.
- Allow non-authorized Rocket Job apps to edit jobs.
- Set the minimum supported Ruby version.

## [6.0.0.beta] 2021-06-30

- Support Rocket Job v6.
- Add cascading input/output category fields, including editing categories on Dirmon
  Entries.
- Move CI to GitHub Actions; change the `rails` dependency to `railties`.

## [5.0.1] 2021-02-03

- Support Rails 6.1 and Ruby 3.
- Switch to Amazing Print.
- Switch to a Mongoid patch against 7.2 instead of head.

## [5.0.0] 2020-05-07

- Upgrade to Rocket Job 5.2.0.
- Remove the `jquery-datatables-rails` dependency; vendor static JS/CSS assets.
- Add the ability to create a new Dirmon Entry from an existing instance.

## [5.0.0.beta1] 2020-04-05

- Add Rails 6 support, drop Rails 4.
- Slices now report `processing_record_number` (Rocket Job 5.2).
- Use events for managing individual servers.

## [4.3.0] 2020-01-15

- Use events for managing servers.
- Remove the `bootstrap-sass` dependency; vendor Bootstrap instead.

## [4.2.1] 2019-10-27

- Support Rocket Job v5.
- Update `bootstrap-sass` to fix an asset compile issue.

## [4.2.0] 2019-04-03

- Add a `record_count` column to the Running and Queued views.
- Fix test failures after a Rocket Job zombie-handling change.

## [4.1.0] 2019-02-08

- Add slice record editing: per-record edit buttons, line numbering, and a
  delete-line action.
- Add roles and RBAC fixes.
- Various UI, pagination, and flash-message fixes.

## [4.0.0] 2018-11-19

- Upgrade to Rocket Job v4.
- Only show the pause action when a job is pausable.

## [3.2.0] 2018-08-15

- Display jobs in the order they will be processed, most recent first.
- Prevent throttled jobs from displaying.
- Add access-policy role inheritance (`inherit_less_privilege_roles`).
- Convert to Font Awesome v5 and vendor its assets instead of using a CDN.

## [3.0.3] 2017-07-13

- Fix leaving out `false` values when showing a job or dirmon entry.

## [3.0.2] 2017-06-01

- Fix Dirmon Entry pattern updates not saving.
- Require Bootstrap's JS collapse plugin so the mobile menu works.

## [3.0.1] 2017-03-07

- Use Appraisal to manage Gemfiles across Rails/Mongoid versions.

## [3.0.0] 2017-03-02

- Convert views from Haml to ERB.
- Replace RSpec with Minitest across controllers, models, and helpers.
- Replace the dummy Rails app with a usable standalone app.

## [3.0.0.rc1] 2017-01-11

- Migrate to Mongoid.
- Rename Workers to Servers; adopt the new Server/ActiveWorker classes.
- Refactor queries and datatables.

## [2.1.1] 2016-07-06

- Escape search input strings (regex injection fix).
- Various Rails 4/5 compatibility fixes.

## [2.1.0] 2016-05-17

- Add an edit page for jobs, and action buttons on job listings.
- Add filter-controller tests for jobs, dirmon entries, and workers.

## [2.0.0] 2016-02-27

- Minor fixes following the 2.0.0 release candidates.

## [2.0.0.rc2] 2016-02-16

- Add a "run now" action for scheduled jobs.

## [2.0.0.rc1] 2016-02-15

- Support Rocket Job v2.
- Rewrite views on server-side DataTables (search/sort/pagination); add a sidebar,
  state icons, and split active-worker views by state.
- Add Hash property support; support JRuby tests.

## [1.2.4] 2015-10-25

- Remove Rocket Job Pro dependencies.
- Keep form params when loading dirmon properties.

## [1.2.3] 2015-10-14

- Fix selective JS issues.

## [1.2.2] 2015-09-28

- Support dynamic job/dirmon-entry properties based on job class and perform method.
- Only show slice failures if they exist.
- Allow Mission Control to work without `rails_semantic_logger`.

## [1.2.1] 2015-08-27

- Add a failures view with stack traces and pagination.
- Add zombie-worker styling and a `destroy_zombies` action; display last heartbeat.
- Add DirmonEntry `perform_method`/`archive_directory` fields; fix enable/disable
  state transitions.
- Add flash messages and confirmation prompts for state-change actions.

## [1.1.0] 2015-08-02

- Add the initial Dirmon UI.

## [1.0.0] 2015-07-30

- Initial release.
