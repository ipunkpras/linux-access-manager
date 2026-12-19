# Roles and security scope

LAM manages selected local role groups and a dedicated sudoers drop-in. It is a policy-management convenience, not a complete identity governance or mandatory access-control system.

Before production use:
- Review every sudoers rule and sudo/wheel group membership, including grants outside LAM.
- Review SSH authorized_keys, SSH certificates, PAM and external identity providers independently.
- Review Linux capabilities, container runtime access, service accounts, cron jobs and systemd credentials.
- Validate access changes and retain a recovery console or privileged session.

Read-only role semantics apply only to privileges managed by LAM; they do not enforce filesystem-wide read-only behavior.
