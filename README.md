# Linux Access Manager (LAM)

Standalone Bash TUI for managing local Linux users, groups, role-based sudo policy, audit logs, and system information.

## Features
- List, inspect, create, edit and delete local users.
- Create groups and manage memberships.
- Manage LAM role groups and a managed sudoers drop-in.
- Review audit logs and system information.
- Native Bash + ANSI TUI. No external TUI framework.
- Incremental menu rendering in v2.2.1: redraw only the previous and current selection rows.
- Arrow keys or j/k navigation, Enter to select, Esc/q to return to the parent menu.

## Requirements
- Bash 4+.
- Root privileges for account and sudoers operations.
- ANSI-compatible terminal.
- `curl` and `unzip` for the installer. The installer does not install OS packages.

## Installation
```bash
curl -fsSL https://raw.githubusercontent.com/ipunkpras/linux-access-manager/main/install.sh | sudo bash
sudo lam
```

To inspect before running:
```bash
curl -fsSLO https://raw.githubusercontent.com/ipunkpras/linux-access-manager/main/install.sh
less install.sh
sudo bash install.sh
```

## Installed locations

| Path | Purpose |
|---|---|
| `/opt/linux-access-manager` | Application |
| `/usr/local/bin/lam` | Executable symlink |
| `/var/log/lam/audit.jsonl` | Audit log |
| `/etc/sudoers.d/90-lam-managed` | LAM-managed sudoers |

LAM runs on demand as a CLI/TUI. It is not a systemd service.

## Security scope
LAM-managed roles and sudoers entries are not a complete OS security boundary. Review other sudoers files, sudo/wheel memberships, SSH keys, Linux capabilities, Docker socket access, service credentials, cron/systemd permissions, and external identity grants independently. A read-only role does not make all filesystems globally read-only.

## Validation
Run the syntax checker:
```bash
bash tests/syntax-check.sh
```

Test in a disposable VM or snapshot before production use. Cross-distribution integration testing is not yet complete.

Current release baseline: **v2.2.1**. See [CHANGELOG.md](CHANGELOG.md).
