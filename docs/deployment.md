# Deployment

## Deploying to production

This section will not be relevant to most people. It will however be relevant if you're deploying to a production
server.

**On the `main2026` branch there is no `production` stage, so `cap production deploy` does not work there.**
That branch deploys to the rehearsal server at new.morph.io with `cap rehearsal deploy`.
The rehearsal stage is retired at cutover, when the cutover merge adds a `production` stage and the first production deploy goes straight to `/srv/www/production`.
See [`env-rehearsal-example`](../env-rehearsal-example) for the settings that stop the rehearsal server acting as production,
and the [rehearsal smoke test](rehearsal-smoke-test.md) for what to check after a deploy.

On `main`, to deploy morph.io to production, normally you'll just want to deploy using Capistrano:

    cap production deploy

Read the [provisioning README](../provisioning/README.md) for details of how to provision from updated ansible playbooks.

## Provisioning using Ansible

An Ansible playbook is provided to provision:
- staging on a local Vagrant VM
- production

Read the [provisioning README](../provisioning/README.md) for further details.
