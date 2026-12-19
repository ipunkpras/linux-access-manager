# Roles and security scope

LAM manages selected local role groups and a dedicated sudoers drop-in. It is a policy-management convenience, not a complete identity governance or mandatory access-control system.

## System service allowlist
- `snmpd.service`
- `snmptrapd.service`
- `aakore.service`
- `acronis_mms.service`

Administrator receives start/stop/restart/reload; Operator receives status/restart.

## User-service discovery and attachment
LAM enumerates running systemd user services only for local non-root accounts with an active user-manager D-Bus socket at `/run/user/UID/bus`. A root operator can attach or detach a discovered user/unit pair. Attachments are stored in `/etc/lam/user-services.tsv`, owned by root with mode 0600.

Sudoers exposes a dedicated action wrapper for lifecycle operations. The root helper validates action verbs, local account existence and UID >= 1000, service unit syntax, exact registry membership, and active user-manager socket. It executes `systemctl --user` as the owning account through `runuser`. LAM does not grant unrestricted user-manager, runuser, or shell access. Inactive user managers without a live D-Bus socket are not discovered.

Before production use, test with multiple logged-in users on disposable VMs, inspect generated sudoers with `visudo -c`, and retain a recovery console. Review all other sudoers files, sudo/wheel memberships, SSH keys, capabilities, container runtime access, service credentials, cron/systemd permissions, and external identity grants.

Read Only semantics apply only to privileges managed by LAM; they do not enforce filesystem-wide read-only behavior.
