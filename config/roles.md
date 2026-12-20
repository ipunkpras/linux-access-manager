# LAM default role model

Role definitions are loaded from `config/rbac/roles.tsv`. The file is a root-owned installation artifact; edit it only as a controlled configuration change, then run RBAC Health Check and Regenerate/validate sudoers.

| Role | Managed group | Default LAM service permissions |
|---|---|---|
| Super Admin | `lam-dtc-super-admins` | Unrestricted sudo |
| Administrator | `lam-dtc-admins` | Start/stop/restart/reload attached services |
| Operator | `lam-dtc-operators` | Status/restart attached services |
| Read Only | `lam-dtc-readonly` | No sudo grant from LAM |
| Auditor | `lam-dtc-auditors` | No sudo grant from LAM |
| Backup Operator | `lam-dtc-backup-operators` | Status/restart attached services |

## Retired roles\n\nThe `auditor` and `backup-operator` roles are no longer available in the default registry. Existing ownership-manifest records for these roles remain recognized during upgrade so RBAC validation and sudoers regeneration can complete safely. They are excluded from new initialization/adoption and receive no LAM sudoers grants. Existing Linux groups and memberships are deliberately preserved; Health Check warns about these retired groups. Review them and remove the groups manually only after confirming they are unused. RBAC Configuration Repair rewrites the manifest using active roles only, but does not delete retired Linux groups.\n\n## Config-driven role definitions

The TSV registry has four tab-separated columns: role identifier, Linux group, description, and comma-separated service actions. Supported actions are `status`, `start`, `stop`, `restart`, and `reload`; `none` grants no LAM sudo commands. Only the `super-admin` role may use `ALL`. Role and group identifiers are strictly validated, and duplicate identifiers/groups are rejected.

To add a role, add a unique row to the registry and rerun RBAC Initialization only if the installation has not yet been initialized. For an initialized host, use a controlled change: back up the manifest, create the intended group through the reviewed admin process, add its ownership record only after verifying the group identity, then run Health Check and regenerate sudoers. Do not manually add arbitrary command strings; the registry supports only the fixed service action vocabulary.

## Initialization and ownership

Initialization creates only missing role groups and writes `/etc/lam/rbac/managed-groups.tsv` with group name, GID, and role. It refuses to adopt pre-existing groups that are not recorded in the manifest. It does not migrate legacy groups or assign users. The manifest is root-owned mode 0600.

For an upgrade, the explicit **Adopt existing role groups** action adopts only the configured LAM group names, creates missing configured groups, preserves memberships, and records ownership. Review group members before confirming: existing Super Admin members will receive unrestricted sudo once the generated policy is installed.

Repair recreates only missing groups already recorded in the manifest. It refuses untracked groups and unexpected GID changes, preserves memberships for groups that still exist, and regenerates the managed sudoers policy. Legacy groups are left untouched for manual review.

## Service authorization

Attached services are stored in `/etc/lam/services.tsv`, owned by root with mode 0600. Sudoers contains exact wrapper invocations for each attached service and permitted action; it does not grant wildcard helper arguments or direct unrestricted `systemctl` access. The root helper validates action, scope, owner, unit syntax, exact registry membership, local account existence, and active user-manager socket before invoking systemd.

LAM discovers running systemd user services only for local non-root accounts with an active user-manager D-Bus socket at `/run/user/UID/bus`. Inactive user managers without a live bus are not discoverable or controllable.

## Security boundaries

LAM-managed roles are not a complete OS security boundary. Review external sudoers files, sudo/wheel memberships, SSH keys, Linux capabilities, container runtime access, service credentials, cron/systemd permissions, and external identity grants independently. Read Only means no sudo grant from LAM; it does not enforce filesystem-wide read-only behavior.
