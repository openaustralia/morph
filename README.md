<p align="center">
  <a href="https://morph.io"><img src="docs/images/readme-banner.png" width="100%" alt="morph.io: take the hassle out of web scraping"></a>
</p>

<h3 align="center">Write, run and schedule web scrapers</h3>

<p align="center"><a href="https://morph.io">morph.io</a> is a scraping platform: a <a href="https://www.heroku.com/">Heroku</a> lookalike system for <a href="https://en.wikipedia.org/wiki/Web_scraping">scrapers</a></p>

<p align="center">
  <a href="https://morph.io"><b>Website</b></a> ·
  <a href="#getting-started">Getting started</a> ·
  <a href="#documentation">Documentation</a> ·
  <a href="https://morph.io/documentation">Using morph.io</a> ·
  <a href="#contributing">Contributing</a> ·
  <a href="#support-our-work">Support our work</a>
</p>

<p align="center">
  <a href="https://github.com/openaustralia/morph/actions/workflows/ruby.yml"><img src="https://github.com/openaustralia/morph/actions/workflows/ruby.yml/badge.svg" alt="CI status"></a>
  <a href="https://qlty.sh/gh/openaustralia/projects/morph"><img src="https://qlty.sh/gh/openaustralia/projects/morph/maintainability.png" alt="Maintainability"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/licence-AGPL--3.0-555555?style=flat-square" alt="Licence: AGPL 3.0"></a>
  <a href="#contributing"><img src="https://img.shields.io/badge/contributions-welcome-6b8e23?style=flat-square" alt="Contributions welcome"></a>
</p>

## Introduction

