# Moving the SQLite databases and Elasticsearch for the new server

Tooling for #1589, part of #1579. It copies the scraper SQLite databases and
repos (`db/scrapers`, about 123 GB) from the old server by bulk copy plus a
final delta, rebuilds Elasticsearch from the database rather than migrating the
old index, and checks both. The decisions are in #1569 (how each data store
moves), #1572 (Elasticsearch 8.19) and #1595 (deploy path).

Redis is not carried over. The new server starts with an empty Redis, so there
is no Redis copy code and nothing to verify. Sidekiq's retry and dead sets on
the old server are discarded.

The copy only reads from the old server. It refuses to write anywhere except a
local folder on `morph2026`, and it stops unless the new site is in read-only
mode. That mode goes off when the new server becomes the live site, so a copy
run by mistake later can't overwrite new data.

## What is where

- `app/lib/morph/sqlite_migration/` has the copy (`sync.rb`) and the file
  listing and comparison (`manifest.rb`, `comparison_report.rb`).
- `app/lib/morph/search_migration/reindexer.rb` has the reindex and the counts.
- `lib/tasks/sqlite_migration.rake` and `lib/tasks/search_migration.rake` have
  the tasks.
- `spec/` has the specs. The copy and reindex are driven through an injected
  runner and doubles, plus real rsync copies between temporary directories
  (skipped if rsync is not installed). The checks that need real servers are
  manual and listed in `TESTING.md`.

## SQLite databases and repos

Run these on the **new** server, pulling from the old one over ssh. Authentication
is whatever ssh already has (an agent, or a key named in `SSH_COMMAND`). No task
takes a password, and a location with one in it is refused.

### A login that can only read

Use a new ssh key for the copy, and limit it on the old server so it can only
read the scraper data. Then no mistake here can change the live site. Ubuntu
16.04 comes with the script for this, `rrsync`, but it needs unpacking. As root
on the **old** server:

```sh
# Unpack the script that limits a key to one folder
zcat /usr/share/doc/rsync/scripts/rrsync.gz > /usr/local/bin/rrsync
chmod 755 /usr/local/bin/rrsync
```

Then add the new public key to `deploy`'s `~/.ssh/authorized_keys` there, as one
line:

```text
restrict,command="nice -n 19 ionice -c 3 /usr/local/bin/rrsync -ro /var/www/shared/db" ssh-ed25519 PUBLIC_KEY morph2026-copy
```

`-ro` makes it read-only. `nice` and `ionice` let the live site go first. With
this key, `/var/www/shared/db` is the top level, so the source is
`deploy@morph.io:/scrapers`. With any other key that folder does not exist, so the
copy fails instead of reading the wrong one. This was tested with Ubuntu 16.04's
rsync 3.1.1 in a container, not on the live server.

Provisioning the old server rewrites `deploy`'s `authorized_keys` and removes this
line. Check it is still there before the final copy. Remove it after cutover.

### Settings

| Variable | Meaning |
| --- | --- |
| `SQLITE_SOURCE` | Required. `deploy@morph.io:/scrapers` with the read-only key above |
| `SQLITE_DESTINATION` | Required. The one shared data directory, for example `/srv/www/data/scrapers` (see below) |
| `SSH_COMMAND` | The key to use, and no other: `ssh -i ~/.ssh/<copy-key> -o IdentitiesOnly=yes -o BatchMode=yes` |
| `BWLIMIT_KBPS` | Required. The most to copy per second, in KB, so the live site stays fast. `10000` is about 10 MB a second, or about 3 and a half hours for 123 GB |
| `DRY_RUN` | `1` lists what would be copied or deleted, and changes nothing |
| `LOG_FILE` | Optional. Appends one JSON line per run, for the dry run record |
| `MAX_DELETE` | Required for the delta, which is the only one that deletes. The most files it may remove |

1. **Bulk copy, days ahead and repeated.**
   `bundle exec rake app:sqlite_migration:bulk`. It resumes after an
   interruption, because rsync skips files that already match and `--inplace`
   continues a half-copied file. It never deletes. Files that vanish while scrapers run are a
   warning, not a failure. The task prints elapsed time and transfer speed, and
   `LOG_FILE` keeps them. The first run is where #1558's unmeasured transfer
   speed gets measured.
