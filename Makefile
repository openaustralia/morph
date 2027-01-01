.PHONY: all clean help lint \
        production-check rehearsal-deploy production-provision \
        roles setup services-up up down status logs shell \
	staging-deploy staging-provision \
        share-web test vagrant-plugins venv \
	all-tests console clean-data clobber \
	typecheck generate-rbi clobber-rbi clean-rbi \
	dev-scraper-images dev-scraper-network ssh-known-hosts
VENV := .venv/bin
SHELL := /bin/bash
PYTHON_VERSION := $(shell cat .python-version 2>/dev/null || echo "python3")
# So inventory uses .venv
export PATH := $(CURDIR)/$(VENV):$(PATH)

all: help

venv: .venv/bin/activate

.venv/bin/activate: provisioning/requirements.txt
	test -d .venv || virtualenv -p $(PYTHON_VERSION) .venv
	${VENV}/pip install --upgrade pip
	${VENV}/pip install -Ur provisioning/requirements.txt
	touch .venv/bin/activate

roles: provisioning/.roles-installed

provisioning/.roles-installed: venv provisioning/requirements.yml
	${VENV}/ansible-galaxy install -r provisioning/requirements.yml -p provisioning/roles
	touch provisioning/.roles-installed

ANSIBLE_TAGS := $(shell echo "$(TAGS)" | sed 's/[^A-Z0-9_]\+/,/gi' | sed 's/,\+/,/g' | sed 's/^,//' | sed 's/,$$//')
ANSIBLE_SKIP_TAGS := $(shell echo "$(SKIP_TAGS)" | sed 's/[^A-Z0-9_]\+/,/gi' | sed 's/,\+/,/g' | sed 's/^,//' | sed 's/,$$//')
ANSIBLE_START_TASK := $(if $(START_AT_TASK),*$(shell echo "$(START_AT_TASK)" | sed 's/[^A-Z0-9_]\+/*/gi')*,)

# Build ansible-playbook options just like Vagrantfile
ANSIBLE_OPTS :=
ifdef ANSIBLE_TAGS
ANSIBLE_OPTS += --tags "$(ANSIBLE_TAGS)"
$(info INFO: Only running TAGS: $(ANSIBLE_TAGS))
endif
ifdef ANSIBLE_SKIP_TAGS
ANSIBLE_OPTS += --skip-tags "$(ANSIBLE_SKIP_TAGS)"
$(info INFO: Skipping TAGS: $(ANSIBLE_SKIP_TAGS))
endif
ifdef ANSIBLE_VERBOSE
ANSIBLE_OPTS += -$(ANSIBLE_VERBOSE)
$(info INFO: Setting verbose: -$(ANSIBLE_VERBOSE))
endif
ifdef ANSIBLE_START_TASK
ANSIBLE_OPTS += --start-at-task "$(ANSIBLE_START_TASK)"
$(info INFO: Starting at task matching: $(ANSIBLE_START_TASK))
endif

help: ## This help dialog.
	@IFS=$$'\n' ; \
	help_lines=(`fgrep -h "##" $(MAKEFILE_LIST) | fgrep -v fgrep | sed -e 's/\\$$//' | sed -e 's/##/:/'`); \
	printf "%-30s %s\n" "Target" "Description" ; \
	printf "%-30s %s\n" "------" "-----------" ; \
	for help_line in $${help_lines[@]}; do \
		IFS=$$':' ; \
		help_split=($$help_line) ; \
		help_command=`echo $${help_split[0]} | sed -e 's/^ *//' -e 's/ *$$//'` ; \
		help_info=`echo $${help_split[2]} | sed -e 's/^ *//' -e 's/ *$$//'` ; \
		printf '\033[36m'; \
		printf "%-30s %s" $$help_command ; \
		printf '\033[0m'; \
		printf "%s\n" $$help_info; \
	done

 # Ensure required Vagrant plugins are installed
vagrant-plugins:
	@installed_plugins=$$(vagrant plugin list); \
	for plugin in vagrant-hostsupdater vagrant-disksize vagrant-vbguest; do \
		if echo "$$installed_plugins" | grep -q $$plugin; then \
			[ "$(MAKECMDGOALS)" != "vagrant-plugins" ] || echo "$$plugin plugin is already installed"; \
		else \
			vagrant plugin install $$plugin; \
		fi; \
	done

vagrant-up: venv roles vagrant-plugins ## launch local vagrant VM
	vagrant up local

vagrant-provision: venv roles vagrant-plugins ## Provision local vagrant VM using ansible
	vagrant provision local

staging-provision: venv roles ## Provision staging using ansible
	${VENV}/ansible-playbook --user=root $(ANSIBLE_OPTS) --inventory-file=provisioning/inventory/staging.py provisioning/playbook.yml

production-provision: venv roles ## Provision production using ansible
	${VENV}/ansible-playbook --user=root $(ANSIBLE_OPTS) --inventory-file=provisioning/inventory/production provisioning/playbook.yml

production-check: venv roles ## Dry-run the ansible playbook against production (--check --diff, makes no changes)
	${VENV}/ansible-playbook --user=root $(ANSIBLE_OPTS) --check --diff --inventory-file=provisioning/inventory/production provisioning/playbook.yml

