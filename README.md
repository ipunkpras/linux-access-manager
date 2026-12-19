# Linux Access Manager (LAM) v2.3.0

Standalone Bash TUI for managing local Linux users, groups, LAM-managed role membership, sudoers policy, audit logs, and system information.

## Quick start

Install and launch LAM with one command:

```bash
sudo bash -c "$(curl -fsSL https://raw.githubusercontent.com/ipunkpras/linux-access-manager/main/lam-quickstart.sh)"
```

The quickstart is self-contained: it downloads a source archive pinned to a reviewed commit, validates required files and Bash syntax, stages the application under `/opt`, installs `/usr/local/bin/lam`, and launches the TUI. It requires root privileges, `curl`, and `tar`; it does not require `unzip`, Git, Python, or Node.js. Review the script before running it as root. The source commit is pinned and should only be updated after review.

## Features
- List, inspect, create, edit and delete local users.
- Create groups and manage memberships with numbered group selection.
- Manage four LAM role groups, system service policies, and attached user-service policies.
- Review audit logs and system information.
- Native Bash + ANSI TUI; no external TUI framework.
- Incremental menu navigation with arrow keys or j/k, Enter to select, and Esc/q to return.
- Launcher resolves its real path, including invocation through the installed symlink.

## Requirements
- Bash 4+.
- Root privileges for account and sudoers operations.
- Standard Linux account utilities: getent, id, useradd, usermod, userdel, groupadd, gpasswd and passwd.
- curl and tar for installation. The installer does not install OS packages.
- visudo is required to generate and validate the managed sudoers policy.

## Manual installation

Review and run the installer:

```bash
curl -fsSLO https://raw.githubusercontent.com/ipunkpras/linux-access-manager/main/install.sh
less install.sh
sudo bash install.sh
sudo lam
```

Both installation commands delegate to the same pinned Quickstart implementation. The Quickstart reads the version from the source VERSION file and verifies it matches LAM_VERSION in the launcher before installing. install.sh is a compatibility wrapper and contains no independent version or installation logic.

## Installed locations

| Path | Purpose |
|---|---|
| `/opt/linux-access-manager` | Application |
| `/usr/local/bin/lam` | Executable symlink |
| `/var/log/lam/audit.jsonl` | Audit log |
| `/etc/sudoers.d/90-lam-managed` | LAM-managed sudoers |

LAM runs on demand as a CLI/TUI. It is not a systemd service.

## Default role model

| Role | LAM-managed privilege |
|---|---|
| Super Admin | Unrestricted sudo |
| Administrator | Start/stop/restart/reload SNMP and Acronis services |
| Operator | Status/restart SNMP and Acronis services |

| Read Only | No sudo grant from LAM |

## User-service management
LAM discovers running `systemctl --user` services for local users with active user-manager D-Bus sockets. A root operator can attach or detach discovered `*.service` units. Administrator receives start/stop/restart/reload; Operator receives status/restart. Actions are dispatched through a root-owned helper that validates the user/unit pair against `/etc/lam/user-services.tsv`.

Discovery is limited to active user managers. Inactive or lingering user managers without a live D-Bus socket are not enumerated. User services are operated in the context of their owning account.

## Security scope
LAM-managed roles are not a complete OS security boundary. Review all other sudoers files, sudo/wheel memberships, SSH keys, Linux capabilities, Docker/container runtime access, service credentials, cron/systemd permissions, and external identity grants independently. Read Only does not make filesystems globally read-only. Developer does not automatically grant application-directory access.

Role changes affect only LAM's four managed groups. Managed services: `snmpd.service`, `snmptrapd.service`, `aakore.service`, and `acronis_mms.service`. Confirm unit names and generated command paths on the target host. New group memberships apply after a new login session.

## Validation
Run:

```bash
bash tests/syntax-check.sh
```

Test in a disposable VM or snapshot before production use. Cross-distribution integration testing is not yet complete.

See [CHANGELOG.md](CHANGELOG.md) and [docs/ROLES-AND-SECURITY.md](docs/ROLES-AND-SECURITY.md).
