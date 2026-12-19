# Changelog

## v2.3.0
- Discover running systemd user services for active local user managers.
- Allow root-operated LAM UI to attach/detach discovered user units in a root-owned registry.
- Add a restricted action wrapper and root helper validating user, unit, action, active user-manager socket, and registry membership.
- Extend Administrator and Operator policies to attached user services.

## v2.2.13
- Replace the Nginx service allowlist with SNMP and Acronis systemd units.
- Administrator can start, stop, restart, and reload the four allowlisted units.
- Operator can check status and restart the four allowlisted units.
- Remove stale references to the retired Developer role from RBAC membership/status handling.

## v2.2.12
- Remove Developer from LAM-managed RBAC roles and assignment menu.
- Keep legacy developer groups and memberships untouched; report them for manual review rather than deleting or migrating them.

## v2.2.11
- Rename managed RBAC groups to the `lam-dtc-*` namespace.
- Ensure all four managed role groups during startup and generate/validate the LAM sudoers policy.
- Migrate memberships from legacy role groups; remove empty legacy groups and retain legacy groups used as primary groups.

## v2.2.10 installer hardening
- Copy VERSION manifest into the installation and verify installed manifest and launcher versions after activation.
- Print the exact source commit used by Quickstart.

## v2.2.10 maintenance
- Centralize application version metadata in VERSION and validate it against the launcher.
- Make install.sh delegate to the canonical Quickstart to prevent installer/version drift.
- Add source and installer consistency checks to CI.

## v2.2.10
- Fix literal `\\n` output in account inventory table; render each account on its own line.

## v2.2.9
- Add separate regular-user, system/service-account, and all-account inventory views.
- Classify accounts using UID_MIN, UID 0/65534, and non-interactive login shells.
- Protect critical system identities from deletion and add an explicit warning for service-account deletion.
- Restrict interactive user selectors to regular interactive accounts.

## v2.2.8
- Expand Review User into a best-effort security review with account status, group risk indicators, sudo findings, and SSH authorized-key count.
- Add a consistent `:q`, `:back`, or `:cancel` action to line-based prompts.
- Apply clean cancellation handling to user selection, group selection, user creation/editing/deletion, group creation/membership, confirmations, and role assignment.

## v2.2.7
- Add a numbered group picker to group membership add/remove workflows.
- Allow group selection by list number or exact group name.

## v2.2.6
- Show a numbered list of regular Linux users before shared username-selection prompts.
- Allow selection by list number or exact username across user, group-membership, and role-assignment workflows.


## v2.2.5
- Make Quickstart self-contained; it no longer downloads or executes a separate installer script.
- Pin the source archive to a reviewed commit and validate source files and Bash syntax before installation.
- Extract directly into the existing temporary directory, eliminating the nested extraction-path failure.
- Remove the `unzip` dependency from the one-command Quickstart path.


## v2.2.4
- Replace ZIP/unzip distribution with GitHub TAR.GZ archives extracted using the standard `tar` utility.
- Remove the installer dependency on the optional `unzip` package.
- Update Quickstart and installation documentation.


## v2.2.3
- Add one-command quickstart bootstrap to install and immediately launch LAM.
- Document quickstart usage and root-execution security considerations.
- Include quickstart in automated Bash syntax validation.

## v2.2.2
- Resolve the launcher path when invoked through a symlink.
- Restore terminal cursor visibility during cleanup and menu exits.
- Replace legacy menu input parsing with safer arrow-key/Esc handling and incremental row updates.
- Validate sudoers policy before changing role membership and attempt membership rollback on failure.
- Write audit events with JSON control-character escaping.
- Fix installer source validation and remove the nonexistent LICENSE copy requirement.
- Remove merge-conflict markers from the syntax test.

## v2.2.1
- Fix Escape parsing to return to the parent menu.
- Avoid Bash errexit when selection returns to index zero.
- Incremental navigation repaints only the old and new selection rows.
- Restore terminal cursor visibility when leaving a menu.

## v2.2.0
- Add incremental ANSI menu rendering.

## v2.1.1
- Resolve launcher real path when invoked through /usr/local/bin/lam symlink.

## v2.1.0
- Modular Bash TUI baseline.
