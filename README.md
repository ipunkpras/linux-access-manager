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
