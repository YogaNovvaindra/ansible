# Ansible Infrastructure Playbooks

Minimal Ansible repo for Debian/Ubuntu machines: routine housekeeping, fresh
machine provisioning, and joining MicroK8s worker nodes to an existing cluster.

## Requirements

- Ansible (`ansible-core`)
- The `ansible.posix` collection (used by `playbooks/provision.yml`):

      ansible-galaxy collection install ansible.posix

- SSH access to the managed hosts. Hosts connect as `root` by default, with
  `become` enabled in `ansible.cfg`.

## Layout

    ansible.cfg                              # inventory path, become settings
    .env.example                             # copy to .env (gitignored)
    scripts/run.sh                           # loads .env, then runs ansible-playbook
    inventory/hosts.ini.example              # copy to hosts.ini and fill in hosts
    playbooks/housekeeping.yml               # apt update/upgrade + cleanup
    playbooks/provision.yml                  # fresh host: btop, swap, zram, CephFS
    playbooks/provision-microk8s-worker.yml  # join a node as a MicroK8s worker
    playbooks/provision-microk8s-control-plane.yml  # fresh/DR MicroK8s control plane

## Inventory

Copy the example and add your hosts:

    cp inventory/hosts.ini.example inventory/hosts.ini

`inventory/hosts.ini` is gitignored, so real hostnames and IPs stay local.
Groups:

| Group              | Used by                              | Purpose                                      |
| ------------------ | ------------------------------------ | -------------------------------------------- |
| `apt_hosts`        | `housekeeping.yml`                   | Existing hosts to keep patched and cleaned   |
| `new_hosts`        | `provision.yml`                      | Fresh machines for one-time provisioning     |
| `microk8s_control` | `provision-microk8s-worker.yml`      | Existing MicroK8s control-plane node         |
| `microk8s_control_new` | `provision-microk8s-control-plane.yml` | Fresh/DR control plane to build from scratch |
| `microk8s_workers` | `provision-microk8s-worker.yml`      | Nodes to join to the cluster as workers      |

Playbooks target one group at a time, so adding a host to one workflow never
affects the others.

## Secrets and the wrapper

No credentials live in this repo. Copy the example `.env` and fill in what you
need:

    cp .env.example .env

- `ANSIBLE_PRIVATE_KEY_FILE` - SSH private key path
- `ANSIBLE_SSH_PASSWORD` - optional root SSH password (prefer keys)
- `ANSIBLE_BECOME_PASSWORD` - optional sudo password
- `CEPH_ADMIN_SECRET` - Ceph admin secret key used by `provision.yml`

Always run playbooks through the wrapper so `.env` is loaded:

    scripts/run.sh playbooks/<playbook>.yml

Never commit `.env`, private keys, or vault password files.

## Playbooks

### Housekeeping

Updates and cleans all hosts in `[apt_hosts]`:

    scripts/run.sh playbooks/housekeeping.yml

What it does:

- `apt-get update` with a fresh cache
- `apt-get upgrade` with `upgrade: safe` (never removes packages or installs new ones)
- Lists upgraded packages
- `apt-get autoremove --purge` and `apt-get autoclean`
- Reports hosts needing a reboot

To also reboot hosts where `/var/run/reboot-required` exists:

    scripts/run.sh playbooks/housekeeping.yml -e reboot_after_upgrade=true

### Provision a fresh machine

`playbooks/provision.yml` targets only `[new_hosts]`:

1. Add the new machine to `[new_hosts]` in `inventory/hosts.ini`
2. Make sure `CEPH_ADMIN_SECRET` is set in `.env` (or skip CephFS with
   `-e cephfs_enabled=false`)
3. Run:

       scripts/run.sh playbooks/provision.yml

4. After it succeeds, move the host to `[apt_hosts]` for housekeeping.

What it installs/configures: base packages (`btop`, `zram-tools`, `ncdu`,
`git`, `rsync`, `zip`), swap file, zram, `vm.swappiness`, journald size limit,
and the CephFS mount.

A successful run creates `/etc/.ansible-provisioned`. Later runs skip that host
unless `-e force_provision=true` is passed.

### Provision a MicroK8s worker

`playbooks/provision-microk8s-worker.yml` targets only `[microk8s_workers]` and
joins each node to an existing cluster as a worker. It uses the first host in
`[microk8s_control]` to generate the join token and verify node readiness.

1. Ensure the cluster on the control plane is healthy (`microk8s status --wait-ready`)
2. Add the control-plane node to `[microk8s_control]` and the new worker(s) to
   `[microk8s_workers]` in `inventory/hosts.ini`
3. Run:

       scripts/run.sh playbooks/provision-microk8s-worker.yml

4. After it succeeds, add the worker to `[apt_hosts]` for housekeeping.

What it does:

- Ensures `snapd` is installed
- Installs the MicroK8s snap (`microk8s_channel`, default `stable`)
- Adds a non-root login user to the `microk8s` group
- Waits for MicroK8s services to be ready
- Generates a join token on the control plane and runs
  `microk8s join <endpoint> --worker`
- Waits for the node to report `Ready` on the control plane

MicroK8s bundles its own runtime dependencies (containerd, CNI, kube-proxy,
networking), so no host kernel module or sysctl setup is needed. The join is
idempotent: if the node is already registered on the control plane, the
playbook skips the join and only waits for readiness.

Override defaults with extra vars:

    scripts/run.sh playbooks/provision-microk8s-worker.yml \
      -e microk8s_channel=1.32/stable \
      -e microk8s_control_host=kube-1

Other variables: `microk8s_join_token_ttl` (seconds, default `3600`) and
`microk8s_ready_timeout` (seconds, default `300`). The worker must be able to
reach the control plane on TCP port `25000` for `microk8s join` to work.

### Provision a MicroK8s control plane (DR / fresh cluster)

`playbooks/provision-microk8s-control-plane.yml` targets only
`[microk8s_control_new]` and builds a standalone control plane from scratch
with the settings used by the existing cluster, for disaster recovery.

1. Add the DR host to `[microk8s_control_new]` in `inventory/hosts.ini`
   (do not reuse `[microk8s_control]`, which points at the live cluster)
2. Run:

       scripts/run.sh playbooks/provision-microk8s-control-plane.yml

What it does:

- Installs the MicroK8s snap (`latest/stable` by default)
- Changes the Calico pod CIDR (`microk8s_pod_cidr`, default `10.41.0.0/16`)
  and kube-proxy cluster CIDR, then recreates the Calico IP pool if it was
  bootstrapped with the old CIDR
- Optionally sets `--node-ip` on kubelet when `microk8s_node_ip` is provided
- Enables only the default addons: `dns` and `metrics-server`
- Sets the CoreDNS forwarders (`microk8s_dns_forwarders`, default
  `10.1.1.50 10.1.1.1`) and restarts CoreDNS
- Saves the admin kubeconfig to `microk8s_kubeconfig_path` (default
  `/root/.kube/config`, mode `0600`)

Other addons and workloads (cert-manager, MetalLB, Helm releases, etc.) are
expected to be managed by ArgoCD, so the playbook does not enable them.

Override defaults as needed:

    scripts/run.sh playbooks/provision-microk8s-control-plane.yml \
      -e microk8s_pod_cidr=10.41.0.0/16 \
      -e microk8s_node_ip=203.0.113.10 \
      -e '{"microk8s_dns_forwarders":["1.1.1.1","8.8.8.8","9.9.9.9"]}'
