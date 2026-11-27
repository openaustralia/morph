TESTING
=======

If you're running guard (see the "Guard Livereload" section in `docs/development.md`) the tests will also automatically run when you change a file.

By default, RSpec will skip tests that have been tagged as being slow.
To change this behaviour, add the following to your `.env`:

    RUN_SLOW_TESTS=1

By default, RSpec will run certain tests against a running Docker server.
The GitHub actions exclude these tests.
These tests are quite slow, but not have been tagged as slow.
To stop Rspec from running these tests, add the following to your `.env`:

    DONT_RUN_DOCKER_TESTS=1

Github integration requires "config/morph-github-app.private-key.pem" to be present (see "Creating GitHub application" in `docs/development.md`)
You can force the test to be excluded by setting

    DONT_RUN_GITHUB_TESTS=1

`make test` runs what CI runs, and `make all-tests` runs everything, both in the web container. See "Running the
tests" in `AGENTS.md`.

    make test

Manual Tests
------------    

Tests that require a lot of setup have been left for manual testing.
Search for `# :nocov:` in the code to find code that needs manual testing.
This includes:

### Create a new repository

### Run the new repository through the pipeline

- Run the scraper
- Check that it creates records
- Check you can see the log output

### Delete the scraper

### Check you can readd the scraper from the list of repos on your account

### app:backup and app:restore rake tasks

Testing restore is too hard to automate. 

### MySQL migration tasks (`mysql_migration:*`)

The specs cover everything except running MySQL Shell (`Morph::MysqlMigration::Shell#run`, marked
`# :nocov:`), because it needs `mysqlsh` 8.4 and two servers. Test it on the rehearsal server, following
`docs/mysql_migration.md`, with `DRY_RUN=1` first:

- `check_source`: reports no errors for 8.4 against a copy of production
- `dump`: the `where` filter on `log_lines` is accepted and the dump holds only the retained rows
- `archive_log_lines`: slices appear under the S3 prefix and a second run skips them
- `restore`: the database ends up `utf8mb4_unicode_ci` throughout, including the four-byte rows
- `backfill_log_lines`: archived rows load into the populated table, and a re-run changes nothing. With `local_infile` OFF in the configuration file, check that it is ON while a slot runs (`SELECT @@GLOBAL.local_infile` from a second session) and OFF after it ends, after Ctrl-C, and after killing the process (a MySQL restart also resets it). With a user that lacks `SYSTEM_VARIABLES_ADMIN`, check the task stops before loading and names the privilege
- `verify`: passes on a frozen source, and records the elapsed time against the 4-hour bar

### Rehearsal deploy and smoke test (new.morph.io)

The `rehearsal` Capistrano stage deploys over ssh to a real server, so no automated test covers the deploy itself.
After each `cap rehearsal deploy`, work through `docs/rehearsal-smoke-test.md`, which runs with read-only mode on apart from one documented exception for the throwaway test scraper.
The rehearsal stage skips `deploy:fix_queue_run_inconsistencies` and pushes no deploy tags, so check after a deploy that no scraper run started and no `rehearsal_*` tag appeared on origin.
The `lib/capistrano/tasks/scrapers_data_dir.cap` task links `shared/db/scrapers` to the single data directory (`/srv/www/data/scrapers`) and has to be tried on the server: on the first deploy `readlink /srv/www/rehearsal/shared/db/scrapers` prints that path; a second deploy changes nothing; and it stops with a message, touching nothing, if `shared/db/scrapers` is already a real directory or the data directory is missing.
The stage is retired at cutover.

### Error reporting to Sentry

Automated tests only cover the SDK staying quiet when `SENTRY_DSN` is unset.
That an event actually arrives needs a real DSN: with `SENTRY_DSN` set, run
`bundle exec rails runner 'Sentry.capture_message("morph.io Sentry test")'`
and check the event appears in the Sentry project.





### SQLite copy and Elasticsearch reindex (#1589)

The specs drive the rsync runner and Elasticsearch with doubles, plus one real
copy between temporary directories. These need real servers, so they run on the
rehearsal server and are recorded with each dry run. The commands are in
`docs/sqlite_and_search_migration.md`.

- Run `app:sqlite_migration:bulk` from the old server to the rehearsal
  server's shared data directory (for example `/srv/www/data/scrapers`), and record the elapsed time and transfer speed it prints.
  Run it again and check it only transfers what changed.
- Run `app:sqlite_migration:delta` with `DELETE=1 MAX_DELETE=N` after a change and a
  deletion on the source, then compare the two file listings with
  `app:sqlite_migration:verify`.
- Run `app:search_migration:reindex` against Elasticsearch 8.19 and check the
  counts match, then search for a scraper and a person on the site.
