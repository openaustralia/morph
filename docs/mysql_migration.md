# Moving MySQL to 8.4 for the new server

Tooling for #1588, part of #1579. It moves the MySQL 5.7 data to MySQL 8.4 with
`utf8mb4_unicode_ci` by a filtered dump of the retained `log_lines`, archives the
older `log_lines` to S3 for backfill after cutover, scrubs the restored copy on
the rehearsal server, and verifies the result. ADR 0003 records the decisions.

All of it lives on the `main2026` branch and runs on the new
(rehearsal) server, because it needs MySQL Shell 8.4 and Ruby 3.4. It reads the
old server's MySQL through a URL you supply, usually an SSH tunnel. Nothing in it
writes to the source.

## What is where

- `app/lib/morph/mysql_migration/` has the logic. `steps.rb` is what each rake
  task calls, and every step writes a JSON report with its elapsed time to
  `tmp/mysql_migration/` (or `MYSQL_MIGRATION_REPORT_DIR`).
- `lib/tasks/mysql_migration.rake` has the tasks.
- `spec/lib/morph/mysql_migration/` has the specs. MySQL Shell itself is not run
  by them, so the parts that run it are `# :nocov:` and listed in `TESTING.md`.

## Settings

Everything comes from environment variables. None has a default for the two
servers, and the tasks refuse to run if the target is the source.

The target can never be the live server. Every task refuses its address, and any
name that resolves to it. Through an SSH tunnel the live server looks like
`127.0.0.1`, so the restore, the backfill and the scrub also ask MySQL for its
machine's name (`SELECT @@hostname`) and refuse to write to anything but
`morph2026`. `target_guard.rb` has both checks. As a
further safeguard, give `MYSQL_MIGRATION_SOURCE_URL` a database user that cannot
write.

| Variable | Meaning |
| --- | --- |
| `MYSQL_MIGRATION_SOURCE_URL` | Old server, such as `mysql2://user:password@127.0.0.1:3307/morph` (through a tunnel) |
| `MYSQL_MIGRATION_TARGET_URL` | New MySQL 8.4 server and the database name to create |
| `MYSQL_MIGRATION_DUMP_DIR` | Local directory for the cutover dump. It must not exist yet |
| `MYSQL_MIGRATION_THREADS` | Dump and load threads (default 4) |
| `MYSQL_MIGRATION_BACKFILL_THREADS` | Threads for the backfill, the only throttle it has (default 1) |
| `MYSQL_MIGRATION_S3_BUCKET` | The archive bucket, such as `example-morph-migration-archive`. Required, no default. See "The archive bucket" below |
| `MYSQL_MIGRATION_S3_PREFIX` | Key prefix for the archive, such as `log_lines`. Required, no default |
| `MYSQL_MIGRATION_ARCHIVE_DIR` | Practice only: a local directory used instead of S3 |
| `MYSQL_MIGRATION_S3_REGION`, `_S3_PROFILE`, `_S3_ENDPOINT` | Optional: region such as `ap-southeast-2`, a named AWS profile that holds the archive's own credentials, and an endpoint override |
| `MYSQL_MIGRATION_SCRUB_BATCH_ROWS` | Primary key ids per scrub batch (default 50,000) |
| `MYSQL_MIGRATION_ARCHIVE_SLICE_ROWS` | Log line ids per archive slice (default 5,000,000) |
| `MYSQL_MIGRATION_ARCHIVE_MANIFEST` | Where the archive manifest is kept (default in the report directory) |
| `MORPH_REHEARSAL` | Must be exactly `true` for the scrub to run. See "What the infrastructure repository must provide" below |

The tasks load the Rails app, so the app must boot with its own database
settings. This was checked with the database missing in the test environment
only. If production mode objects to a database that does not exist yet, run
`rails db:create` first: `restore` then fixes its charset and collation.

