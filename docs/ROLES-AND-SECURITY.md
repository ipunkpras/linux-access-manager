# Roles and security scope

LAM manages selected local role groups and a dedicated sudoers drop-in. It is a policy-management convenience, not a complete identity governance or mandatory access-control system.

## Default managed service allowlist

- `snmpd.service`
- `snmptrapd.service`
- `aakore.service`
- `acronis_mms.service`

Administrator receives exact `systemctl start/stop/restart/reload` permissions for these units. Operator receives exact `systemctl status/restart` permissions. Super Admin retains unrestricted sudo; Read Only receives no sudo grant from LAM. No wildcard service names or unrestricted `systemctl` command are granted to restricted roles.

Before production use:
- Confirm the four unit names with `systemctl list-unit-files` on each target host. Unit names can differ by product version or distribution.
- Review every generated sudoers rule and sudo/wheel group membership, including grants outside LAM.
- Review SSH authorized_keys, SSH certificates, PAM and external identity providers independently.
- Review Linux capabilities, container runtime access, service accounts, cron jobs and systemd credentials.
- Validate access changes and retain a recovery console or privileged session.

Read-only role semantics apply only to privileges managed by LAM; they do not enforce filesystem-wide read-only behavior.
