# LAM default role model

| Role | Managed group | Default LAM sudo policy |
|---|---|---|
| Super Admin | `lam-dtc-super-admins` | Unrestricted sudo |
| Administrator | `lam-dtc-admins` | Explicit service command allowlist |
| Operator | `lam-dtc-operators` | Explicit operational command allowlist |
| Read Only | `lam-dtc-readonly` | No sudo grant from LAM |

LAM creates these four groups during startup/initial setup. Existing memberships in legacy Super Admin, Administrator, Operator, and Read Only groups are migrated to the corresponding `lam-dtc-*` groups.

The Developer role is no longer managed by LAM. Existing `lam-developers` or `lam-dtc-developers` groups and their memberships are intentionally retained unchanged. Review them manually before deciding whether to remove them, because they may be used by application-specific permissions.

Important:
- Membership in a LAM role group is not a complete security boundary by itself.
- LAM removes only membership in its own four role groups when changing a role.
- It does not revoke sudo/wheel/custom privileged group membership, custom sudoers rules, file capabilities, Docker socket access, service credentials, SSH keys, or privileges managed by other tools.
- "Read Only" means LAM does not grant sudo. It does not make the whole host filesystem read-only.
- Review generated sudoers command paths and allowed services on each distribution before production use.