The scripts given to MySQL Shell are Python, because Ubuntu's `mysql-shell`
package is built without JavaScript. Oracle's own builds have both.

Passwords reach MySQL Shell on stdin and the options go in a generated script
file, so no credential or long filter appears in a process list.

## The archive bucket

The archive goes to a separate bucket made for it, with its own credentials. It is
never the backup bucket, and the rehearsal server must not hold backup
credentials (#1567), because a rehearsal that wrote into the backup chains would
corrupt them.

- The bucket and prefix come from `MYSQL_MIGRATION_S3_BUCKET` and
  `MYSQL_MIGRATION_S3_PREFIX`. Neither has a default, and a task that needs them
  refuses to start without them.
- The credentials are the archive bucket's own. MySQL Shell reads them from the
  standard AWS environment variables (`AWS_ACCESS_KEY_ID` and
  `AWS_SECRET_ACCESS_KEY`, shown here as placeholders only) or from the profile
  named in `MYSQL_MIGRATION_S3_PROFILE`. This code never reads or stores them.
  Do not put them in the repository, in a report or in a command line.
- The rehearsal server's role may write and read only that bucket. In IAM terms
  that is `s3:ListBucket` on the bucket and `s3:GetObject`, `s3:PutObject` and
  `s3:AbortMultipartUpload` on its objects, and nothing else. This list has not
  been checked against MySQL Shell: confirm it on the first rehearsal dump.
- Delete the archive after the old Linode is deleted (#1601).

## What the infrastructure repository must provide

The roles and Terraform in the infrastructure repository (GitLab) need to match
these. The tasks expect exactly this:

- `MORPH_REHEARSAL=true` in the rehearsal host's `.env`. The name is exactly
  `MORPH_REHEARSAL` and the value exactly `true`: anything else, or the variable
  being absent, makes the scrub refuse. It must be removed at cutover together
  with `cron_enabled`, because the rehearsal server becomes production on the
  same disk (#1595). `SERVER_NAME` must be the rehearsal host name, such as
  `new.morph.io`: the scrub also refuses when it is `morph.io` or `www.morph.io`.
- The `mysql-shell` package, giving the `mysqlsh` command on the `PATH`. Ubuntu
  26.04 packages MySQL Shell 8.4.8 in universe (#1562), and the tasks were tried
  with 8.4.8, so install 8.4.x from that package and check the version with
  `mysqlsh --version`. The package name and version on 26.04 come from #1562 and
  have not been checked on a 26.04 host.
- `local_infile` left OFF in the MySQL 8.4 configuration file, always. The post-cutover
  backfill turns it on at runtime for each slot and off again afterwards (see
  "Why local_infile is handled this way" below), so the database user the
  backfill connects as needs the `SYSTEM_VARIABLES_ADMIN` privilege (or the
  deprecated `SUPER`). A MySQL restart puts the setting back to OFF.
- The archive bucket and its credentials, as above, and nothing for the backup bucket.

## Why local_infile is handled this way

`loadDump` loads with `LOAD DATA LOCAL INFILE`, so the global `local_infile` on
the target must be ON while it runs. MySQL 8.4 defaults it to OFF. MySQL Shell
does not turn it on or off itself: the MySQL Shell 8.4 documentation says only
that it "must be ON for the duration of the import", and the 8.4.8 source
(`load_dump_options.cc`) checks `SHOW GLOBAL VARIABLES LIKE 'local_infile'` and
stops with "local_infile disabled in server" if it is OFF. So the backfill does
it, with `SET GLOBAL`, which the MySQL 8.4 reference ("System variable
privileges") says needs the `SYSTEM_VARIABLES_ADMIN` privilege or the deprecated
`SUPER`. It uses `SET GLOBAL`, not `SET PERSIST`, so nothing is written to
`mysqld-auto.cnf` and a restart always returns the setting to the configuration
file's OFF. Before turning it on the task checks the privilege by setting the
variable to the value it already has, which changes nothing. The setting is
global, so it is on for every connection while a slot runs, which is why it is
kept to the nightly slot.

## Practising from a backup

Use a nightly backup for the first practice run, not the live server. The dump
briefly locks the whole database and may read all of `log_lines`, and the
upgrade checker may check every table. A backup also does not change, so
`verify` can match exactly. It cannot show how long the dump takes on the live
server.

1. Check the new server has room for the compressed backup, a full copy of the
   database in MySQL 5.7, the dump, and the restored copy with its binary logs.
2. Copy the newest `morph.*.sql.zst` file from `/backups/mysql` on the live
   server to the new one (3.9 GB in January 2027). Keep it readable by root only.
3. On the new server, start a temporary MySQL 5.7 and load the backup:

   ```sh
   read -rs MYSQL_ROOT_PASSWORD && export MYSQL_ROOT_PASSWORD   # make one up
   docker run -d --name practice-source -p 127.0.0.1:3307:3306 \
     -v practice-source:/var/lib/mysql \
     -e MYSQL_ROOT_PASSWORD -e MYSQL_DATABASE=morph mysql:5.7.33
   docker logs practice-source 2>&1 | grep 'socket.*port: 3306'   # repeat until it prints a line
   zstd -dc BACKUP_FILE | docker exec -i practice-source \
     sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot morph'
   ```

4. Set `MYSQL_MIGRATION_SOURCE_URL` to
   `mysql2://root:PASSWORD@127.0.0.1:3307/morph`, then follow the
   order of work below. Use `MYSQL_MIGRATION_ARCHIVE_DIR` if there is no archive
   bucket yet.
5. Afterwards, delete the real data, as below.

## Deleting the real data after a practice run

The scrub only changes the restored database. Real emails, tokens and secrets
are still in the files around it. Once `verify` and `scrub` have both passed, on
the new server:

- delete the dump in `MYSQL_MIGRATION_DUMP_DIR`
- delete the backup file, if you practised from one, and any copy on your own
  computer, then `docker rm -f practice-source` and
  `docker volume rm practice-source`
- delete the practice archive in `MYSQL_MIGRATION_ARCHIVE_DIR`, if you used one
- clear MySQL's binary logs, which are on by default in 8.4 and hold everything
  the restore loaded: `RESET BINARY LOGS AND GTIDS` in `mysql` as root

Check you are on `morph2026` first. Never do this on the live server.

## Order of work

1. `rake mysql_migration:check_source` runs MySQL Shell's upgrade checker for
   8.4 against the source and fails on errors in the data. Errors about the
   source server's own variables are recorded, not blocking: `default_authentication_plugin`
   is always an error on 5.7, and this is a dump and restore into a fresh server.
   Some checks need the server's configuration file and are listed as not run.
2. `rake mysql_migration:archive_log_lines` archives `log_lines` to S3 in slices
   of ids, days ahead. Each slice is its own MySQL Shell dump, taken without the
   global read lock because the rows are immutable. It can be stopped and started
   again: finished slices are in the manifest and are skipped. If a slice fails
   part way, delete its S3 prefix (named in the error) before running again,
   because MySQL Shell cannot resume a dump. The archive covers every id up to
   the highest at the time, retained rows included. That overlaps the cutover
   dump on purpose, so there is no gap, and the load replaces rows by id.
   **Always run it once more in the window**, after the freeze and before the dump.
   It only adds the lines written since the last run. Without it, a run that was
   still going when the archive finished could have lines in neither the archive nor
   the dump.
3. In the window: `rake mysql_migration:dump` writes every table, with
   `log_lines` filtered to runs created in the last 30 days plus each scraper's
   last 3 successful and last 3 unsuccessful runs (the rule of
   `Scraper#trim_log_lines`). The ids are written into the filter as literals, to
   a file in the report directory as well. The dump is consistent.
4. `rake mysql_migration:restore` creates the database as `utf8mb4_unicode_ci`,
   loads production's own DDL, converts the still-empty tables, then loads the
   data. It refuses a database that already has tables, so if it stops part way,
   drop the half-filled database on the new server and run it again from the start.
   The restore does not
   change `local_infile`: `loadDump` needs it ON, and the restore warns if it is
   OFF, so turn it on by hand with `SET GLOBAL local_infile = 1` before a restore
   and off with `SET GLOBAL local_infile = 0` after.
5. `rake mysql_migration:verify` compares source and target and records the
   time. Run it before the scrub. It reads the `log_lines` filter the dump
   recorded (`log_lines_where.sql` in the report directory) rather than working
   it out again, because the 30-day cutoff moves on while the restore runs. It reports row counts, a value hash per table
   (whole for tables up to 500,000 rows, a fixed sample of ids above that),
   whether every collation is `utf8mb4_unicode_ci`, and whether the target's
   `AUTO_INCREMENT` is above the source's highest id. It exits non-zero on any
   difference. A live source keeps changing, so only a source that is frozen
   (the cutover window) can match exactly.
6. Rehearsal only: `rake mysql_migration:scrub` makes the restored copy unable
   to contact real people or services:
   - `owners.email` becomes `owner-<id>@example.invalid`
   - `owners.stripe_customer_id` and `owners.stripe_subscription_id` are cleared, so
     changing a plan can never reach a real person's subscription
   - `owners.access_token` and `owners.remember_token` are cleared, and each
     `owners.api_key` becomes a distinct random key (a NULL key would match an API
     request that sends no key)
   - each `webhooks.url` becomes a distinct placeholder URL
   - every `variables.value`, which may hold a scraper's secret, becomes the one
     placeholder `scrubbed-for-rehearsal`, so a rehearsal scraper can never present a
     real secret to a third-party service
   - each `email_suppressions.address` becomes `suppressed-<id>@example.invalid`, and each
     `email_suppressions.reply_excerpt` becomes the fixed text `Reply text removed for rehearsal`
   - every IP address column becomes `192.0.2.1`, from the documentation range
     (RFC 5737). Empty values stay empty. From `db/schema.rb`, the columns are
     `owners.current_sign_in_ip`, `owners.last_sign_in_ip` and `runs.ip_address`.
     A spec fails if a migration adds a column with `ip` in its name that the
     scrub does not cover

   It refuses unless `MORPH_REHEARSAL` is `true`, and refuses when `SERVER_NAME` is
   `morph.io`. It then checks that no real value remains and fails if one does.
   `rake mysql_migration:verify_scrub` runs the same check on its own and changes
   nothing. API keys are random after the scrub, so that check can only report a
   missing key. The scrub is not part of the cutover and is outside the 4-hour timing.

   The free-text and profile columns are scrubbed too, each with fixed text of the
   same type (empty values, NULL or an empty string, stay as they are):

   | Column | Becomes |
   | --- | --- |
   | `log_lines.text` | `Log output removed for rehearsal` |
   | `api_queries.query` | `Query removed for rehearsal` |
   | `domains.meta`, `domains.title` | `Description removed for rehearsal`, `Title removed for rehearsal` |
   | `active_admin_comments.body` | `Comment removed for rehearsal` |
   | `owners.name`, `owners.company`, `owners.location` | `Scrubbed owner`, `Scrubbed company`, `Scrubbed location` |
   | `owners.blog`, `owners.gravatar_url` | `https://example.invalid/`, `https://example.invalid/gravatar.png` |
   | `owners.nickname` | `owner-<id>`, which is distinct because `friendly_id` finds an owner by nickname |

   None of these has a JSON or format constraint. The placeholders fit their columns
   and none is NULL, and a spec checks both. Because `owners.nickname` changes
   while `scrapers.full_name` does not, rehearsal pages for restored scrapers may
   not line up with their owners. The rehearsal runs only test scrapers from a test
   GitHub account (#1567), and signing in refreshes the nickname.

   `log_lines` is about 111 GB, so no table is updated in one statement. Each is
   walked in ranges of primary keys (`MYSQL_MIGRATION_SCRUB_BATCH_ROWS`, default
   50,000), each range is one short transaction with a small undo log, and each
   range is checked as soon as it is updated, while its pages are cached. The last
   finished id is written to `scrub-progress.json` in the report directory, so an
   interrupted scrub carries on where it stopped, and the restore removes that file
   because a fresh restore starts over. Progress prints every 10 seconds, and the
   report records the seconds each table took. The dry runs record the real time. On
   the retained 2% of `log_lines` this is quick. If the whole archive has been
   backfilled first, the scrub reads all 111 GB, so expect it to take hours. To
   practise the backfill, run it before the scrub: the archive holds real log
   lines, so the backfill refuses a database that has been scrubbed.
   `verify_scrub` walks the same ranges again, so it takes about as long.
7. After cutover: `rake mysql_migration:backfill_log_lines` loads the archive
   into the existing table, one slice at a time. Each run is one nightly slot: run
   it in the off-peak window and stop it in the morning, because progress files let
   it resume and re-loading a slice is harmless. A fresh restore
   deletes those progress files, so a practice backfill cannot make the real one
   skip slices. Copy the manifest from the machine
   that made the archive first. For the length of the run it turns `local_infile`
   on with `SET GLOBAL local_infile = 1`, and it turns it off again with
   `SET GLOBAL local_infile = 0` when the run ends, whether it finishes, fails or is
   interrupted (`Ctrl-C` or a termination signal). If the database user cannot set it, the
   task stops before loading anything and names the privilege. If the process is
   killed outright, or MySQL restarts, the setting is off again at the restart,
   and the next slot turns it on afresh. If turning it off fails, the task says
   so loudly: run `SET GLOBAL local_infile = 0` by hand. A dry run
   (`DRY_RUN=1`) never changes the setting: it runs MySQL Shell's dry run if
   `local_infile` is already ON, and otherwise says that it did not try the load.
   When the backfill is done, `VERIFY_SCOPE=backfill rake mysql_migration:verify`
   checks each archived id range holds the row count recorded when it was archived
   (the old server is stopped by then, so it needs only the target), and
   `rake mysql_migration:checksums` before and after a re-run (`BASELINE=` the
   earlier report) shows that a re-run changes nothing.

`DRY_RUN=1` on the dump, archive, restore and backfill tasks passes MySQL Shell's
`dryRun`, which checks the options without writing. Run each with it first.

## What has been tried

On a laptop, with a few dozen rows of fictional data, MySQL 5.7.33 and 8.4.13 in
Docker and MySQL Shell 8.4.8, every task ran end to end except the S3 part (a
local directory stood in through `MYSQL_MIGRATION_ARCHIVE_DIR`). That showed:

- MySQL Shell accepts the `where` filter on a 5.7 source, and the password on stdin works
- the restore ends with every table and column `utf8mb4_unicode_ci`, and `verify` passes
- `loadDump` with `loadDdl: false` into a populated 8.4 table, over rows that
  overlap the cutover dump, ends with the right count, and loading again with
  the progress files cleared changes nothing
- the scrub refuses without `MORPH_REHEARSAL=true` and works with it

## Not yet proved

Everything below needs the rehearsal server and real data, and is listed as
unchecked on the pull request:

- The archive and backfill against S3 itself
- The size of the filter with real data (at most about 67,000 literal ids, from 11,127 scrapers with 6 kept runs each), and the
  time for the dump, the load and `verify` on 117 GB, set against the 4-hour bar
- That the database user has `SYSTEM_VARIABLES_ADMIN` (or `SUPER`) on the real target, and the other privileges `loadDump` needs
- The backfill's effect on web and scraper latency, and the thread count to use
