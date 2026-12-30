# Ansible Housekeeping

Minimal Ansible repo for routine Debian/Ubuntu housekeeping: `apt update`, package upgrades, cleanup, and optional reboot reporting.

## Layout

    ansible.cfg
    .env.example                 # copy to .env (gitignored) for secrets
    scripts/run.sh               # loads .env then runs ansible-playbook
    inventory/hosts.ini          # hosts under [apt_hosts]
    playbooks/housekeeping.yml   # apt update/upgrade + cleanup
    playbooks/provision.yml      # fresh machine: btop, swap, zram, cephfs

## Secrets

This repo is meant to be public, so no credentials live in it. Copy `.env.example`
to `.env` (gitignored) and fill in what you need:

    cp .env.example .env
    # edit .env

- `ANSIBLE_PRIVATE_KEY_FILE` - SSH key path (picked up natively by Ansible)
- `ANSIBLE_SSH_PASSWORD` - optional root SSH password (prefer keys)
- `ANSIBLE_BECOME_PASSWORD` - optional sudo password

Always run through the wrapper so `.env` is loaded:

    scripts/run.sh playbooks/housekeeping.yml

Never commit `.env`, keys, or vault password files (see `.gitignore`).
`inventory/hosts.ini` is gitignored too, so real server IPs/hostnames stay local.
Copy `inventory/hosts.ini.example` to `inventory/hosts.ini` and fill in your hosts.

## Usage

1. Hosts are in `inventory/hosts.ini` under `[apt_hosts]` (all as `root`).
2. Run the playbook:

       scripts/run.sh playbooks/housekeeping.yml

3. To reboot hosts when `/var/run/reboot-required` exists:

       scripts/run.sh playbooks/housekeeping.yml -e reboot_after_upgrade=true

## Provision a fresh machine

`playbooks/provision.yml` targets **only** the `[new_hosts]` group, so your
existing `[apt_hosts]` machines are never touched. To provision a new machine:

1. Add it to `[new_hosts]` in `inventory/hosts.ini`
2. Run:

        # CEPH_ADMIN_SECRET must be set in .env for CephFS
        scripts/run.sh playbooks/provision.yml

3. After it succeeds, move the host to `[apt_hosts]` (and set
   `cephfs_enabled=false` for hosts outside the Ceph network if needed).

Provisioned hosts get a marker file `/etc/.ansible-provisioned`; a re-run skips
them unless `-e force_provision=true` is passed.

## What it does

- `apt-get update` (fresh cache each run)
- `apt-get upgrade` with `upgrade: safe` (never removes packages or installs new ones)
- `apt-get autoremove --purge` and `apt-get autoclean`
- Reports hosts needing a reboot; reboots only if `reboot_after_upgrade=true`
