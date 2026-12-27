# Deployment

## Deploying to production

This section will not be relevant to most people. It will however be relevant if you're deploying to a production
server.

To deploy morph.io to production, normally you'll just want to deploy using Capistrano:

    cap production deploy

Read the [provisioning README](../provisioning/README.md) for details of how to provision from updated ansible playbooks.

## Provisioning using Ansible

An Ansible playbook is provided to provision:
- staging on a local Vagrant VM
- production

Read the [provisioning README](../provisioning/README.md) for further details.