vagrant-deploy: ## Deploy app to local vagrant VM
	bundle exec cap local deploy

staging-deploy: ## Deploy app to staging
	bundle exec cap staging deploy

rehearsal-deploy: ## Deploy app to the rehearsal stage (new.morph.io)
	bundle exec cap rehearsal deploy

# The ruby containers bind-mount this file, and compose is told not to invent a
# missing source (see .devcontainer/compose.yaml), so a host that has never used ssh
# needs it created before anything starts. The devcontainer does this for itself
# through initializeCommand.
ssh-known-hosts:
	@[ -d "$${HOME}/.ssh" ] || mkdir -m 700 "$${HOME}/.ssh"
	@touch "$${HOME}/.ssh/known_hosts"

# On Apple silicon (containerd image store) the buildstep tags that are
# manifest lists must be pulled by their amd64 manifest digest, or the
# legacy builder used for scraper compiles fails with "no match for
# platform in manifest" (see ADR 0006).
dev-scraper-images: ## Pull the buildstep scraper base images in a form that works in the containerised dev environment
	for tag in cedar-14 heroku-18 heroku-24 heroku-26; do \
		digest=$$(docker buildx imagetools inspect openaustralia/buildstep:$$tag --format '{{ if .Manifest.Manifests }}{{ range .Manifest.Manifests }}{{ if and (eq .Platform.Architecture "amd64") (eq .Platform.OS "linux") }}{{ .Digest }}{{ end }}{{ end }}{{ end }}'); \
		if [ -n "$$digest" ]; then \
			docker pull openaustralia/buildstep@$$digest && \
			docker tag openaustralia/buildstep@$$digest openaustralia/buildstep:$$tag; \
		else \
			docker pull --platform linux/amd64 openaustralia/buildstep:$$tag; \
		fi; \
	done

# Morph::DockerRunner creates this network with subnet 192.168.0.0/16, which
# fails on a dev machine where any other Docker network already sits in that
# range. Pre-creating it without a fixed subnet lets Docker pick a free one;
# the app uses the network if it already exists.
dev-scraper-network: ## Create the "morph" scraper network with an auto-allocated subnet (dev machines only)
	docker network inspect morph >/dev/null 2>&1 || \
		docker network create --driver bridge \
			-o com.docker.network.bridge.name=morph \
			-o com.docker.network.bridge.enable_icc=false \
			morph

# CI runs just the backing services, without the Ruby containers.
ci-services-up:
	COMPOSE_PROJECT_NAME=morph-ci docker compose -f .devcontainer/services.yaml up --build --wait -d redis elasticsearch

# Native Linux Docker (not Docker Desktop, Linux included, which handles both itself) needs two things passed from
# the host, unless they're already set in the shell or .env. Neither is saved to .env, as both vary by machine.
# - SSH_AGENT_SOCK, as compose.yaml's default is Docker Desktop's path. With no agent, /dev/null lets the containers
#   start; only deploys need the agent.
# - DOCKER_GID, the docker socket's group, which the image is built with so it can run scrapers and the Docker specs.
LINUX_HOST := if [ "$$(uname)" = Linux ] && [ "$$(docker info --format '{{.OperatingSystem}}' 2>/dev/null)" != "Docker Desktop" ]; then \
	{ [ -n "$$SSH_AGENT_SOCK" ] || grep -qs '^SSH_AGENT_SOCK=' .env || export SSH_AGENT_SOCK="$${SSH_AUTH_SOCK:-/dev/null}"; }; \
	{ [ -n "$$DOCKER_GID" ] || grep -qs '^DOCKER_GID=' .env || export DOCKER_GID="$$(stat -c %g /var/run/docker.sock)"; }; fi;

# Runs a command in the web container, or in a fresh one if it has stopped (rebuilt first if, say, DOCKER_GID changed)
in_web = if [ -n "$$(docker compose ps -q --status running web)" ]; then docker compose exec web $(1); else $(LINUX_HOST) docker compose run --build --rm web $(1); fi

# For running Rails on the host. mise is preferred, rbenv works too; both read .ruby-version (mise via mise.toml).
setup: services-up ## Install Ruby (with mise or rbenv), gems and config, and prepare the database, to run Rails on the host
	bin/setup-ruby
	bin/setup --skip-server

# The stack is defined in .devcontainer/compose.yaml (see "Docker development environment" in AGENTS.md).
# --wait returns once every service passes its healthcheck, so the next command can use them straight away.
up: ssh-known-hosts ## Start everything, including the app on port 3000, once it's ready
	$(LINUX_HOST) docker compose up --build --wait -d
services-up: ## Start MySQL, Redis and Elasticsearch only (SERVICES="redis elasticsearch" to skip MySQL)
	docker compose up --build --wait -d $${SERVICES:-mysql redis elasticsearch}
down: ## Stop and remove the containers, keeping the data
	docker compose down --remove-orphans
