# LAM default role model

| Role | Managed group | Default LAM sudo policy |
|---|---|---|
| Super Admin | `lam-dtc-super-admins` | Unrestricted sudo |
| Administrator | `lam-dtc-admins` | Explicit service command allowlist |
| Operator | `lam-dtc-operators` | Explicit operational command allowlist |
| Developer | `lam-dtc-developers` | No sudo; application filesystem access is configured separately |
| Read Only | `lam-dtc-readonly` | No sudo grant from LAM |

LAM creates these five groups during startup/initial setup. Existing memberships in legacy `lam-*` role groups are migrated to the corresponding `lam-dtc-*` groups. Empty legacy groups are removed; a legacy group used as a user's primary group is retained and reported.

Important:
- Membership in a LAM role group is not a complete security boundary by itself.
- LAM removes only membership in its own five role groups when changing a role.
- It does not revoke sudo/wheel/custom privileged group membership, custom sudoers rules, file capabilities, Docker socket access, service credentials, SSH keys, or privileges managed by other tools.
- "Read Only" means LAM does not grant sudo. It does not make the whole host filesystem read-only.
- Developer filesystem access must be configured per application directory using ownership or POSIX ACLs.
- Review generated sudoers command paths and allowed services on each distribution before production use.