2. **Final delta, inside the window, after the freeze.**
   The freeze stops the cron jobs and drains the `scraper` queue (#1569), so
   nothing should change underneath it. Run
   `DRY_RUN=1 MAX_DELETE=200 bundle exec rake app:sqlite_migration:delta` first
   and check what it would delete, then run it without `DRY_RUN`. It removes files
   that are no longer on the old server. That matters for more than deleted
   scrapers: if the bulk copy caught a `data.sqlite-journal` while a scraper was
   running, SQLite would use it to undo the newest changes. `MAX_DELETE` stops a
   wrong source from emptying the destination. If there are more files to delete
   than that, the delta fails. Unlike the bulk copy, vanished files also fail it.
3. **Verify.** Make a listing on each side and compare them (below).

The destination is one data directory outside both stages, for example
`/srv/www/data/scrapers`, which the roles link into each stage's
`shared/db/scrapers`. The rehearsal stage is retired at cutover, but the data is
not copied twice, and there is no second copy under `/srv/www/production/shared`.
The bulk copy never moves again and only the final delta is synced. This replaces
the earlier plan to rename the stage directory (#1595); spec #1579 is being
amended to match. The path is an example, so use the one the roles set, which the
infrastructure repository owns.

### Verifying file counts and sizes

A manifest is one `relative/path<TAB>size` record per file, sorted, each ending in a null byte. The old server
runs main on Ruby 3.0.7 and cannot run this branch, but it can make the same
listing with the shell:

```sh
find db/scrapers/ -type f -printf '%P\t%s\0' | sort -z > source.tsv
```

Keep the trailing slash: `db/scrapers` is a symlink into `shared/` on a deployed server, and `find` only follows it with the slash. The null bytes mean any file name works, even one with a tab or a new line in it. To read a list yourself, use `tr '\0' '\n' < source.tsv`.

On the new server, either use the same `find` or
`DIR=/srv/www/data/scrapers OUTPUT=destination.tsv bundle exec rake app:sqlite_migration:manifest`.
Then, with both files in one place:

```sh
SOURCE_MANIFEST=source.tsv DESTINATION_MANIFEST=destination.tsv \
  bundle exec rake app:sqlite_migration:verify
```

It prints file and byte totals overall, for `*.sqlite` files, and for `data/` and
`repos/` separately, then lists files that are missing, extra or a different
size, and ends with `RESULT: match` or `RESULT: MISMATCH` (exit status 1). Paste
the output into the dry run record. Compare after the delta pass, not before,
because the source changes while scrapers run. Sizes are compared, not
checksums. A checksum pass over 123 GB is a decision for the dry run if the
sizes are not enough.

## Elasticsearch

Run after the database has loaded, with the cron jobs and workers stopped. In a
practice run, scrub the database first, or real names end up in the index. Copy
the scraper data first too, because the reindex counts the rows in each
scraper's `data.sqlite`.

```sh
bundle exec rake app:search_migration:reindex
```

It rebuilds the `Scraper` and `Owner` indexes with Searchkick's `reindex`, which
builds a fresh index, fills it and then swaps the alias, so nothing from the old
index carries over. It prints the Elasticsearch version, a progress line every
15 seconds, the time taken and the document counts against the database, and
exits 1 if they differ. The `Owner` index covers people and organisations, which
share one table.

```sh
bundle exec rake app:search_migration:verify
```

Counts only, safe at any time. To put the old server's counts in the record, take
them there (for example `curl -s localhost:9200/_cat/count/scrapers_production`)
and pass `SOURCE_COUNTS=Scraper=N,Owner=N`. The old index names depend on the
environment, so check `_cat/indices` first.

Elasticsearch 8.19 with the 7.17 client gem needs `ELASTIC_CLIENT_APIVERSIONING=true`
in the server's environment and the `Content-Type` override from PR #1613. Without
both, indexing and search fail with a 400. This tooling uses only Searchkick's
public API and works on either version.