status: ## Show each container's health, the host ports it's published on, and where to browse
	@docker compose ps -a --format 'table {{.Service}}\t{{.Status}}\t{{.Ports}}'
	@echo; p=$$(docker compose port web 3000 2>/dev/null | sed 's/.*://'); [ -z "$$p" ] || { \
	echo "Web:   http://morph.localhost:$$p/ (sign in with GitHub; the app's set up in .env, see \"Creating Github Application\" in README.md)"; \
	echo "Admin: http://morph.localhost:$$p/admin/ (make shell, then bundle exec rake app:promote_to_admin; Sidekiq is at /admin/jobs)"; }
logs: ## Follow the logs of every container (or SERVICE=web for one)
	docker compose logs -f $(SERVICE)
shell: ## Open a shell in the web container, or in a fresh one if it has stopped (e.g. after a failed start)
	@$(call in_web,bash -i)

# The same checks as CI, in the web container; see "Running the tests" in AGENTS.md
test: ## Run the specs as CI does, after resetting the test database (ARGS=spec/models/scraper_spec.rb:42 to narrow)
	@$(call in_web,bin/rails db:create db:test:prepare)
	@$(call in_web,env DONT_RUN_DOCKER_TESTS=1 RUN_SLOW_TESTS=1 DONT_RUN_GITHUB_TESTS=1 bin/rspec $(ARGS))
all-tests: ## (SLOW) Run every spec, including the Docker ones (after make dev-scraper-images dev-scraper-network)
	@$(call in_web,bin/rails db:create db:test:prepare)
	@$(call in_web,env RUN_SLOW_TESTS=1 bin/rspec $(ARGS))
lint: ## Run RuboCop and haml-lint as CI does (ARGS=<paths> for RuboCop on just those)
	@$(call in_web,$(if $(ARGS),bundle exec rubocop $(ARGS),bash -c 'bundle exec rubocop && bundle exec haml-lint'))
console: ## Open a Rails console in the web container
	@$(call in_web,bin/rails console)
typecheck: ## Run Sorbet (not yet a CI check, so it may report errors that predate your change)
	@$(call in_web,bundle exec srb tc)
# Tapioca loads the app and checks its migrations, so the database is prepared first (a fresh worktree has none).
generate-rbi: ## Regenerate the Sorbet RBIs for gems, then for Rails DSLs
	@$(call in_web,bin/rails db:prepare)
	@$(call in_web,bin/tapioca gem)
	@$(call in_web,bin/tapioca dsl)
clobber-rbi: ## Delete every generated RBI (sorbet/rbi/gems and dsl), keeping the hand-written ones, to force regeneration
	@rm -rf sorbet/rbi/gems sorbet/rbi/dsl
clean-rbi: ## Delete only the gem RBIs (sorbet/rbi/gems) for versions not in Gemfile.lock (PREVIEW=1 to only list them)
	@for f in sorbet/rbi/gems/*.rbi; do \
	  b=$$(basename "$$f" .rbi); n=$${b%%@*}; v=$${b#*@}; v=$${v%%-*}; \
	  grep -Eq "^    $$n \($$v[-)]" Gemfile.lock || $(if $(PREVIEW),echo,rm -v) "$$f"; \
	done

# Everything this checkout built, so the next `make up` rebuilds from scratch. The data is kept.
# VS Code's dev container builds its own images on top of compose's. Only this project's containers say which
# they are, so they're noted before `down` removes them.
clean: ## Remove containers, built images (VS Code's too), gems, venv, installed roles, logs and rails tmp/cache, keeping the data
	@if ! docker info >/dev/null 2>&1; then echo "Docker isn't running, so its containers and images are left alone"; else \
	p=$$(docker compose config | sed -n 's/^name: //p'); \
	vsc=$$(docker ps -a --filter "label=com.docker.compose.project=$$p" --format '{{.Image}}' | grep '^vsc-' | sort -u); \
	docker compose down --remove-orphans --rmi local && \
	docker volume rm --force "$${p}_gem_cache" && \
	{ [ -z "$$vsc" ] || docker rmi --force $$vsc; }; fi
	[ -f provisioning/requirements.yml ] && $(VENV)/ansible-galaxy remove -r provisioning/requirements.yml -p provisioning/roles || true
	rm -rf .venv provisioning/.roles-installed tmp/cache
	rm -f log/*.log
# For a checkout you're finished with, or whose databases you want to start again. Touches only this project,
# and not the scraper data in db/scrapers, which isn't a volume.
clean-data: clean ## Also remove this checkout's data (MySQL, Elasticsearch, Redis), leaving other projects alone
	docker compose down --volumes
# Reaches past this checkout, for after switching branches or changing dependencies. Other projects lose only
# download and build time, as volumes (where their databases live) are never pruned.
clobber: clean-data ## Also remove all stopped containers, unused images and build cache machine-wide
	@echo "Pruning stopped containers, unused images and build cache from ALL projects (volumes are kept)"
	docker system prune --all --force
	@echo "Run make dev-scraper-images dev-scraper-network again before running scrapers or the docker specs"

share-web: ## Share web server on port 3000 to the internet (use PORT=N to use an alternative port)
	ngrok http $${PORT:-3000}

mailcatcher: ## run mailcatcher to catch development emails
	bundle exec mailcatcher
