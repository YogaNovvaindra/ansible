#!/usr/bin/env bash
# Loads .env (if present) and runs ansible-playbook with it.
# Usage: scripts/run.sh playbooks/housekeeping.yml [ansible-playbook args...]
set -euo pipefail

cd "$(dirname "$0")/.."

if [[ -f .env ]]; then
  set -a
  # shellcheck disable=SC1091
  source ./.env
  set +a
fi

extra_args=()
if [[ -n "${ANSIBLE_SSH_PASSWORD:-}" ]]; then
  extra_args+=(-e "ansible_password=${ANSIBLE_SSH_PASSWORD}")
fi
if [[ -n "${ANSIBLE_BECOME_PASSWORD:-}" ]]; then
  extra_args+=(-e "ansible_become_password=${ANSIBLE_BECOME_PASSWORD}")
fi

# CEPH_ADMIN_SECRET is exported from .env and read via lookup('env', ...)
# in playbooks/provision.yml.

if [[ ${#extra_args[@]} -gt 0 ]]; then
  exec ansible-playbook "${extra_args[@]}" "$@"
fi
exec ansible-playbook "$@"
