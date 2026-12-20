# Linux Access Manager (LAM) v2.7.2

Standalone Bash TUI for on-demand Linux user/group/RBAC administration, service access management, audit, and system information.

## Quick start

```bash
sudo bash -c "$(curl -fsSL https://raw.githubusercontent.com/ipunkpras/linux-access-manager/main/lam-quickstart.sh)"
```

LAM runs only when explicitly launched. `--readonly` exposes inspection screens only and hides user, group, role-assignment, service-attachment, RBAC initialization/adoption/repair, and sudoers-regeneration actions. It installs no systemd daemon, background agent, or cron job.

## Lifecycle

- Run: `sudo lam`\n- Read-only inspection mode: `sudo lam --readonly`
- Verify installation metadata: `sudo lam --check-installation`
- Preview cleanup: `sudo lam --purge --dry-run`
- Purge: `sudo lam --purge`
- Purge with an external backup: `sudo lam --purge --backup /mnt/secure-backups/lam-before-purge.tar.gz`

The backup path must be absolute and must not already exist. Store the archive outside LAM directories and transfer it off the server if the server must be left without LAM artifacts.

Purge removes checksum-matching installed files, LAM runtime registry/audit files, and the LAM sudoers file only when its ownership marker is present. Modified or unverified files are preserved and reported. Empty LAM directories are removed; shared parent directories are never recursively deleted.

Purge does NOT delete Linux users, groups, passwords, SSH keys, home directories, systemd unit files, application configuration, or running services. Removing the LAM sudoers file revokes privileges granted by that LAM policy. Existing unrelated sudoers files are not modified.

## Installed locations

- `/opt/linux-access-manager`
- `/usr/local/bin/lam`
- `/usr/local/libexec/lam-service`, `/usr/local/libexec/lam-service-admin`, `/usr/local/libexec/lam-service-operator`
- `/usr/local/sbin/lam-purge`
- `/var/lib/lam/installed-files.sha256`
- `/etc/lam/services.tsv`
- `/etc/lam/rbac/managed-groups.tsv` (root-owned role ownership manifest)
- `/etc/sudoers.d/90-lam-managed`
- `/var/log/lam/audit.jsonl`

No LAM daemon or scheduled task is installed.

## Requirements

Bash 4+, root for privileged operations, standard Linux account utilities, `curl` and `tar` for Quickstart, and `visudo` for sudoers policy validation. The installer does not install OS packages.

## Security scope

LAM-managed roles are not a complete OS security boundary. Review other sudoers files, sudo/wheel memberships, SSH keys, Linux capabilities, container runtime access, service credentials, cron/systemd permissions, and external identity grants independently. Read Only means no sudo grant from LAM; it does not make filesystems globally read-only.

Test in a disposable VM or snapshot before production use. Cross-distribution integration testing is not yet complete.

Startup is inspection-only: launching LAM does not create/migrate managed groups or regenerate sudoers. RBAC Initialization creates only missing, unowned role groups and records their GIDs; pre-existing groups are never silently adopted. For upgrades, use the explicit Adopt Existing Role Groups action after reviewing memberships (Super Admin members receive unrestricted sudo). Health Check reports drift and common external privileged groups. Repair recreates only groups recorded in the ownership manifest and refuses untracked groups or unexpected GID changes. Legacy group migration is intentionally manual.

The default role registry contains Super Admin, Administrator, Operator, and Read Only. Auditor and Backup Operator have been retired; existing groups/memberships are preserved during upgrade and flagged by Health Check for manual review. Role definitions are loaded from `config/rbac/roles.tsv`. The generated sudoers policy uses exact service-wrapper invocations for attached service/action pairs rather than wildcard helper arguments or direct unrestricted `systemctl` rules. Custom role definitions are privileged configuration changes and must be reviewed before deployment.


### Interactive list finder (2.5.4)
Long read-only lists provide case-insensitive substring filtering. Enter an empty query to show all rows, enter a search term to filter, or `:q` to return to the previous menu. Finder is available for account lists, groups, discovered/attached services, role policy, audit events, and system information.
