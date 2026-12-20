# Changelog

## 2.7.4
- Make RBAC Repair transactional: install the candidate ownership manifest before sudoers generation and restore prior manifest/sudoers plus remove groups created by a failed repair.
- Make attached-service listing read-only; an absent registry is treated as empty without creating /etc/lam or services.tsv.
- Add the `status` action to the Administrator role.
- Fix RBAC Health Check sudoers validation syntax.
- Correct README line-break formatting and restore the missing 2.7.1 changelog entry.


## 2.7.3
- Retire the Auditor and Backup Operator roles from the default role registry.
- Preserve compatibility with existing ownership-manifest entries for retired roles so upgrades and sudoers regeneration remain safe.
- Exclude retired roles from new initialization/adoption and generated LAM sudoers grants.
- Warn about retired Linux groups during RBAC Health Check; preserve groups and memberships for explicit administrator review.
- Add regression checks for the four-role registry and retired-role manifest compatibility.


## 2.7.2
- Allow RBAC initialization and adoption when no services are attached; an empty service registry is a valid state.
- Bind generated sudoers role grants to numeric GIDs from the validated ownership manifest instead of NSS-resolved group names.
- Require a valid ownership manifest before generating sudoers and install the adoption manifest before candidate generation.
- Add regression assertions for empty-registry handling and numeric-GID sudoers output.


## 2.7.1
- Fix startup dashboard handling when managed role groups do not yet exist.
- Add explicit read-only inspection mode and restrict mutation actions in the TUI.
- Add regression checks for fresh-host startup and read-only menu behavior.

## 2.7.0
- Add a validated, declarative role registry with six default roles and fixed service-action vocabulary.
- Add root-owned RBAC ownership manifest recording managed group names, GIDs, and role identifiers.
- Split RBAC Initialization, Health Check, Configuration Repair, and sudoers regeneration into separate explicit workflows.
- Refuse to silently adopt pre-existing groups; add a separate, reviewable adoption workflow for upgrades without legacy role-group migration.
- Repair only recreates groups recorded in the ownership manifest and rejects unexpected GID changes.
- Generate exact sudoers command entries for attached service/action pairs; remove wildcard helper arguments and direct systemctl grants.
- Make role assignment transactional across membership changes and validated sudoers candidate installation, with membership rollback on failure.
- Harden service registry path, symlink, ownership, and mode validation; standardize registry at /etc/lam/services.tsv.
- Document external privilege boundaries and add RBAC-specific validation checks.

## 2.6.0
- Make application startup inspection-only; defer managed role-group migration/creation and sudoers generation until an explicit administrative action.
- Add explicit Initialize/repair managed RBAC menu action.
- Add contextual user/group selection prompts.



## 2.5.6
- Integrate user/group search and selection into one interactive loop; users can filter and select without exiting Finder first.
- Number selection applies to the currently filtered results; exact username/group selection is supported; :q cancels directly.


## 2.5.5
- Apply subdued Dim + Muted styling to the explanatory finder prompt hint while keeping the actionable "Find text" label prominent.
- Because all list screens use the shared finder, the styling is consistent across account, group, service, role policy, audit, and system-information views.


## 2.5.4
- Add case-insensitive finder to long read-only TUI lists: account lists, groups, service attachments/discovery, role policy, audit events, and system information.
- Keep table headers visible and support repeated filtering or returning to the previous menu with :q.


## v2.5.3
- Prevent User Review from terminating the TUI under `set -e`; always return to the user menu after displaying the report.
- Treat audit-write failure as a warning instead of aborting the review screen.


## v2.5.2
- Expand User Review with account-expiry, password-lock, shell, SSH-key, and effective sshd authentication indicators.
- Separate Lock/Unlock Password from Disable/Enable Account actions.
- Disable Account sets account expiry without changing password hash or shell; Enable Account requires an explicit expiry date or never.


## v2.5.1
- Fix stale user-service helper variable references in sudoers generation that prevented LAM startup.


## v2.5.0
- Add dual-scope discovery for system services and active-user-manager services.
- Add root-owned registry for attached system/user services with legacy user-registry compatibility.
- Add scope-aware Administrator and Operator wrappers with server-side validation.
- Discovery and attachment do not change service configuration or lifecycle.


## v2.4.0
- Define LAM as an on-demand CLI/TUI; no daemon, background agent, or scheduled task is installed.
- Add safe purge with dry-run, explicit confirmation, optional external backup, and checksum-based installed-file verification.
- Remove LAM-owned registry, audit, helper, sudoers, launcher, and application artifacts while preserving modified/unverified files.
- Preserve Linux users, groups, passwords, SSH keys, home directories, systemd units, application configuration, and running services.
- Add installation metadata verification and document lifecycle behavior.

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
