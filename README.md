<<<<<<< HEAD
# Linux Access Manager (LAM) v2.1.0

Modern Clack-inspired terminal UI implemented in native Bash + ANSI escape sequences.

## Dependency policy

LAM does not require Gum, Node.js, npm, Python, Vite, Astro, Bubble Tea, or another UI framework.

It uses Bash plus standard Linux account/system utilities. Core account tools required at runtime:
`getent`, `id`, `useradd`, `usermod`, `userdel`, `groupadd`, `gpasswd`, `passwd`, `awk`, `grep`, `cut`, `date`, and `install`.

`sudo`/`visudo` are optional for user/group CRUD, but required to generate and validate the managed sudoers policy. LAM will refuse to install a sudoers file if `visudo` is unavailable.

## Run

```bash
chmod +x lam
sudo ./lam
```

Run from the extracted project directory; keep the `core/` and `ui/` directories beside `lam`.

## UI controls

- Up/Down arrows or `k`/`j`: navigate
- Enter: select
- `q` or Escape: back/exit
- Non-interactive terminals receive a numbered menu fallback.

## Managed paths

- Sudoers: `/etc/sudoers.d/90-lam-managed`
- Audit log: `/var/log/lam/audit.jsonl`
- Managed groups: `lam-super-admins`, `lam-admins`, `lam-operators`, `lam-developers`, `lam-readonly`

## Security notes

- Only Super Admin receives unrestricted sudo from LAM.
- Administrator and Operator receive narrow example allowlists for `systemctl` on nginx. Review service names and command paths for the target host.
- Developer and Read Only do not receive sudo from LAM. They are not sandboxed or made globally read-only.
- Changing LAM role removes only LAM-managed role-group memberships. It does not remove unrelated sudo/wheel membership, custom sudoers grants, capabilities, container access, SSH credentials, or privileges from other systems.
- New group memberships take effect on a new login session.
- Test in a disposable VM before production rollout. This release has not been integration-tested across every distribution.

## Compatibility

Designed for common Linux distributions using shadow-utils and `getent`. Package manager differences are irrelevant because LAM does not install packages. Distro-specific command paths and sudoers policies still require review.
=======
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
