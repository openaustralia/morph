# AGENTS.md

This file provides guidance to AI coding agents (Claude Code, GitHub Copilot,
and others) when working with code in this repository. `CLAUDE.md` and
`.github/copilot-instructions.md` point here so the guidance lives in one
place.

## Org-wide standards

OAF keeps its shared standards in the `openaustralia/.github` repository. They
are referenced here rather than restated, because copies drift. Read them before
you start. Where this file disagrees with them, they win and this file is what
needs fixing.

- [`AGENTS.md`](https://github.com/openaustralia/.github/blob/main/AGENTS.md).
  Its "Working as an agent in any OAF repository" section covers scoping
  standing approvals and Bash allow-patterns, staging commits instead of making
  them, opening pull requests as drafts assigned to the human driving the
  change, leaving issue creation to a human unless asked, and handling secrets
  and personal details. Its conventions section covers how OAF writes:
  non-partisan, Australian English, no em dashes, AI disclosure, citing sources
  and licences, replacement code in review comments, and not hard-wrapping pull
  request or issue bodies.
- [`.github/CONTRIBUTING.md`](https://github.com/openaustralia/.github/blob/main/.github/CONTRIBUTING.md).
  The authority on GitHub Flow, branch naming, pull requests, the DCO sign-off
  and AI disclosure. This repository has no local `CONTRIBUTING.md`, so that one
  applies in full.
- The issue and pull request templates there are inherited by this repository,
  so they are not found locally and `gh issue create` will not offer one to
  fill in.

Fetch the current version of any of them whichever way your tools allow, for
example:

```sh
curl -fsSL https://raw.githubusercontent.com/openaustralia/.github/main/AGENTS.md
gh api repos/openaustralia/.github/contents/AGENTS.md --jq .content | base64 -d
```

## What this repository is

`openaustralia/morph` is the Rails application behind [morph.io](https://morph.io),
OAF's scraping platform for developers. People point it at a GitHub repository
containing a scraper, and morph.io builds a Docker image for that scraper, runs
it on a schedule or on demand, captures its stdout and stderr as log lines,
stores whatever the scraper writes into a per-scraper SQLite database, and
serves that data back out through a web UI and an API.

The pieces that make this more than a CRUD app all live in `app/lib/morph/`:

- `Morph::Runner` is the high level entry point. Given a `Run` it synchronises
  the scraper's git repo, runs it, streams log lines back to the browser via
  render_sync, and records the result. Concurrency is capped by
  `SiteSetting.maximum_concurrent_scrapers`, counted by labelling containers
  and asking Docker how many exist, not by a queue length.
- `Morph::DockerRunner` and `Morph::DockerUtils` do the actual container work,
  building each scraper's image on top of the
  [openaustralia/buildstep](https://github.com/openaustralia/buildstep) base
  images plus whatever dependency files the scraper repo provides
  (`default_files/` holds the fallbacks used when a scraper does not supply
  its own).
- `Morph::Database` and `Morph::SqliteDiff` own the per-scraper SQLite file.
  Scraper output is a SQLite database on disk, not rows in the main MySQL
  database.
- `Morph::Github` and `Morph::GithubAppInstallation` wrap the GitHub App used
  for authentication, repo access and repo creation.
- `Morph::Language` maps a scraper repo to a supported language (Ruby, Python,
  PHP, Perl, JavaScript) and to the right default files.

One more piece sits outside that directory. `SynchroniseRepoService`
(`app/services/`) is what `Morph::Runner` calls to fetch the latest scraper
code, and is where the GitHub App failures that reach the user as a failed run
come from.

Background work runs through Sidekiq (`app/workers/`, queues `default` and
`scraper` per `config/sidekiq.yml`), plus rake tasks in `lib/tasks/app.rake`:
`auto_run_scrapers`, `send_alerts` and `stop_long_running_scrapers` (their
descriptions say cron), and the refresh tasks. Search is Elasticsearch via
searchkick.
Live log streaming is faye plus render_sync (`sync.ru`, the `faye` process in
`Procfile`). The admin interface is ActiveAdmin under `/admin`.

Outbound scraper traffic was logged by a mitmproxy container
(`docker_images/morph-mitmdump/`) calling back into the API, but that path is
switched off: `Morph::Runner` passes `disable_proxy: true` unconditionally, so a
run never joins the proxy network. The container, the `connection_logs`
endpoint, and the code that displays and searches scraped domains all remain, on
historical data only. Issue #1506 records this half-live state as needing a
product decision, so leave both halves alone rather than tidying either away.

Scraper git repos and their SQLite databases live under `db/scrapers/`, which
is gitignored and is a Capistrano `linked_dir` in production. It is live data,
not build output. Do not clean it out to fix a problem.

## Setting up

`bin/setup` copies `config/database.yml` and `.env` from their examples when they're missing, and both `make setup`
and the `web` container run it. Rails will not boot without them. Only Vagrant provisioning needs a manual copy:

```sh
cp env-staging-example .env.vagrant   # only if provisioning vagrant
```

### Docker development environment

One stack, defined in `.devcontainer/compose.yaml`, serves every way of working: `make`, plain `docker compose`
(through the root `compose.yaml`), and the dev container in VS Code, RubyMine, Codespaces or
`devcontainer up --workspace-folder .`. They all share the same containers and data.

```
make up           # everything, including the app at http://localhost:3000, once it's ready
make services-up  # MySQL, Redis and Elasticsearch, for running the app on the host
make status       # each container's health and host ports
make logs         # follow the logs (SERVICE=<name> for one container)
make shell        # a shell in the app container, or a fresh one if it has stopped
make down         # stop and remove the containers, keeping the data
make clean        # also remove built images and dependencies, so the next start rebuilds; keeps the data
make clean-data   # also remove this checkout's data, for a worktree you're finished with; other projects are untouched
make clobber      # also prune unused Docker images and cache machine-wide
```

`make up` and `make services-up` return once every service passes its healthcheck. Run `make` for the full list.
A start that takes longer than `START_LIMIT` (in `.devcontainer/compose.yaml`) counts as failed, and stops loudly on purpose;
see "If the app won't start" in the README.

The `web`, `worker` and `faye` containers are the "containerised dev environment" the rest of this file refers to;
`bin/docker-entrypoint` creates and migrates the database before Rails starts. `.env` (copied from `env-example`) is
also where `MYSQL_ROOT_PASSWORD` and `MITMPROXY_SECRET` live. The Ruby containers pin `DB_PORT` to 3306 for
themselves, so a host value in `.env` doesn't leak in through dotenv. CI starts Redis and Elasticsearch with
`make ci-services-up`, from `.devcontainer/services.yaml`, and uses the runner's own MySQL.

#### Port clashes

| Variable             | Default | Publishes                                                                          |
|----------------------|---------|------------------------------------------------------------------------------------|
| `WEB_PORT`           | 3000    | the `web` container                                                                |
| `DB_PORT`            | 3306    | MySQL. Read via `config/database.yml.example`, so recopy an older `database.yml`   |
| `REDIS_PORT`         | 6379    | Redis. Set `REDIS_URL` to match when running on the host                           |
| `ELASTICSEARCH_PORT` | 9200    | Elasticsearch. Set `ELASTICSEARCH_URL` to match when running on the host           |

Keep `WEB_PORT` between 3000 and 3005: 3000 for the main checkout, then the next free one for each worktree.
GitHub App callback URLs can't wildcard the port and are limited to 10, so each port in that range is listed on the
development app, and sign-in from any other port fails.

Put overrides in `.env` at the repo root, which is gitignored, with different values in each worktree. Compose reads
it however you start the stack. Containers and data are named `morph` (`name:` in `compose.yaml`), so a second checkout of
this repo, such as a worktree, shares them unless its `.env` also sets its own `COMPOSE_PROJECT_NAME`. For
host-side commands to see the same values, put `dotenv` in a gitignored `.envrc` if you use direnv, or
run `set -a; . ./.env; set +a`. Services you rarely need from the host get a random port, which `make status` shows.
To see what holds a port, use `ss -ltnp | grep 3306` (Linux) or `lsof -iTCP:3306 -sTCP:LISTEN` (macOS); a database
server installed on the host is the usual culprit.

Then install Ruby and the gems, create the schema, and start the app:

```sh
make setup                              # starts the services, then Ruby (mise or rbenv), gems, config and database
bundle exec dotenv foreman start        # http://127.0.0.1:3000
bundle exec rake app:promote_to_admin   # gives your account access to /admin
```

`make setup` uses `bin/setup-ruby` to install the Ruby in `.ruby-version` with mise (preferred, which reads it through
`mise.toml`) or rbenv, then runs `bin/setup --skip-server`. Ruby 3.0 doesn't build with GCC 15 or later, so
`bin/setup-ruby` retries with an older `gcc-N` if one is installed. It's safe to rerun. Without `--skip-server`,
`bin/setup` ends by running `foreman start`. The `web` container runs `bin/setup --skip-server --keep-logs` as it
starts, so `bin/setup` mustn't depend on mise or rbenv; `--keep-logs` keeps `log/` and `tmp/cache` across restarts.

The `dotenv` prefix is load bearing, because without it the process does not see
`.env`. `foreman` starts the `web`, `worker` and `faye` processes in `Procfile`
together, where `rails s` on its own gives you the web process without Sidekiq
or live log streaming.

The setup commands above run Rails on the host. On macOS that is unsupported:
use the containerised dev environment with `make up`, or the same stack as a
dev container (see "Docker development environment" above), and get a shell in
the web container with `make shell` (see the Apple Silicon section below and
ADR 0006). The `make` targets elsewhere in this file are typed on the host, and
those for tests, linting, Sorbet and the console run in the web container.

`docs/development.md` has the full walkthrough for creating the GitHub App and filling in
the `GITHUB_APP_*` values in `.env`. The private key it tells you to save to
`config/morph-github-app.private-key.pem` is what gates the GitHub-integration
specs (along with `GITHUB_APP_INSTALLED_BY`), so tests behave differently
depending on whether you did that step.

A new checkout or worktree gets those values as `env-example`'s placeholders
(`xxxx...`), so sign-in fails with a 404 from GitHub. Before starting the app
or running the GitHub specs, check they're set. If they're not, ask the human
to copy the `GITHUB_APP_*` lines and the private key from their main checkout,
and to add the worktree's callback URL to the app (`docs/development.md`, "In a second
checkout or worktree"). Don't print the values while checking.

## Running the tests

The specs run in the web container, using the running one or a fresh one if the stack is stopped (`make help` lists
the rest of the targets):

```sh
make test          # what CI runs. Run before taking a PR out of draft.
make all-tests     # (SLOW) everything, including the Docker integration specs.
make lint          # RuboCop and haml-lint, as CI runs them.
make console       # a Rails console.
```

Both test targets reset the test database first, so they work on a fresh stack, and take `ARGS=` to narrow them,
e.g. `make test ARGS=spec/models/scraper_spec.rb:42`. The Docker specs need `make dev-scraper-images
dev-scraper-network` first, and a web image built with the host's docker group: `make up` passes it on native Linux
(`DOCKER_GID`), so after changing it, `make up` again to rebuild.

`spec/spec_helper.rb` excludes specs by itself, so a run can include fewer
than its name suggests. It skips `:docker` specs when `docker info` fails or
`DONT_RUN_DOCKER_TESTS` is set, and `:github` specs when
`DONT_RUN_GITHUB_TESTS` is set, `GITHUB_APP_INSTALLED_BY` is not in the
environment, or the GitHub App private key
(`config/morph-github-app.private-key.pem`) is missing. `RUN_SLOW_TESTS=1`
opts in to `:slow` specs.

CI runs `bundle exec rspec spec -fd` with `DONT_RUN_DOCKER_TESTS=1
RUN_SLOW_TESTS=1 DONT_RUN_GITHUB_TESTS=1`, the same variables `make test` sets.
`bin/rspec` on its own, in `make shell`, sets none of them, so a green run there
does not mean CI will pass.

### Writing specs

Follow [Better Specs](https://www.betterspecs.org/) in new specs, and in the examples you change. In particular:

- Name the method in `describe`: `.finish` for a class method, `#finish` for an instance method.
- Start each `context` with "when", "with" or "without".
- Keep descriptions under 40 characters, in the present tense, without "should".
- Check one thing per example. Slow specs, such as `:docker` ones, can check several.
- Use `subject` and `let` rather than instance variables.
- Mock only what the specs can't use, such as Docker or GitHub, and run morph's own code for real.

Many older specs don't follow this yet. Leave them alone unless you're changing them anyway.

CI skips `:docker` and `:github` specs, so also cover that code with specs that run without them.
`spec/lib/morph/docker_runner_without_docker_spec.rb` is an example of both.

### Coverage thresholds are set per profile

`spec/spec_helper.rb` sets a different `SimpleCov.minimum_coverage` for each
profile. If you add or remove code and coverage moves, the run fails on the
threshold rather than on a spec, and you have to update the matching number by
hand. Update only the one for the profile you actually ran, and say in the pull
request why it moved. `make all-tests` without the GitHub App private key is
silently held to the `make test` threshold.

Thresholds are skipped when you pass specific spec files (in `ARGS=` too) or
`--example`, so a passing single-file run tells you nothing about coverage.

### VCR, WebMock and Docker do not mix

`spec/spec_helper.rb` switches behaviour on example metadata: `:docker` turns
VCR off and allows real network access, `:webmock` turns VCR off and disallows
it, and everything else must wrap its HTTP calls in `VCR.use_cassette`.
Cassettes live in `spec/fixtures/vcr_cassettes`.

Two deliberate workarounds in there are easy to undo by accident, and both fail
silently rather than loudly:

- `WebMock::HttpLibAdapters::ExconAdapter.disable!` is required or streaming
  output from a Docker container buffers instead of streaming.
- The `:webmock` branch must not be wrapped in `WebMock.enable!` /
  `WebMock.disable!`, which breaks the Docker and VCR specs.

## Linting and type checking

Both linters gate CI, and `make lint` runs both in the web container:

```sh
bundle exec rubocop
bundle exec haml-lint
```

Views are written in Haml. Name new views and partials `.html.haml`, not `.html.erb`, and put Markdown text under a
`:markdown` filter. The one exception is the plain text alert email, `alert_email.text.erb`. Leave extensions out when
you call `render` (`render "github"`, not `render "github.md"`), because Rails 7.0 can't find a partial with a dot in
its name.

Views are checked by haml-lint rather than RuboCop, which is why RuboCop's
Sorbet cops exclude `app/views/**/*`.

Qlty (`.qlty/qlty.toml`) runs the same two linters plus checks for the other file types. `qlty check` covers the files
your branch changes. RuboCop formats Ruby, and `.editorconfig` covers everything else. Qlty can't read `Gemfile.lock`,
so when you update RuboCop, haml-lint or their plugins, change the versions in `.qlty/qlty.toml` to match.
CI also uploads spec coverage to Qlty.

This codebase is typed with [Sorbet](https://sorbet.org). `Sorbet/StrictSigil`
is enabled in `.rubocop.yml`, so new Ruby files under `app/` and `lib/` need
`# typed: strict` and full `sig` blocks. The exclusions are `app/admin/*`,
`spec/**/*`, `sync.ru` and views, which are `# typed: false`. Files also carry
`# frozen_string_literal: true`.

After changing any gem version, regenerate the RBI files, as the Gemfile's own
header says. These run in the web container:

```sh
make generate-rbi  # tapioca gem, then tapioca dsl
make clean-rbi     # delete gem RBIs for versions no longer in Gemfile.lock (PREVIEW=1 lists them), which tapioca leaves behind
make clobber-rbi   # delete every generated RBI in sorbet/rbi/gems and dsl, so the next generate-rbi rebuilds them all
make typecheck     # srb tc
```

The hand-written RBIs at the top of `sorbet/rbi/` are left alone by both
clean targets. CI doesn't run Sorbet, and `make typecheck` currently reports
errors that predate it, so it's for checking your own change rather than a gate.

Schema annotations are regenerated by annotaterb, which hooks into the `db:`
rake tasks in development unless `ANNOTATERB_SKIP_ON_DB_TASKS` is set (see
`lib/tasks/annotate_rb.rake`). `.annotaterb.yml` sets `exclude_factories`,
`exclude_fixtures` and `exclude_tests` to false, so a single migration rewrites
comment blocks in models, factories and specs alike. Expect those churned
comment blocks in the diff and commit them.

## Version pins that look stale but are not

The application runs Ruby 3.0.7 and Rails 6.1.7.10, so do not reach for Ruby
3.1+ syntax (hash literal value omission, `Data.define`, anonymous block
arguments). Several gems are pinned for reasons recorded in `Gemfile` comments,
and bumping them without dealing with the underlying cause will break
production:

- `sidekiq "~> 7.3"` needs Redis 6 or later, so the CI and development Redis in
  `.devcontainer/services.yaml` is 8.0 on this branch. `main` stays on Sidekiq 5
  and `redis:3.2` until cutover, because production is still on Redis 3.x.
- `foreman "0.63.0"`, to match the system foreman package on production.
- `jquery-ui-rails "~> 5"`, because newer versions raise
  `Sprockets::FileNotFound`.
- `omniauth-github "~> 1.4.0"` and a fork of `render_sync`, both pinned to
  carry fixes.

Check for security updates with `bundle exec ruby-audit` and
`bundle exec bundle-audit`, or via the repository's Dependabot alerts.

## Apple Silicon

Native macOS development is unsupported. Use the containerised dev environment
(`make up` or the devcontainer). `docs/development.md` ("Developing on macOS
(Apple silicon)") has the setup steps and
`docs/adr/0006-containerised-dev-environment-via-devcontainer.md` has the
reasons. If a container refuses to start naming an SSH path, the comments in
`.devcontainer/compose.yaml` explain the fix. `make vagrant-up` does not work on Apple
silicon, and Ansible provisioning from macOS is untested (see the ADR).

Architecture (amd64/arm64) is never called "platform" in this repository,
because Platform already means a buildstep image tag (see `GLOSSARY.md`).

## Contributing

Branching, pull requests, the DCO sign-off, AI disclosure and OAF's writing
conventions all come from the org-wide standards linked at the top of this file.
Read those rather than looking for a local copy of them here.

Specific to this repository:

- `.github/CODEOWNERS` requests reviews. A review is about understanding the
  change together, not gatekeeping it.
- Checks live in `.github/workflows/`, so those are the ones that have to pass
  before a pull request comes out of draft.
- `docs/development.md` sets coding standards worth honouring beyond RuboCop: keep
  methods short, keep files under about 400 lines, and comment why rather than
  what. `spec/models/scraper_spec.rb` is the worked example of splitting a file
  that got too big.
- Code that cannot be covered automatically is marked `# :nocov:` and listed in
  `TESTING.md` as a manual test. If you add such code, add it there too.

## Agent skills

Per-repo configuration for the `mattpocock-skills` engineering skills,
scaffolded by `/setup-matt-pocock-skills`. The details live in `docs/agents/`
and this section is a summary. Edit those files directly rather than re-running
the setup skill.

### Issue tracker

GitHub issues on `openaustralia/morph`, via the `gh` CLI. See
`docs/agents/issue-tracker.md`.

### Triage labels

The five canonical triage labels, unchanged: `needs-triage`, `needs-info`,
`ready-for-agent`, `ready-for-human` and `wontfix`. All already exist on the
repo. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context. [`GLOSSARY.md`](GLOSSARY.md) at the repo root is the glossary
of morph.io's domain terms, and is opinionated about which words to avoid.
Decisions are recorded as ADRs in `docs/adr/`. See `docs/agents/domain.md`.

## Known rough edges

- `config/routes.rb` wraps `devise_for` in a `Owner.table_exists?` check so
  that migrations can run against a database without the table. Adding routes
  near that block needs care.
- `.rubocop_todo.yml` is inherited by `.rubocop.yml` and holds a backlog of
  already accepted offences, so a clean `rubocop` run does not mean the file
  is clean by the configured rules.
