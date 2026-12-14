[![CI](https://github.com/openaustralia/morph/actions/workflows/ruby.yml/badge.svg)](https://github.com/openaustralia/morph/actions/workflows/ruby.yml)
[![Maintainability](https://qlty.sh/gh/openaustralia/projects/morph/maintainability.png)](https://qlty.sh/gh/openaustralia/projects/morph)

# morph.io: A scraping platform

* A [Heroku](https://www.heroku.com/) lookalike system for [Scrapers](https://en.wikipedia.org/wiki/Web_scraping)
* All code and collaboration through [GitHub](https://github.com/)
* Write your scrapers in Ruby, Python, PHP, Perl or JavaScript (NodeJS, PhantomJS)
* Simple API to grab data
* Schedule scrapers or run manually
* Process isolation via [Docker](https://www.docker.com/)
* Email alerts for broken scrapers

## Dependencies

Ruby, Docker, MySQL, SQLite 3, Redis, mitmproxy.
(See below for more details about installing Docker)

## Provisioning using Ansible

An ansible playbook is provided to provision:
- staging on a local Vagrant VM
- production

Read the [provisioning README](provisioning/README.md) for further details.

## Requirements

* A supported version of Ubuntu LTS, macOS/X or MS Windows is required.
* 8 GB of memory is the minimum, 16 GB is recommended
* SSD Disk

## Coding Standards

* **Must pass RuboCop** (as configured in `.rubocop.yml`) to encourage good practices
* **Must pass RSpec tests** – please write specs for any new code
* **Be nice to other developers and future you:**
  - **Clear, descriptive naming** - code should tell you what it's doing
  - **Add comments to explain WHY** – when it's not obvious from the code itself
  - **Keep methods small** – ideally one paragraph, definitely under one screen page
  - **Split large files** – keep files <= 400 lines for readability and maintainability
    - See `spec/models/scraper_spec.rb` as an example split file
    - Consider splitting off concerns and domain logic into separate files when other files get too fat

## To run style and coding checks

    make lint     # RuboCop and haml-lint, as CI runs them

## To check for security updates

Either check [Dependabot alerts](https://github.com/openaustralia/morph/security/dependabot)
for the main branch, taking note of when the last check was run, **or** run manually on current branch:

    bundle exec ruby-audit
    bundle exec bundle-audit

### Support for Developers / CI

Docker compose is used to provide redis, elasticsearch and mysql services as required for dev and CI
(use SERVICES to specify which services to start if you don't want them all).
You can customise the docker compose setup by copying `compose.override.yaml-example`
to `compose.override.yaml`. If a port is already in use, or you run more than one worktree at once, see
[Port clashes](AGENTS.md#port-clashes) in AGENTS.md for the variables that move each one.

vagrant is used to provide a local staging environment to test ansible provisioning and capistrano app deployment.

If you don't want to set up ruby on your local host and/or have a different enough docker / mysql / redis version
then `cd /vagrant` within a `vagrant ssh` session to work on the files mapped in from the project root.

### If the app won't start

Startup fails loudly on purpose, so a broken setup gets noticed instead of hiding behind a container that looks fine.
If setup fails, or takes longer than `START_LIMIT` (5 minutes here, set in `.devcontainer/compose.yaml`), the `web`
container stops, `make up` reports the failure, and the dev container shows an error instead of opening.

To fix it:

1. `make status` shows which container stopped, and `make logs SERVICE=web` shows why.
2. `make shell` opens a shell in a fresh `web` container even when it has stopped, so you can rerun the setup by hand
   and fix the problem.
3. `make up`, or reopen the dev container, to start again.

On a slow machine, a longer limit can go in `.env`, for example `START_LIMIT=20m`.

### Data from the old setup

The old `make services-up` kept its data in volumes named `morph-services_*`, which the new stack doesn't use, so
your development database starts empty. To copy the old data across:

    make down
    p=$(docker compose config | sed -n 's/^name: //p')
    for d in mysql redis elasticsearch; do
      docker volume rm "${p}_${d}_data"
      docker run --rm -v "morph-services_${d}_data:/from:ro" -v "${p}_${d}_data:/to" alpine cp -a /from/. /to/
    done
    make up

Once it's working, `docker volume rm morph-services_mysql_data morph-services_redis_data morph-services_elasticsearch_data`
removes the old copies, which `make clean-data` and `make clobber` don't touch.

Compose now reads local changes from `compose.override.yaml` only, so rename an old `docker-compose.override.yml`
to that, or it's ignored.

## Installing Docker

Install either a supported version of [Docker Engine](https://docs.docker.com/engine/install/)
for Ubuntu Linux or [Docker Desktop](https://docs.docker.com/desktop/) for macOS/X or MS Windows
which includes Docker Engine.

On Linux, Your user account should be able to manipulate Docker (just add your user to the `docker` group).

## Developing on macOS (Apple silicon)

Native development on the macOS host is not supported: `Gemfile.lock` only
locks Linux platforms, and `sorbet-static` has no build for current macOS
versions (see
[ADR 0006](docs/adr/0006-containerised-dev-environment-via-devcontainer.md)).
Instead, develop inside the containerised dev environment, which runs the Ruby
containers as linux/amd64 under Rosetta.

1. Install [Docker Desktop](https://docs.docker.com/desktop/) and switch on
   "Use Rosetta for x86/amd64 emulation on Apple Silicon" in its settings.
2. Optionally, adjust the initial configuration below. The containers create it if it's missing.
3. Open the repository in the devcontainer, either with "Reopen in Container"
   in an editor that supports devcontainers, or from a terminal with the
   [devcontainer CLI](https://github.com/devcontainers/cli):

       devcontainer up --workspace-folder .
       make shell

This starts the `web`, `worker` and `faye` containers plus MySQL, Redis and
Elasticsearch with persistent volumes (the same stack as `make up`),
with the Rails server on http://localhost:3000.

Your local SSH agent is forwarded into the container, so Capistrano
deployments run from a devcontainer shell without copying keys into the
container:

    bundle exec cap staging deploy

To run scrapers locally (including the `:docker` specs), pull the scraper
base images and create the scraper network first, from the host:

    make dev-scraper-images
    make dev-scraper-network

Because everything runs under emulation, expect containers to be noticeably
slower than on amd64 hardware.

## Installing Vagrant

Install [VirtualBox](https://www.virtualbox.org/) or other supported virtualization provider.

Then install [Vagrant](https://developer.hashicorp.com/vagrant)

## Make targets

Various make targets have been added for developer convenience when developing on the local host.
To see the current list of targets with descriptions, run

    make help

Morph needs various services to run. We've made things easier for development by using docker
to run Elasticsearch and the other services.

    make services-up

`make up` runs the full Docker environment, `make status` shows what's running and on which ports, `make down`
stops it and keeps the data, `make clean` also forces a rebuild, `make clean-data` also deletes this checkout's
MySQL, Elasticsearch and Redis data (for a worktree you've finished with) and leaves other projects alone, and
`make clobber` does that and then prunes unused Docker images and build cache machine-wide. That prune also removes the scraper images and, when unused, the
`morph` network; `make dev-scraper-images` and `make dev-scraper-network` recreate them.

To get a bash shell in the running web container if you are using the full docker environment:

    docker compose exec web bash -i

To run commands in a temporary container rather than the currently running container, use instead

    docker compose run web --rm -it bash -i

## Initial configuration of morph development environment

`bin/setup` (which the `web` container runs as it starts) copies `config/database.yml` and `.env` from their examples
if they're missing. Run it, or copy them yourself, before running Rails on the host:

    cp config/database.yml.example config/database.yml
    cp env-example .env
    cp env-staging-example .env.staging # if needed
    cp env-staging-example .env.vagrant # if needed

Edit 
* `config/database.yml` with your database settings 
* `.env` with your local environment and vagrant development settings
* `.env.staging` with staging environment settings that differ from `.env`
* `.env.vagrant` with settings for provisioning vagrant that differ from `.env`

The `web` container installs the gems and prepares the database as it starts. To run Rails on the host instead, run
the following, which installs Ruby with mise (preferred) or rbenv, then the gems, and prepares the database:

    make setup

On an Ubuntu or Debian host, if `bundle install` fails, `bin/setup` (which
`make setup` runs) lists the build packages that look to be missing,
for example "Installing rugged 1.5.1 with native extensions" failing with "The
compiler failed to generate an executable file" on Ubuntu 26.04, where the
gem's `mkmf.log` ends with `cannot find -l:libjitterentropy.a` and the fix is
`sudo apt install libjitterentropy3-dev`.

## Repositories

User-facing:

* [openaustralia/morph](https://github.com/openaustralia/morph) - Main application
* [openaustralia/morph-cli](https://github.com/openaustralia/morph-cli) - Command-line morph.io tool
* [openaustralia/scraperwiki-python](https://github.com/openaustralia/scraperwiki-python) - Fork
  of [scraperwiki/scraperwiki-python](https://github.com/scraperwiki/scraperwiki-python) updated to use morph.io naming
  conventions
* [openaustralia/scraperwiki-ruby](https://github.com/openaustralia/scraperwiki-ruby) - Fork
  of [scraperwiki/scraperwiki-ruby](https://github.com/scraperwiki/scraperwiki-ruby) updated to use morph.io naming
  conventions

Docker images:

* [openaustralia/buildstep](https://github.com/openaustralia/buildstep) - Base image for running scrapers in containers

Note - morph builds a docker image using these buildstep images combined with the config files from the scraper to
build a separate docker image for each scraper with all the dependencies ready to go.

### Tunnel GitHub webhook traffic back to your local development machine

We use "ngrok" a tool that makes tunnelling internet traffic to a local development machine easy.
First [download ngrok](https://ngrok.com/download) if you don't have it already. Then,

    make share-web
    # runs: ngrok http 3000

Make note of the ngrok forwarding url (`*.ngrok-free.dev`).

<!-- TODO: Add instructions for debugging and working with callbacks for the GitHub app in development with https://webhook.site -->

### Creating Github Application

You'll need to create an application on GitHub So that morph.io can talk to GitHub. 
We've pre-filled most of the important fields for a few different configurations below:

* [Create GitHub application on your personal account for use in development, port 3000](https://github.com/settings/apps/new?name=Morph.io+(development)&description=Get+structured+data+out+of+the+web&url=http://127.0.0.1:3000&callback_urls[]=http://127.0.0.1:3000/users/auth/github/callback&setup_url=http://127.0.0.1:3000&setup_on_update=true&public=true&webhook_active=false&administration=write&contents=write&emails=read)
* [Create GitHub application on your personal account for use in production](https://github.com/settings/apps/new?name=Morph.io+(your-name)&description=Get+structured+data+out+of+the+web&url=https://morph.io&callback_urls[]=https://morph.io/users/auth/github/callback&setup_url=https://morph.io&setup_on_update=true&public=true&webhook_active=false&webhook_url=https://morph.io/github/webhook&administration=write&contents=write&emails=read)
* On the OpenAustralia foundation, under Settings / Developer settings / GitHub Apps you should see the application already created using:
  * [Create GitHub application on the openaustralia organization for use in production](https://github.com/organizations/openaustralia/settings/apps/new?name=Morph.io&description=Get+structured+data+out+of+the+web&url=https://morph.io&callback_urls[]=https://morph.io/users/auth/github/callback&setup_url=https://morph.io&setup_on_update=true&public=true&webhook_active=false&webhook_url=https://morph.io/github/webhook&administration=write&contents=write&emails=read)

You will need to add and change a few values manually:

* Disable "Expire user authorization tokens"
* Select "Any Account" if you are demoing with a team
* Add extra callback urls (GitHub allows 10 in all, and port wildcards aren't allowed):
  * http://morph.localhost:3000/users/auth/github/callback through to
    http://morph.localhost:3005/users/auth/github/callback, one for each `WEB_PORT` a checkout or worktree may use
    (the address `make status` gives)
  * http://0.0.0.0:3000/users/auth/github/callback  # if you click on the url puma lists on start up
  * <forwarding url noted above>/users/auth/github/callback
  * These use `http`, not `https`, as the development server doesn't serve TLS
* Add an image - you can use the standard logo at `app/assets/images/logo.png` (you can add this after the app is
  created)
* If the webhooks are active and being used in production (currently not the case) then you'll also need to:
  * add a "Webhook secret" for security.
  * add a "Webhook URL" - the ngrok url with `/github/webhook` on the end

For staging servers, you will need to add the callback url.
* User settings switch context to Open Australia (if you have sufficient permissions), otherwise you will need to use 
  an app under your personal or an organisation you have permission for.
* Navigate to Developer Settings
* Under GitHub Apps you should have a Morph.io app
* Click Edit and scroll down to the "Identifying and authorizing users" section
* Click "Add Callback URL" if your url is not already present, eg:
  * `https://morph-staging.thesite.info/users/auth/github/callback`

Next you'll need to fill in some values in the `.env` file which come from the GitHub App that you've just created.

* `GITHUB_APP_ID` - Look for "App ID" near the top of the page. This should be an integer
* `GITHUB_APP_NAME` - Look for "Public link". The name is what appears after "https://github.com/settings/apps/". 
  It's essentially a url happy version of the name you gave the app.
* `GITHUB_APP_CLIENT_ID` - Look for "Client ID" near the top of the page.
* `GITHUB_APP_CLIENT_SECRET` - Go to "Generate a new client secret".
* `GITHUB_APP_INSTALLED_BY` - A user that has installed the app (used by tests)

Also, a private key for the GitHub app is needed. 
This can be generated by clicking the "Generate a private key" button and will be automatically downloaded. 
Move and rename it to `config/morph-github-app.private-key.pem`.

For the staging server it will need to be copied to: 
`deploy@morph-staging:/var/www/shared/config/morph-github-app.private-key.pem`
And it should have permission 0600 and be owned by deploy user.
You may have to add write perms to this file first using
`chmod +w /var/www/shared/config/morph-github-app.private-key.pem`,
if the staging server is a clone of production as otherwise you won't be able to update it.

#### In a second checkout or worktree

`bin/setup` gives a new checkout a `.env` copied from `env-example`, so its `GITHUB_APP_*` values are placeholders
and signing in fails with a 404 from GitHub (the URL shows `client_id=xxxxxxxxxxxxxxxxxxxx`). Copy the
`GITHUB_APP_*` lines from your main checkout's `.env`, and its `config/morph-github-app.private-key.pem`, then
`make up` again so Rails picks them up. Give each checkout a `WEB_PORT` from 3000 to 3005, which the app's
callback URLs cover (see "Creating Github Application").

Now set up the databases, unless the `web` container or `make setup` already has:

    make setup

Now you can start the server

    bundle exec dotenv foreman start

and point your browser at [http://127.0.0.1:3000](http://127.0.0.1:3000)

To get started, log in with GitHub. There is a simple admin interface
accessible at [http://127.0.0.1:3000/admin](http://127.0.0.1:3000/admin). To
access this, run the following to give your account admin rights:

    bundle exec rake app:promote_to_admin

## Testing

`make test` runs the specs CI runs, in the web container. See [TESTING.md](TESTING.md) for automated and manual
testing instructions.

### Guard Livereload

We use Guard and Livereload so that whenever you edit a view in development the web page gets automatically reloaded. 
It's a massive time saver when you're doing design or lots of work in the view. To make it work run

    bundle exec guard

Guard will also run tests when files change. See [TESTING.md](TESTING.md) for
how to control which tests are run.

### Mail in development

By default in development mails are sent to [Mailcatcher](http://mailcatcher.me/). To install

    gem install mailcatcher

## Rubymine specific advice

### Disable Spring in RubyMine:

Under Run → Edit Configurations → your RSpec configuration,
set Environment variable: DISABLE_SPRING=1

## Deploying to production

This section will not be relevant to most people. It will however be relevant if you're deploying to a production
server.

To deploy morph.io to production, normally you'll just want to deploy using Capistrano:

    cap production deploy

Read the [provisioning README](provisioning/README.md) for details of how to provision from updated ansible playbooks.

# Copyright & License

Copyright OpenAustralia Foundation Limited. Licensed under the Affero GPL. See LICENSE file for more details.