At the [OpenAustralia Foundation](https://oaf.org.au), our civic tech projects rely on information we can only get by scraping. We've been writing scrapers for years and know, like you do, just how time consuming building and maintaining scrapers can be.

So we made morph.io to look after those scrapers for us and enable collaboration in the open. It's the culmination of everything we've learned.

* **All code and collaboration** through [GitHub](https://github.com/)
* **Write your scrapers** in Ruby, Python, PHP, Perl or JavaScript (NodeJS, PhantomJS)
* **Simple API** to grab data
* **Schedule scrapers** or run manually
* **Process isolation** via [Docker](https://www.docker.com/)
* **Email alerts** for broken scrapers

## Getting started

### Requirements

* A supported version of Ubuntu LTS, macOS/X or MS Windows is required.
* 8 GB of memory is the minimum, 16 GB is recommended
* SSD Disk

### Dependencies

Ruby, Docker, MySQL, SQLite 3, Redis, mitmproxy. (See [Installing Docker](docs/development.md#installing-docker) for more details about installing Docker)

`make up` runs the full Docker environment:

```sh
git clone https://github.com/openaustralia/morph.git
cd morph
make up       # the full Docker environment, at http://localhost:3000
```

Run the specs with `make test`. [Development](docs/development.md) covers everything else, including macOS, coding standards and mail.

> [!TIP]
> You'll need to create an application on GitHub so that morph.io can talk to GitHub. We've pre-filled most of the important fields in [Creating GitHub application](docs/development.md#creating-github-application).

<details>
<summary><a id="if-the-app-wont-start"></a><b>If the app won't start</b></summary>
<br>

Startup fails loudly on purpose, so a broken setup gets noticed instead of hiding behind a container that looks fine.
If setup fails, or takes longer than `START_LIMIT` (5 minutes here, set in `.devcontainer/compose.yaml`), the `web`
container stops, `make up` reports the failure, and the dev container shows an error instead of opening.

To fix it:

1. `make status` shows which container stopped, and `make logs SERVICE=web` shows why.
2. `make shell` opens a shell in a fresh `web` container even when it has stopped, so you can rerun the setup by hand
   and fix the problem.
3. `make up`, or reopen the dev container, to start again.

On a slow machine, a longer limit can go in `.env`, for example `START_LIMIT=20m`.

</details>

<details>
<summary><a id="make-targets"></a><b>Make targets</b></summary>
<br>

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

</details>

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

## Documentation

- <a id="development"></a>[Development](docs/development.md): <a id="testing"></a>[Testing](docs/development.md#testing), <a id="guard-livereload"></a>[Guard Livereload](docs/development.md#guard-livereload), <a id="coding-standards"></a>[Coding standards](docs/development.md#coding-standards), <a id="to-run-style-and-coding-checks"></a>[To run style and coding checks](docs/development.md#to-run-style-and-coding-checks), <a id="to-check-for-security-updates"></a>[To check for security updates](docs/development.md#to-check-for-security-updates), <a id="initial-configuration-of-morph-development-environment"></a>[Initial configuration of morph development environment](docs/development.md#initial-configuration-of-morph-development-environment), <a id="tunnel-github-webhook-traffic-back-to-your-local-development-machine"></a>[Tunnel GitHub webhook traffic back to your local development machine](docs/development.md#tunnel-github-webhook-traffic-back-to-your-local-development-machine), <a id="creating-github-application"></a>[Creating GitHub application](docs/development.md#creating-github-application), <a id="in-a-second-checkout-or-worktree"></a>[In a second checkout or worktree](docs/development.md#in-a-second-checkout-or-worktree), <a id="mail-in-development"></a>[Mail in development](docs/development.md#mail-in-development), <a id="installing-docker"></a>[Installing Docker](docs/development.md#installing-docker), <a id="developing-on-macos-apple-silicon"></a>[Developing on macOS (Apple silicon)](docs/development.md#developing-on-macos-apple-silicon), <a id="installing-vagrant"></a>[Installing Vagrant](docs/development.md#installing-vagrant), <a id="support-for-developers--ci"></a>[Support for developers / CI](docs/development.md#support-for-developers--ci), <a id="data-from-the-old-setup"></a>[Data from the old setup](docs/development.md#data-from-the-old-setup), <a id="rubymine-specific-advice"></a>[RubyMine specific advice](docs/development.md#rubymine-specific-advice), <a id="disable-spring-in-rubymine"></a>[Disable Spring in RubyMine](docs/development.md#disable-spring-in-rubymine)
- <a id="deployment"></a>[Deployment](docs/deployment.md): <a id="deploying-to-production"></a>[Deploying to production](docs/deployment.md#deploying-to-production), <a id="provisioning-using-ansible"></a>[Provisioning using Ansible](docs/deployment.md#provisioning-using-ansible)
- [Testing guide](TESTING.md): automated and manual tests
- [Provisioning](provisioning/README.md): staging and production servers
- [AGENTS.md](AGENTS.md): working knowledge of the codebase for AI coding agents, and a useful orientation for people too
- [Architecture decision records](docs/adr), the [upgrade path](doc/UPGRADE_PATH.md) and the [glossary](GLOSSARY.md)

## Contributing

This repository follows the OpenAustralia Foundation's [contributing guide](https://github.com/openaustralia/.github/blob/main/.github/CONTRIBUTING.md), which covers branches, pull requests, sign-off and how to disclose help from AI tools. Report a bug or suggest a feature in [GitHub issues](https://github.com/openaustralia/morph/issues).

<a href="https://github.com/openaustralia/morph/graphs/contributors"><img src="https://contrib.rocks/image?repo=openaustralia/morph&amp;max=24&amp;columns=12" alt="People who have contributed to morph.io"></a>

## Support our work

We're powered by donations from people like you. Your donations keep morph.io running.

<a href="https://donate.oaf.org.au"><img src="https://img.shields.io/badge/Donate-800000?style=for-the-badge" alt="Donate"></a>
<a href="https://github.com/sponsors/openaustralia"><img src="https://img.shields.io/badge/Sponsor_on_GitHub-24292f?style=for-the-badge&amp;logo=githubsponsors" alt="Sponsor on GitHub"></a>

<sub>OpenAustralia Foundation is an online library and a charity registered with [ACNC](https://www.acnc.gov.au/charity/charities/6bf25724-39af-e811-a960-000d3ad24282/profile), endorsed for charity tax concessions. At this time, donations are **not** tax deductible.</sub>

## Credits

Made with ❤️ by the [OpenAustralia Foundation](https://oaf.org.au) for you.

<a id="copyright--license"></a>

## Licence

Copyright OpenAustralia Foundation Limited. Licensed under the Affero GPL. See the [LICENSE](LICENSE) file for more details.
