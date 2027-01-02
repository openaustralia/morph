# Cutover runbook: move morph.io to the new server

This runbook is the step-by-step plan for the day morph.io and help.morph.io move from the Ubuntu 16.04 Linode (the old server) to the Ubuntu 26.04 Linode (the new server). It is written for #1592, part of the spec in #1579.

It links to the decisions instead of restating them. The map [#1557](https://github.com/openaustralia/morph/issues/1557) lists every closed decision ticket. Where a closed ticket holds more detail than this file, the closed ticket wins, and this file is what needs fixing. The spec [#1579](https://github.com/openaustralia/morph/issues/1579) and the resolution on [#1573](https://github.com/openaustralia/morph/issues/1573) were amended on 2026-11-27, and this runbook follows those amendments. It was last checked against the code on 1 January 2027, during the first practice run ([#1590](https://github.com/openaustralia/morph/issues/1590)).

## How to read this runbook

Every step has an **Action** (what to do, with no one named) and a **Check** (what proves it worked). Steps that can be undone say where. Four rollback points, R0 to R3, are marked in the sequence, and the [rollback section](#rollback) says what each one costs.

Claims are marked so nobody mistakes a guess for a fact:

- **Verified** means checked against this repository on the date in the [status section](#status-of-claims-in-this-runbook).
- **From #NNNN** means taken from a decision ticket or the spec and not checkable from this repository, because it lives in the infrastructure repository (on GitLab), in [Terraform](https://developer.hashicorp.com/terraform) or in a person's account.
- **Inferred** means this runbook joined the dots and no ticket says it. Confirm it in a dry run.

Public repository rules apply. Do not put credentials, IP addresses, the announcement text or anyone's name or availability in this file. The new scraper IP address goes in the announcement, which is approved separately and is not committed ([#1576](https://github.com/openaustralia/morph/issues/1576)).

## Terms

- **Window**: the announced maintenance period. It starts after the 10:00 AEDT cron and runs for the second dry run's measured time plus 50% ([#1576](https://github.com/openaustralia/morph/issues/1576)).
- **New server**: the Ubuntu 26.04 Linode. It runs the **rehearsal stage** for the dry runs, then the production stage from cutover. The glossary defines the rehearsal stage and says morph.io has no staging environment ([GLOSSARY.md](../../GLOSSARY.md)).
- **Data directory**: the one directory, outside both the rehearsal and the production stage, that holds the SQLite scraper data (for example `/srv/www/data/scrapers`; the real path is set by the roles in the infrastructure repository). Each stage's `shared/db/scrapers` is a link to it, so the data is never copied twice ([#1579](https://github.com/openaustralia/morph/issues/1579) as amended). The bulk copy, the final delta and the retirement of the rehearsal stage all use it, see steps 2, 3 and 7.
- **Scrub**: `rake mysql_migration:scrub`, run after every practice restore so the rehearsal stage holds no real emails, tokens, secrets or log text. [`docs/mysql_migration.md`](../mysql_migration.md) lists what it changes. It is never run at cutover, refuses to run on the production stage, and is not counted in the 4-hour limit ([#1567](https://github.com/openaustralia/morph/issues/1567)).
- **Read-only mode**: `SiteSetting.read_only_mode`. It blocks people from creating, editing or deleting scrapers and from resetting API keys. It does **not** stop scraper runs that are already queued or running, which is why the freeze also turns cron off and drains the queue ([#1569](https://github.com/openaustralia/morph/issues/1569)). Verified in [`app/models/site_setting.rb`](../../app/models/site_setting.rb), `app/abilities/` and [`app/workers/scraper_auto_run_worker.rb`](../../app/workers/scraper_auto_run_worker.rb). The setting is stored in the database, so loading a dump also brings the old server's setting. It does not yet refuse sign-ups, see [writes during the window](#writes-during-the-window).
- **Smoke test**: the checklist in [`docs/rehearsal-smoke-test.md`](../rehearsal-smoke-test.md). Step 4 lists only what is different at cutover.

## Writes during the window

Nothing may be written on the old server after the final dump starts, because anything written there afterwards never reaches the new server. These controls hold that line:

| Control | Where | Status |
| --- | --- | --- |
| Site read-only mode on | old server | Verified to exist. Blocks scraper and API-key changes only |
| Site read-only mode also refuses new sign-ups | old and new server | **Not built yet** (checked 1 January 2027 on `main` and `main2026`). It has to be deployed to the old server too. See the gates |
| Discourse read-only mode on from the start of the final dump | Discourse | From #1579. Mechanism unverified here |
| Cron stopped by hand | old server | See step 1. The old server is not in the infrastructure repository, so `cron_enabled` does not control it |
| `scraper` and `default` queues drained, workers stopped | old server | Verified queue names, see step 1 |

Why the sign-up refusal matters: read-only mode does not stop GitHub sign-in today. `User.find_for_github_oauth` creates or updates a user, and no controller other than the API run endpoint checks read-only mode (verified in [`app/models/user.rb`](../../app/models/user.rb) and the controllers). Without the change, an account created on the old server after the final dump is lost, and one created on the new server after the flip is lost on rollback (R2).

Two small things are still written in read-only mode: the log of API requests, and the GitHub token and profile details saved each time someone signs in. Any written on the old server after the dump, or on the new server before a rollback, are lost. This runbook accepts that, because a token is saved again at the next sign-in.

The only writes allowed on the new server before the flip are the throwaway test scraper and the test account sign-in from the smoke test, the one documented exception in step 4. They are deleted before the flip.

## Go and no-go gates before the window

Do not announce a date until the first group is true, and do not start the window until all of them are true. Each is a check, not a step.

**Before announcing**

- [ ] The second full dry run finished every in-window step in 4 hours or less ([#1569](https://github.com/openaustralia/morph/issues/1569)). The dry runs include the first deploy into an empty stage directory and time it (see step 2).
- [ ] A restic restore drill passed on the rehearsal stage against a **throwaway** restic repository, with its own repository and password. Restore a sample of SQLite files and the latest MySQL dump, load the dump into MySQL, and check row counts ([#1574](https://github.com/openaustralia/morph/issues/1574), as amended in [#1579](https://github.com/openaustralia/morph/issues/1579)). Never use the production repository or credentials for this. They do not exist on the rehearsal stage and are used only from cutover night. The throwaway repository's location is not specified, so keep it clearly separate from the production backup bucket and delete it after the drill (inferred).
- [ ] Each dry-run restore was followed by the [scrub](#terms) with its full scope, and the time of the batched `log_lines` scrub was recorded in the dry runs. The scrub is never run at cutover.
- [ ] The Discourse trial restore on the new server passed ([#1563](https://github.com/openaustralia/morph/issues/1563), [#1569](https://github.com/openaustralia/morph/issues/1569)).
- [ ] The full `log_lines` archive restored on the rehearsal stage and a re-run of the load changed nothing ([#1601](https://github.com/openaustralia/morph/issues/1601)).
- [ ] The rehearsal checks in [#1600](https://github.com/openaustralia/morph/issues/1600) passed, including the container-to-host exposure check that decision left open.
- [ ] The read-only notice that shows to **all** visitors is deployed to the old server. The code is done ([#1582](https://github.com/openaustralia/morph/issues/1582), on both `main` and `main2026`), so this is only a check that it is live.
- [ ] The code change that makes read-only mode refuse new sign-ups is built and deployed to the old server (**not built yet**, see [writes during the window](#writes-during-the-window)), so the announcement can say why.
- [ ] The announcement text is approved, with the date, window length and new scraper address in it ([#1576](https://github.com/openaustralia/morph/issues/1576)). Not committed here.
- [ ] There is a place to announce it that people can read. `help.morph.io` has redirected to the OAF contact page since November 2026, so a pinned forum topic cannot be seen until the forum is back at the end of the window.

**Before the window**

- [ ] The announcement went out about two weeks ahead, with a reminder the day before ([#1576](https://github.com/openaustralia/morph/issues/1576)). Window day is Tuesday to Thursday.
- [ ] The people who run the cutover and a second person to review rollback (inferred, no ticket asks for this) are free for the whole window. (Availability is held outside this repository.)
- [ ] Bulk [rsync](https://rsync.samba.org) of the SQLite files and scraper repositories has been repeated recently, and the `log_lines` archive is in S3 ([#1569](https://github.com/openaustralia/morph/issues/1569)). The bulk copy goes into the [data directory](#terms), which every stage links to, so there is no second copy under `/srv/www/production/shared` ([#1579](https://github.com/openaustralia/morph/issues/1579) as amended). The roles create the data directory, `/srv/www/data/scrapers`, and the link from each stage. The copy tasks are in [#1617](https://github.com/openaustralia/morph/pull/1617), which is not merged, and the S3 bucket for the archive does not exist yet.
- [ ] Certificates are issued on the new server for `morph.io`, `www`, `api`, `faye`, `help` and `discuss` ([#1573](https://github.com/openaustralia/morph/issues/1573)). **This needs an infrastructure change first.** The decision was to prove we own the names through Cloudflare DNS, but the `morph` role still does it over HTTP, which cannot work for these names while they point at the old server. Without the change, provisioning in step 2 fails inside the window. Check `www` and `discuss` are in the role's list too: by default it has only `morph.io`, `api`, `faye` and `help`.
- [ ] The Terraform merge request that points the `morph.io` A record at the new instance is written and reviewed, not applied ([#1573](https://github.com/openaustralia/morph/issues/1573)). Every other name is a CNAME to `morph.io` and the TTL is already 300 seconds, so no TTL lowering is needed (from #1573, read 2026-10-20). Re-check the TTL on the day.
- [ ] A second Terraform merge request that reverts that change is written and reviewed, and **kept unmerged** ([#1579](https://github.com/openaustralia/morph/issues/1579)). Rollback until the site opens is merging and applying this merge request.
- [ ] `SHOW GLOBAL VARIABLES LIKE 'local_infile';` on the new server shows `OFF` once it is provisioned as production. It is `ON` for the rehearsal stage. Step 3 turns it on by hand for the restore only, and the backfill in step 8 turns it on and off itself.
- [ ] The new server can read the old server's MySQL, through an SSH tunnel and a MySQL login that cannot write, and this has been tested ([`docs/mysql_migration.md`](../mysql_migration.md), "Settings").
- [ ] The new server has room for the dump, the restored database and MySQL's binary logs, and everything left from the practice runs is deleted.
- [ ] Elastic's support matrix has been rechecked for Ubuntu 26.04, with the Docker fallback ready if it still does not list it ([#1569](https://github.com/openaustralia/morph/issues/1569), third comment).
- [ ] The human-only access is in place: Linode and its API token, the Cloudflare token for certificates, Sentry production DSN, restic storage credentials ([#1577](https://github.com/openaustralia/morph/issues/1577)). Credentials stay in the vault. The production restic repository and credentials are used only from cutover night and are not installed on the rehearsal stage.
- [ ] A test GitHub account and test scrapers exist for the smoke test ([#1567](https://github.com/openaustralia/morph/issues/1567)).
- [ ] The cutover merge is prepared and **not merged**: a branch cut from `main2026` that removes Honeybadger and adds `config/deploy/production.rb`, as a pull request into `main` with CI green ([step 2](#2-cutover-merge-and-first-production-deploy)). Neither `main` nor `main2026` has a production stage for the new server before it merges.
- [ ] The infrastructure merge request that switches `host_vars/morph2026.yml` to production is written and reviewed, and **not merged** (step 2, action 2).
- [ ] The three scraper pull requests that need `heroku-24` are approved and **not merged**, because the old server cannot run that platform: [Brimbank](https://github.com/planningalerts-scrapers/Brimbank_City_Council/pull/7), [Northern Territory](https://github.com/planningalerts-scrapers/northern_territory/pull/6) and [Victorian liquor](https://github.com/planningalerts-scrapers/victorian_liquor/pull/11).

## Sequence at a glance

| Step | What happens | Rollback point |
| --- | --- | --- |
| 1 | Window opens after the 10:00 AEDT cron; read-only mode on, old cron off, queue drained | R1 |
| 2 | Cutover merge, then the first `production` deploy to `/srv/www/production` | R0 |
| 3 | Discourse read-only; final SQLite delta, last `log_lines` archive top-up, MySQL dump, restore, verify and migrations, Discourse restore, reindex, production settings | R1 |
| 4 | Smoke test the new server through a hosts override | R1 |
| 5 | Terraform DNS flip, still read-only | R2 |
| 6 | Open the site, turn cron on at the new server, run `auto_run_scrapers` once, Discourse out of read-only mode | R3 (point of no return) |
| 7 | Retire the rehearsal stage once the site is open and stable | none |
| 8 | After the window: power off the old server, backfill, backups, decommission | none |

## In the window

The window starts after the 10:00 AEDT cron has run ([#1573](https://github.com/openaustralia/morph/issues/1573)). Keep a written log with a time against each step (inferred, no ticket asks for this). The log feeds the next retrospective and the "finished" post.

### 1. Freeze the old server

Action, in this order:

1. Turn on read-only mode, from the **Go into site-wide read-only mode** button on the admin dashboard ([`app/admin/dashboard.rb`](../../app/admin/dashboard.rb), verified), or `SiteSetting.read_only_mode = true` in a Rails console. Don't use `toggle_read_only_mode!`, which would turn it off again if it was already on.
2. Stop cron on the old server, as root: `systemctl disable --now cron`. Re-running its old provisioning would not do it, because that skips the cron tasks when they are switched off and leaves the existing entries in place. This stops every scheduled job there, including `auto_run_scrapers`, `send_alerts`, `stop_long_running_scrapers` and the backups, and keeps them off if the server restarts. Not yet tried.
3. Drain **both** queues, `scraper` and `default`: wait for queued and running jobs to finish. Scrapers that finish now put webhook deliveries on `default`, so check it last. The dashboard is at `/admin/jobs`. `ScraperAutoRunWorker` jobs are scheduled up to 24 hours ahead. In read-only mode they raise an error and go to the retry set, which is not carried across ([#1573](https://github.com/openaustralia/morph/issues/1573)), so expect some errors in Sidekiq and Sentry. On the old server a run that finds no free slot also goes to the retry set, so look there for `RunWorker` jobs as well.
4. Let running containers finish, or stop them, and resolve any Run whose job is in the scheduled or retry set. Redis is not carried across but the Run rows are, and `Scraper#runnable?` is false while a scraper's last Run is unfinished (verified in [`app/models/scraper.rb`](../../app/models/scraper.rb)), so a leftover unfinished Run would block that scraper's manual and automatic runs on the new server (inferred from the code, not tested). Do this before the final dump in step 3. List containers with `Morph::DockerUtils.running_containers` in a console (verified) or `docker ps`.
5. Stop the workers, as root: `systemctl stop morph.target`. Check that the site still loads, because it is served by nginx, not by that target.
6. Post the "started" update, using the approved text, in the same places as the announcement ([#1576](https://github.com/openaustralia/morph/issues/1576)).

Do **not** touch or flush the old server's Redis. It holds the schedule that rollback restores ([#1573](https://github.com/openaustralia/morph/issues/1573)).

Check: the banner shows to a signed-out visitor; no scraper containers are running; no unfinished Runs remain (`Morph::Emergency.find_all_unfinished_runs_attached_to_scrapers` in a console returns nothing, verified to exist in [`app/lib/morph/emergency.rb`](../../app/lib/morph/emergency.rb)); the `scraper` and `default` queues are empty; signing in with a GitHub account that has never used morph.io is refused (this depends on the sign-up change in the gates); `systemctl is-active cron morph.target` prints `inactive` twice.

Rollback point R1, on the old server: `systemctl enable --now cron`, `systemctl start morph.target`, then turn read-only mode off. No DNS change is needed because DNS has not moved. Post a "change of plan" note where the announcement went.

### 2. Cutover merge and first production deploy

Settled in review: the cutover merge lands at the **start of the window**, after the 10:00 AEDT cron, and the first `production` deploy runs straight after it. Before that merge, `main` has only the old server's `production` stage and `main2026` has none ([decision](#decisions-settled-while-writing-this-runbook)).

Start this step as soon as read-only mode is on (step 1, action 1). The deploy does not touch the old server, so step 1's drain and this step's deploy run side by side, and step 3 starts when both are finished (inferred, to save window time).

There is no rename of the rehearsal stage. The first `production` deploy goes straight to `/srv/www/production` on the new server ([#1579](https://github.com/openaustralia/morph/issues/1579), [#1595](https://github.com/openaustralia/morph/issues/1595) as amended).

**The production stage file.** `config/deploy/production.rb` names the new server by its own hostname and never by `morph.io`, the old server's name or its IP address, so the old server can never receive a deploy of the Ruby 3.4 code. The only name of its own that the new server has is `new.morph.io`, so the file uses that, and step 7 keeps that DNS record until the old server is deleted.

Copy the settings from [`config/deploy/rehearsal.rb`](../../config/deploy/rehearsal.rb): rbenv and its Ruby version, `deploy_to` (`/srv/www/production`) and `scrapers_data_dir` (`/srv/www/data/scrapers`). Without them the deploy uses the old RVM, Ruby 3.0.7 and `/var/www` defaults in `config/deploy.rb`. Keep `:fix_queue_run_inconsistencies` set to `false` too, at least for this first deploy. Otherwise the deploy re-queues every unfinished run in the database and could start real scrapers before the data has moved.

**Cost.** A first deploy into an empty stage directory has no cached bundle or compiled assets, so it runs a full `bundle install` and a full asset precompile inside the window. The Capfile requires `capistrano/bundler` and `capistrano/rails/assets` (verified in the `Capfile`), and the deploy also runs `app:update_docker_images` through `deploy:docker` (verified in [`config/deploy.rb`](../../config/deploy.rb)). That time is not measured yet. The second practice run should time a deploy into an empty stage directory, because it counts against the 4-hour bar.

Action:

1. Merge the prepared cutover branch to `main` (see the gates). It adds the stage file above and removes Honeybadger ([#1574](https://github.com/openaustralia/morph/issues/1574), [#1575](https://github.com/openaustralia/morph/issues/1575)). What is left of Honeybadger on `main2026` is the gem and its comments in `Gemfile`, `Gemfile.lock`, the key in `.github/workflows/ruby.yml`, and a comment in `config/initializers/sentry.rb`. Sentry must be the only error tracker from the first day ([#1474](https://github.com/openaustralia/morph/issues/1474)).
2. Provision the production stage: merge the infrastructure change to `host_vars/morph2026.yml` and run `make apply-morph`. It sets `morph_stage: production`, `morph_server_name: morph.io` and `morph_help_server_name: help.morph.io`, removes the two rehearsal lines that blank `morph_extra_names` and `morph_faye_server_name`, and leaves `cron_enabled: false`. Changing the stage also turns off basic auth, the mail sink, `MORPH_REHEARSAL` and `local_infile` by itself. From here the app is set up to send real email, so it must stay stopped until step 3 says to start it.
3. Run the first deploy: `cap production deploy`, which writes to `/srv/www/production`. The deploy also runs migrations (`capistrano/rails/migrations`, verified in the `Capfile`) and restarts `morph.target` (`foreman:restart`). At this point the new server's database holds whatever the last dry run left, not the final data.
4. Stop nginx and `morph.target` on the new server again straight after the deploy, because the deploy starts them, and clear its Redis. They stay stopped until the end of step 3.

Check:

- The stage file names the new Linode's own hostname (`new.morph.io`) in its `role` lines, and nowhere names plain `morph.io`, the old server or an IP address. Check this **before** the deploy runs.
- `cap production deploy` connected to the new Linode, not the old server: the deploy's host line shows the new hostname, and the old server's release directory is unchanged.
- `current`, `releases` and `shared` exist under `/srv/www/production`; `shared/db/scrapers` is a link to the data directory (`readlink` shows it) and the deploy did not replace it with an empty directory (Capistrano only creates the shared directory if it is missing, which is inferred and not tested, so confirm it in a dry run); the app starts under the production stage and then services are stopped again. Record the elapsed time of the deploy separately.
- CI passed on the cutover branch, run as CI runs it, with all three skip variables set as in [`.github/workflows/ruby.yml`](../../.github/workflows/ruby.yml) (see [AGENTS.md](../../AGENTS.md)), and a search for `honeybadger` shows no leftovers.

Rollback point R0: revert the merge on `main`, and abandon the new server's production release. The old server is untouched and keeps the code it already has. After the merge `main` can no longer be deployed to the old server, because its ceiling is Ruby 3.0.7 ([ADR 0005](../adr/0005-ruby-3-4-only-on-the-new-server.md)), so a hotfix to the old server after this point needs a separate path.

### 3. Final data move and production settings

Action:

1. Put Discourse in read-only mode as the final dump starts ([#1579](https://github.com/openaustralia/morph/issues/1579)). Use Discourse's own read-only mode. The mechanism is not verified here, so take it from the practice run.
2. Check nginx and `morph.target` are still stopped on the new server: `systemctl is-active nginx morph.target` prints `inactive` twice.
3. Run the final SQLite and scraper repository delta from the old server into the [data directory](#terms) ([#1569](https://github.com/openaustralia/morph/issues/1569)). It should be short, because few `data.sqlite` files change in a week. Run `rake app:sqlite_migration:delta` on the **new** server with `DRY_RUN=1` first and check what it would delete, then run it for real. It needs read-only mode on there too. The settings are in [`docs/sqlite_and_search_migration.md`](../sqlite_and_search_migration.md).
4. Top up the `log_lines` archive: `rake mysql_migration:archive_log_lines`. It only adds the lines written since the last run. It must run after the freeze and before the dump, or lines from the last runs could end up in neither.
5. Stop the old site, as root on the **old** server: `systemctl stop nginx`. Even in read-only mode, API requests and sign-ins change the database, and then the check in action 8 could never match. morph.io is down from here until that check passes: about 21 minutes on the first practice run. Then dump the old server's database: `rake mysql_migration:dump`. It takes every table, with `log_lines` cut down to the recent runs we keep. It only reads, so the old server stays a complete fallback.
6. On the **new** server only, save and then empty the `morph` database, which still holds the last practice run's data. The restore refuses a database that already has tables. Check the machine with `SELECT @@hostname;` first: it must say `morph2026`.
7. On the new server, run `SET GLOBAL local_infile = 1;` in MySQL as root, then `rake mysql_migration:restore`, then `SET GLOBAL local_infile = 0;`. If the restore stops part way, empty the database and start it again. Do **not** run the [scrub](#terms) on this restore.
8. Compare the two databases: `rake mysql_migration:verify`. Everything on the old server has stopped, so they should match exactly. It exits with an error on any difference, which is a no-go. Once it passes, start the old site again so people can keep reading: `systemctl start nginx` on the **old** server.
9. Run the migrations, because the restore brings in the old server's tables: `bundle exec rake db:migrate RAILS_ENV=production` in `/srv/www/production/current`, as `deploy`. It does nothing if there are none to run.
10. Check read-only mode is on at the new server: `bundle exec rails runner -e production 'puts SiteSetting.read_only_mode'` prints `true`. The setting comes across in the dump.
11. Take a final Discourse backup and restore it on the new server. The hostname must be `help.morph.io`, and the DiscourseConnect URL and secret must point at `morph.io`, not at the rehearsal names (inferred from [#1567](https://github.com/openaustralia/morph/issues/1567)). Check it is still in read-only mode after the restore, and keep it there until step 6.
12. Clear the new server's Redis if anything is in it. Redis is not carried across ([#1569](https://github.com/openaustralia/morph/issues/1569)).
13. Rebuild the Elasticsearch index from the restored database. It is never migrated ([#1572](https://github.com/openaustralia/morph/issues/1572)). `bundle exec rake searchkick:reindex:all RAILS_ENV=production` is what the daily cron job runs. `rake app:search_migration:reindex` does the same and also compares the counts.
14. Install the production-only settings that the rehearsal stage never held: Postal credentials ([#1573](https://github.com/openaustralia/morph/issues/1573)), the Sentry production DSN ([#1574](https://github.com/openaustralia/morph/issues/1574)) and the production restic credentials (`morph_backups: true`, [#1579](https://github.com/openaustralia/morph/issues/1579)). Backups also need `cron_enabled`, so nothing runs until step 6.
15. Start nginx and `morph.target` on the new server. Cron stays off. Open the home page and wait for it to load. On the first practice run it did not respond for the first few minutes, then worked without any change.

Steps 4 to 8 run on the new server, with the settings in [`docs/mysql_migration.md`](../mysql_migration.md). The `help.morph.io` redirect needs no step: only the old server has it, so it stops applying when DNS moves.

Measured so far, on the first practice run ([#1590](https://github.com/openaustralia/morph/issues/1590)), which used a copy of the database on the new server and not the live one:

| Step | Time |
| --- | --- |
| Dump, 4 threads | 14 min 21 s |
| Restore, 4 threads | 4 min 44 s |
| Verify | 1 min 56 s |
| Search reindex | 19 min 56 s |

That is about 41 minutes. The real reindex will take longer, because it also counts the rows in every scraper's `data.sqlite`, and those files were not on the new server yet.

Check, recorded against the dry-run numbers ([#1579](https://github.com/openaustralia/morph/issues/1579), data-migration verification): MySQL row counts and checksums, SQLite file counts and sizes, Elasticsearch document counts. `SHOW VARIABLES LIKE 'local_infile';` shows `OFF` again after the load; `rake mysql_migration:verify` passed; Discourse is in read-only mode on both servers; no migration is pending; `help.morph.io`, when overridden to the new server, serves Discourse; the restic and other scheduled jobs have not run. Record the elapsed time of this whole step.

Go/no-go checkpoint (inferred): if the elapsed time is on course to overrun the announced window, stop here and use R1.

Rollback point R1: wipe nothing on the old server, start nginx there if it is stopped, and take Discourse there out of read-only mode as part of R1. Make sure `local_infile` is off on the new server. Abandon the new server's data, because it can be copied again for another attempt.

### 4. Smoke test the new server

Action: run the checklist in [`docs/rehearsal-smoke-test.md`](../rehearsal-smoke-test.md) against the production stage on the new server, with the site **read-only**. From here the new server sends real email. Point every name the test uses at the new server from the tester's own machine only, with hosts-file entries or `curl --resolve`: `morph.io`, `www`, `api`, `faye` and `help` (and `discuss` if used). They are CNAMEs to `morph.io` in DNS, so a hosts entry for `morph.io` alone does not move them, and live log streaming (`faye`) and Discourse (`help`) would otherwise test the old server ([#1573](https://github.com/openaustralia/morph/issues/1573)). That checklist was written for the rehearsal hostname behind basic auth, so substitute the production names and ignore the basic-auth steps (inferred). At cutover also check:

1. A real email sent through Postal reaches a maintainer.
2. Discourse shows topics and accounts, and signing in through DiscourseConnect lands on `morph.io`.
3. Certificates are the production ones for every name above.

**The one documented exception.** Starting a run is refused while read-only mode is on: the API run endpoint returns "You currently can't start a scraper run" in that mode (verified in [`app/controllers/api_controller.rb`](../../app/controllers/api_controller.rb), `can_run`). To run the throwaway test scraper, switch read-only mode off on the new server, run that one scraper and watch live log streaming, then switch read-only mode back on. Only the tester's hosts override reaches the new server at this point. Part B of the checklist has the steps. Cron stays off throughout.

Check: every item passes, the test scraper and anything else the test account made are deleted (part B, while read-only mode is off), and read-only mode is back on. **Verify that before step 5** with the banner on a signed-out request through the same hosts override and a refused sign-in from a GitHub account that has never used morph.io (this depends on the sign-up change). Any failure is a no-go.

Rollback point R1: this is the last cheap exit. Nothing public has changed ([#1573](https://github.com/openaustralia/morph/issues/1573)).

### 5. Flip DNS with Terraform

Action: apply the reviewed `morph.io` A record merge request in the infrastructure repository, with the site still read-only and cron still off ([#1573](https://github.com/openaustralia/morph/issues/1573)). Follow that repository's GitLab process for applying Terraform. Read the plan first: it must change that one record and nothing else.

Check:

- `dig` against a public resolver returns the new address for `morph.io`, and the names that are CNAMEs follow it. TTL is 300 seconds, so allow a few minutes (from #1573).
- Read-only mode is on at the new server before and after the flip (the banner shows to a signed-out visitor).
- Public checks: `https://morph.io` loads and serves the read-only banner, `https://api.morph.io` responds, `https://help.morph.io` loads, live log streaming through `faye.morph.io` connects.
- The old server stops receiving new page requests (check its nginx log).

Rollback point R2: **merge and apply the prepared revert merge request**. DNS flips back within the TTL. Then, on the old server, `systemctl enable --now cron`, `systemctl start morph.target`, take Discourse out of read-only mode and turn the site's read-only mode off. Stop `morph.target` on the new server, so only one server can run scrapers or send email. The `help.morph.io` redirect comes back by itself, because the old server still has it. Apart from the two small things in [writes during the window](#writes-during-the-window), no data is lost, provided the sign-up refusal was in place ([#1573](https://github.com/openaustralia/morph/issues/1573)). The old server's Redis still holds its schedule. Post a "change of plan" note where the announcement went.

### 6. Open the site

Action, in this order:

1. Turn read-only mode off on the new server.
2. Check cron and `morph.target` are still off on the old server (`systemctl is-active cron morph.target`). Nothing checks this for us, because the old server is not in the infrastructure repository. Then set `cron_enabled: true` for the new server and run `make apply-morph`. This also turns on the nightly dump and the production backups.
3. Merge the three `heroku-24` scraper pull requests from the gates, now that there is no going back to the old server.
4. Run `auto_run_scrapers` once on the new server, as `deploy` in `/srv/www/production/current`: `bundle exec rake app:auto_run_scrapers RAILS_ENV=production`. It queues every scraper with `auto_run` set, spread over the next 24 hours, and prints `Queued N scrapers to run over the next 24 hours` ([`lib/tasks/app.rake`](../../lib/tasks/app.rake), verified).
5. Take Discourse out of read-only mode ([#1579](https://github.com/openaustralia/morph/issues/1579)).
6. Post the "finished" follow-up on the forum and where the announcement went ([#1576](https://github.com/openaustralia/morph/issues/1576)).

Check:

- The admin dashboard shows read-only mode off; a signed-in test person can create a scraper.
- `auto_run_scrapers` printed a count close to the number of scrapers with auto run on.
- The first scheduled runs start, finish, and their log lines stream live.
- A new post can be made on `help.morph.io`.
- Sentry receives events from the new server, and its uptime check on `morph.io` and `help.morph.io` is green ([#1574](https://github.com/openaustralia/morph/issues/1574)).
- The new server's Sidekiq shows no growing retry set.

**Rollback point R3 is the point of no return.** From here the site is roll-forward only. There is no reverse sync from the new server to the old one ([#1573](https://github.com/openaustralia/morph/issues/1573)). Do not run this step until every check in steps 4 and 5 passed.

What to expect after opening ([#1573](https://github.com/openaustralia/morph/issues/1573)):

- Most of the old server's day of scheduled runs is waiting in its Redis and never moves, so running the task once replaces that schedule straight away.
- The 10:00 cron the next morning queues another cycle, so for a few hours some scrapers get two runs close together. The concurrent-scraper cap absorbs it (unverified how mild this is).
- Jobs that came due during the window raised in `ScraperAutoRunWorker` and went to the old server's retry set, which is not carried across. The one `auto_run_scrapers` run covers them.

### 7. Retire the rehearsal stage

The rehearsal stage and its names, basic auth, mail sink and switches are retired from the new Linode at cutover ([#1579](https://github.com/openaustralia/morph/issues/1579)). Do this once the site is open and stable. Stable means the morning-after checks in step 8 have passed (inferred, no ticket defines it). It does not need to happen inside the window.

Action ([#1573](https://github.com/openaustralia/morph/issues/1573), [#1567](https://github.com/openaustralia/morph/issues/1567)):

1. Remove the `new-help.morph.io` DNS record, and the certificates for both rehearsal names, through a merge request in the infrastructure repository. **Keep the `new.morph.io` record**, because production deploys connect to the server by that name. It goes when the old server is deleted (step 8, stage C).
2. Check that basic auth and the mail sink are gone. Changing the stage in step 2 turned both off. Remove what is left of the rehearsal settings from the `morph` role, so no host can run as the rehearsal stage.
3. Delete `config/deploy/rehearsal.rb` and its spec from this repository.
4. Leave the GitHub App's callback URLs alone. Nothing was added for rehearsal: the production app's wildcard setting already covered `new.morph.io`, and production still uses the existing ones.
5. Remove the rehearsal stage's own directory, `/srv/www/rehearsal`, once nothing refers to it. It must **not** delete the [data directory](#terms). First confirm with `readlink` that the stage's `shared/db/scrapers` is a link to the data directory, then remove the link, then the stage directory (inferred handling).
6. Set reverse DNS for the new address. Linode may need the forward record to match first ([#1573](https://github.com/openaustralia/morph/issues/1573) did not check). It matters little, because mail goes through Postal.

Check: the SQLite file count and total size in the data directory are the same before and after the removal, and `current/db/scrapers` in the production stage still resolves to it; `new-help.morph.io` no longer resolves; `cap production deploy` still connects; no mail sink process or port is running; signing in through GitHub still works; a test email still leaves through Postal.

No rollback point: these are clean-ups and each is reversible by redoing it, but they are not part of rollback.

## After the window

### 8. Power off, backfill, back up and decommission

**Power off the old server** ([#1579](https://github.com/openaustralia/morph/issues/1579))

Action: once step 6 has passed, run `systemctl disable cron morph.target` on the old server, then power it off in Linode's manager. Without that, turning it back on later to recover something could start real scrapers and send real email. Do not do this earlier, because R2 needs it running (inferred: the tickets say powered off for both periods but not the moment).

Check: the old server no longer answers, and `morph.io` and `help.morph.io` are unaffected.

**Backfill the archived `log_lines`** ([#1601](https://github.com/openaustralia/morph/issues/1601))

Action:

1. Before loading, check that the new server's `log_lines` auto-increment value starts above production's highest id at dump time, so new rows cannot collide with archived rows ([map](https://github.com/openaustralia/morph/issues/1557), "Not yet specified"). If it does not, raise it first.
2. Run `rake mysql_migration:backfill_log_lines` in nightly off-peak slots, and stop it each morning ([#1601](https://github.com/openaustralia/morph/issues/1601)). It carries on where it stopped. Use one thread to start with. It turns `local_infile` on at the start of each slot and off at the end, so the configuration file's setting stays `OFF`. Its MySQL login needs the `SYSTEM_VARIABLES_ADMIN` privilege, and the task stops before loading anything if it does not have it.
3. Use more threads if it is not done within 3 weeks.

This has been tested with made-up data, not yet with the real archive or from S3. [`docs/mysql_migration.md`](../mysql_migration.md) has the details.

Check at the end of each slot, and again after the last slot: `SHOW VARIABLES LIKE 'local_infile';` reads `OFF`. It must also read `OFF` between slots, so check it at least once in the daytime, and it must never stay `ON` after a slot that stopped early or failed. If it reads `ON`, turn it off with `SET GLOBAL local_infile = 0;` and look at why the task did not.

Check: the loaded row count equals the archive's recorded count with overlap counted once; a sample of old runs shows their log lines; a re-run changes nothing (`VERIFY_SCOPE=backfill rake mysql_migration:verify` and `rake mysql_migration:checksums`). Until then, old runs show no log lines, which the announcement says.

**First nightly dump and backup** ([#1574](https://github.com/openaustralia/morph/issues/1574))

Action: watch only, no change, on the morning after opening. The production restic credentials were installed in step 3 and `cron_enabled` went on in step 6, so the first nightly dump and the restic backup after it run that night.

Check:

- The nightly dump (`mysqldump | zstd`) ran, and the [restic](https://restic.net) job ran after it, so it uploaded that night's dump.
- Sentry cron monitors reported for `auto_run_scrapers`, `send_alerts`, `stop_long_running_scrapers`, the dump and the backup.
- `send_alerts` (11:30) sent through Postal and none failed.
- `searchkick:reindex:all` (06:00) ran and search still returns scrapers.
- The old `duply` chains under `oaf-backups/morph/` are left untouched until a person deletes them after the new restic repository has proven itself ([#1574](https://github.com/openaustralia/morph/issues/1574)).

**Second restore drill, then drop Linode Backups** ([#1574](https://github.com/openaustralia/morph/issues/1574), [#1579](https://github.com/openaustralia/morph/issues/1579))

Action, within 7 days of cutover: run a second drill, this time against the **production** restic repository. The first drill, before cutover, used a throwaway repository ([gates](#go-and-no-go-gates-before-the-window)). Restore a sample of SQLite files and the latest MySQL dump from restic to a scratch location, load the dump into a scratch MySQL, and compare row counts. Only after it passes, switch off Linode Backups on the new Linode. Linode Backups is off there today (`backups_enabled = false` in Terraform), so if we want it as a safety net until this drill, it has to be turned on before the window.

Check: the restic repository used is the production one, the restored files open, the row counts match production's, and Linode Backups is off only after that. If the drill fails, leave Linode Backups on and fix restic first.

**Decommission the old server** ([#1573](https://github.com/openaustralia/morph/issues/1573), [#1579](https://github.com/openaustralia/morph/issues/1579))

The old Linode is powered off for both 14-day periods: 14 days as the rollback path, then 14 more before deletion. The clock starts when it is powered off. Dates are counted from there, not fixed here.

| Stage | Length | State | Action | Check before moving on |
| --- | --- | --- | --- | --- |
| A | 14 days | Powered off, as the rollback path | Leave it off. If something must be recovered, power it on, copy what is needed, and power it off again | No complaint or data gap needs the old server; the restore drill has passed |
| B | a further 14 days | Powered off | Leave it off; at day 28 open the deletion merge request (below) | Nothing has needed it; the `log_lines` backfill is complete |
| C | day 28 | Deleted | Apply the deletion merge request | The plan shows only the old resources |

Action for stage C, through a GitLab merge request in the infrastructure repository:

1. Delete the old instance and its Linode Backups, and its Terraform resources `linode_instance.main` and `linode_rdns.main` (from #1573). Never rename `main`: a rename would replace the live server. Confirm which instance is which before applying. Once it is gone, change `config/deploy/production.rb` to use `morph.io`, then remove the `new.morph.io` record.
2. Remove the S3 `log_lines` archive, which is kept until the old Linode is deleted ([#1601](https://github.com/openaustralia/morph/issues/1601)).
3. Delete `provisioning/`, the `Vagrantfile` and the Makefile Ansible targets from this repository ([#1566](https://github.com/openaustralia/morph/issues/1566), [ADR 0002](../adr/0002-provision-the-new-server-from-the-infrastructure-repository.md)). Decide at the same time whether the old `iptables-morph-*` files go or stay for #1506 ([#1600](https://github.com/openaustralia/morph/issues/1600)).
4. Close #1579 and the map.

Check: the Terraform plan shows only the old instance, its rDNS record and its backups being destroyed, and nothing for the new instance.

No rollback after stage C.

## Rollback

Rollback is a Terraform revert once DNS has moved (R2), and an undo of the freeze before that (R1), and it is possible **only until the site opens**. After that it is roll-forward only, and the powered-off old server is a recovery source, not a way back.

| Point | Reached at | How to roll back | What it costs |
| --- | --- | --- | --- |
| R0 | Step 2 | Revert the merge on `main`; abandon the new server's production release | Nothing public changed |
| R1 | Steps 1, 3 and 4 | On the old server: cron on, `morph.target` started, read-only mode off; Discourse on the old server out of read-only mode. No DNS change | Time lost; announce a change of plan |
| R2 | Step 5, before opening | Merge and apply the prepared revert merge request; then as R1; stop `morph.target` on the new server | DNS propagation within the TTL |
| R3 | Step 6 onward | None. Fix forward on the new server | Writes made on the new server since opening exist only there; no reverse sync |

Triggers (inferred, to confirm in a dry run): any failed smoke-test item, a data check that does not match, a missing certificate, or a projected overrun of the announced window before step 6. After step 6, a failure is a fix-forward incident, not a rollback.

## Status of claims in this runbook

Read on 1 January 2027 against `main2026`, and `main` in the infrastructure repository.

**Still to build or decide before the window**

- Read-only mode refusing new sign-ups, on both servers.
- Certificates through Cloudflare DNS in the infrastructure `morph` role.
- The S3 bucket and login for the `log_lines` archive.
- A practice run of the SQLite copy ([#1589](https://github.com/openaustralia/morph/issues/1589)), including the read-only ssh key it needs on the old server, and the Discourse trial restore ([#1586](https://github.com/openaustralia/morph/issues/1586)).
- How the new server reads the old server's MySQL and files.
- Where to announce the move while the forum is redirected.
- Whether to turn Linode Backups on for the new server.

**Verified in the two repositories**

- `SiteSetting.read_only_mode` exists, the admin dashboard has the button, abilities and `ScraperAutoRunWorker` honour it, and its notice shows to everyone. It does not refuse sign-ups: `User.find_for_github_oauth` does not check it.
- The `mysql_migration` rake tasks exist, and they refuse to write to any MySQL server whose name is not `morph2026`.
- The rehearsal stage file, `app:auto_run_scrapers`, the two Sidekiq queues and the dashboard at `/admin/jobs`.
- The `morph` role's switches: `morph_stage`, `cron_enabled`, `morph_backups`, basic auth, the mail sink and `local_infile`.

**Not tried yet**

- Everything on the old server in step 1, the production stage, the dump from the live server, and how Discourse's read-only mode works across a restore.
- Anything marked inferred. Confirm it in the second practice run ([#1591](https://github.com/openaustralia/morph/issues/1591)).

## Decisions settled while writing this runbook

- **Production stage file and merge timing.** The `production` Capistrano stage file names the new Linode by its own fixed hostname, `new.morph.io`, and never names `morph.io`, so the old server can never receive a production deploy of the Ruby 3.4 code. The cutover merge lands at the start of the window, after the 10:00 AEDT cron, and the first production deploy runs straight after it. No production stage for the new server exists before that merge. Settled in review of this runbook, to be recorded in the spec [#1579](https://github.com/openaustralia/morph/issues/1579).

- **`local_infile`.** Production's configuration file setting stays `OFF`. The backfill task turns it on for each nightly slot and off again after it (decided 2 December 2026, built in [#1616](https://github.com/openaustralia/morph/pull/1616)). For the restore in step 3 it is turned on and off by hand with `SET GLOBAL`, as [`docs/mysql_migration.md`](../mysql_migration.md) describes, which avoids two extra provisioning runs inside the window. The infrastructure role's `morph_cutover_window` setting is not needed.

The other decisions that shape this runbook are in the amendments to [#1579](https://github.com/openaustralia/morph/issues/1579) and [#1573](https://github.com/openaustralia/morph/issues/1573) dated 2026-11-27.

The open questions are listed under [status](#status-of-claims-in-this-runbook).
