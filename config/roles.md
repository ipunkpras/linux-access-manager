# LAM default role model

| Role | Managed group | Default LAM sudo policy |
|---|---|---|
| Super Admin | `lam-dtc-super-admins` | Unrestricted sudo |
| Administrator | `lam-dtc-admins` | Start/stop/restart/reload allowlisted system and attached user services |
| Operator | `lam-dtc-operators` | Status/restart allowlisted system and attached user services |
| Read Only | `lam-dtc-readonly` | No sudo grant from LAM |

## Default system service allowlist
- `snmpd.service`
- `snmptrapd.service`
- `aakore.service`
- `acronis_mms.service`

## Attached user services
LAM discovers running `systemctl --user` services for local non-root accounts whose user-manager D-Bus socket is active. A root operator may attach/detach a discovered user/unit pair. Registry: `/etc/lam/user-services.tsv`, root-owned mode 0600.

A separate root-owned action wrapper is exposed through sudoers. It permits only lifecycle verbs; the underlying helper validates the user, unit syntax, active user-manager socket, and exact registry membership before invoking `systemctl --user` as the service owner.

- Only currently running discovered services can be attached.
- Inactive user managers without a live bus are not discovered or controllable.
- No unrestricted `systemctl --user`, `runuser`, or shell access is granted through the managed policy.
- LAM-managed roles are not a complete OS security boundary. Review external sudoers, privileged groups, capabilities, container access, credentials, and identity providers.
- Read Only means no sudo grant from LAM; it does not enforce filesystem-wide read-only behavior.
