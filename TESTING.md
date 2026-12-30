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




