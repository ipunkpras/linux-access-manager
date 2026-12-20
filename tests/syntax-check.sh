#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
failed=0
while IFS= read -r -d '' file; do
  if bash -n "$file"; then printf 'OK   %s\n' "${file#"$ROOT"/}"; else printf 'FAIL %s\n' "${file#"$ROOT"/}" >&2; failed=1; fi
done < <(find "$ROOT" -type f \( -name '*.sh' -o -name lam -o -path "$ROOT/helpers/lam-service*" \) -print0)
[[ "$(tr -d '\r\n' < "$ROOT/VERSION")" == "$(sed -n 's/^LAM_VERSION="\([^"]*\)"$/\1/p' "$ROOT/lam" | head -n1)" ]] || { echo "Version mismatch"; failed=1; }
grep -q 'SOURCE_REF=' "$ROOT/lam-quickstart.sh" || { echo "Quickstart source pin missing"; failed=1; }
grep -q -- '--purge' "$ROOT/lam-quickstart.sh" || { echo "Purge entry point missing"; failed=1; }
grep -q 'ui_finder()' "$ROOT/ui/menu.sh" || { echo "Reusable finder missing"; failed=1; }
grep -q 'Matching rows: %s' "$ROOT/ui/menu.sh" && grep -q 'UI_DIM.*UI_MUTED' "$ROOT/ui/menu.sh" || { echo "Finder informational styling missing"; failed=1; }
grep -Fq 'Find text ${UI_DIM}${UI_MUTED}(case-insensitive; Enter=all; :q=back)${UI_RESET}:' "$ROOT/ui/menu.sh" || { echo "Finder helper hint styling missing"; failed=1; }
[[ "$(grep -Fc 'type :q to go back / cancel' "$ROOT/ui/menu.sh")" -eq 2 ]] || { echo "Prompt helper text styling coverage missing"; failed=1; }
grep -q 'REGULAR USERS' "$ROOT/ui/screens.sh" || { echo "Account finder integration missing"; failed=1; }
grep -q 'AVAILABLE USERS' "$ROOT/core/user.sh" || { echo "User selector finder integration missing"; failed=1; }
grep -q 'AVAILABLE GROUPS' "$ROOT/core/group.sh" || { echo "Group selector finder integration missing"; failed=1; }
grep -q 'search or select (number/username; :q=cancel)' "$ROOT/core/user.sh" || { echo "Contextual user search/select flow missing"; failed=1; }
grep -q 'search or select (number/group; :q=cancel)' "$ROOT/core/group.sh" || { echo "Contextual group search/select flow missing"; failed=1; }
! grep -q 'ui_finder "AVAILABLE USERS"' "$ROOT/core/user.sh" || { echo "Legacy two-step user finder remains"; failed=1; }
! grep -q 'ui_finder "AVAILABLE GROUPS"' "$ROOT/core/group.sh" || { echo "Legacy two-step group finder remains"; failed=1; }
grep -q 'inspection-only startup' "$ROOT/ui/screens.sh" || { echo "Inspection-only startup behavior missing"; failed=1; }
! grep -q 'lam_ensure_role_groups' "$ROOT/ui/screens.sh" || grep -q 'Initialize/repair managed RBAC' "$ROOT/ui/screens.sh" || { echo "RBAC initialization is not explicit"; failed=1; }
grep -q 'lam_service_select attach' "$ROOT/core/rbac.sh" || { echo "Integrated service selection missing"; failed=1; }
grep -q 'USER DELETION REVIEW' "$ROOT/core/user.sh" || { echo "User deletion review missing"; failed=1; }
grep -q 'ROLE ASSIGNMENT REVIEW' "$ROOT/core/rbac.sh" || { echo "Role assignment review missing"; failed=1; }

[[ -f "$ROOT/config/rbac/roles.tsv" ]] || { echo "Declarative RBAC role registry missing"; failed=1; }
awk -F '\t' 'NF>=4 && $1 !~ /^#/ {n++; if ($1 !~ /^[a-z][a-z0-9-]*$/ || $2 !~ /^[a-z_][a-z0-9_-]*[$]?$/ || $4 !~ /^(ALL|none|status|start|stop|restart|reload)(,(status|start|stop|restart|reload))*$/) bad=1} END {if (n!=4 || bad) exit 1}' "$ROOT/config/rbac/roles.tsv" || { echo "RBAC role registry must contain exactly four active roles"; failed=1; }
grep -q 'lam_rbac_initialize()' "$ROOT/core/rbac.sh" || { echo "RBAC initialization function missing"; failed=1; }
grep -q 'lam_rbac_health_check()' "$ROOT/core/rbac.sh" || { echo "RBAC health check missing"; failed=1; }
grep -q 'lam_rbac_repair()' "$ROOT/core/rbac.sh" || { echo "RBAC repair function missing"; failed=1; }
grep -q 'managed-groups.tsv' "$ROOT/core/rbac.sh" || { echo "RBAC ownership manifest missing"; failed=1; }
! grep -Fq '$LAM_SERVICE_ADMIN_HELPER *' "$ROOT/core/rbac.sh" || { echo "Administrator wildcard helper grant remains"; failed=1; }
! grep -Fq '$LAM_SERVICE_OPERATOR_HELPER *' "$ROOT/core/rbac.sh" || { echo "Operator wildcard helper grant remains"; failed=1; }
grep -q '/etc/lam/services.tsv' "$ROOT/helpers/lam-service" || { echo "Canonical service registry path missing"; failed=1; }
grep -q 'secure_registry()' "$ROOT/helpers/lam-service" || { echo "Service registry security validation missing"; failed=1; }
grep -q 'RBAC Initialization' "$ROOT/ui/screens.sh" || { echo "Dedicated RBAC initialization UX missing"; failed=1; }
grep -q 'RBAC Health Check' "$ROOT/ui/screens.sh" || { echo "Dedicated RBAC health-check UX missing"; failed=1; }
grep -q 'RBAC Configuration Repair' "$ROOT/ui/screens.sh" || { echo "Dedicated RBAC repair UX missing"; failed=1; }
grep -q '/etc/lam/rbac/managed-groups.tsv' "$ROOT/lam-purge.sh" || { echo "Purge does not include RBAC ownership manifest"; failed=1; }
grep -q '/etc/lam/services.tsv' "$ROOT/lam-purge.sh" || { echo "Purge does not include canonical service registry"; failed=1; }
awk '/^[a-zA-Z_][a-zA-Z0-9_]*\\(\\) \\{$/ {name=$1; sub(/\\(\\)$/, "", name); if (seen[name]++) duplicate=1} END {if (duplicate) exit 1}' "$ROOT/core/rbac.sh" || { echo "Duplicate RBAC function definitions detected"; failed=1; }
grep -q 'lam_rbac_metadata_paths_secure()' "$ROOT/core/rbac.sh" || { echo "RBAC metadata path security validation missing"; failed=1; }
grep -q 'lam_rbac_adopt_existing_groups()' "$ROOT/core/rbac.sh" || { echo "Explicit existing-group adoption function missing"; failed=1; }
grep -q 'Adopt existing role groups (upgrade)' "$ROOT/ui/screens.sh" || { echo "Upgrade adoption UX missing"; failed=1; }
# Runtime regression: missing role groups must be treated as zero members under pipefail.
bash -c 'set -Eeuo pipefail; source "$1/core/system.sh"; [[ "$(lam_count_group_members __lam_missing_group_for_test__)" == 0 ]]' _ "$ROOT" || { echo "Missing-group dashboard counter regression" >&2; failed=1; }

grep -Fq 'if [[ -n "$registry_rows" ]]; then' "$ROOT/core/rbac.sh" || { echo "Empty service registry handling missing" >&2; failed=1; }
grep -Fq "printf '%%#%s ALL=(ALL:ALL) ALL" "$ROOT/core/rbac.sh" || { echo "Super-admin sudoers is not GID-bound" >&2; failed=1; }
grep -Fq "printf '%%#%s ALL=(root) %s_CMDS" "$ROOT/core/rbac.sh" || { echo "Role sudoers is not GID-bound" >&2; failed=1; }
grep -q 'lam_rbac_manifest_gid()' "$ROOT/core/rbac.sh" || { echo "Manifest GID resolver missing" >&2; failed=1; }
grep -q 'lam_rbac_retired_role_group()' "$ROOT/core/rbac.sh" || { echo "Retired-role manifest compatibility missing" >&2; failed=1; }
! grep -Eq '^(auditor|backup-operator)[[:space:]]' "$ROOT/config/rbac/roles.tsv" || { echo "Retired roles remain in active registry" >&2; failed=1; }
grep -q 'Retired role group remains' "$ROOT/core/rbac.sh" || { echo "Retired-role health warning missing" >&2; failed=1; }

grep -q -- '--readonly' "$ROOT/lam" || { echo "Read-only CLI mode missing" >&2; failed=1; }
grep -q 'ACCESS CONTROL · READ-ONLY' "$ROOT/ui/screens.sh" || { echo "Read-only access menu missing" >&2; failed=1; }
grep -q 'Mutations disabled' "$ROOT/ui/theme.sh" || { echo "Read-only UI indicator missing" >&2; failed=1; }

grep -q 'read_registry()' "$ROOT/helpers/lam-service" || { echo "Read-only registry reader missing" >&2; failed=1; }
grep -q '^list)
grep -q 'lam_rbac_repair_rollback()' "$ROOT/core/rbac.sh" || { echo "RBAC repair rollback helper missing" >&2; failed=1; }
grep -q 'RBAC repair was rolled back' "$ROOT/core/rbac.sh" || { echo "RBAC repair rollback status missing" >&2; failed=1; }
awk '/^lam_rbac_repair[(][)]/ {inside=1} inside && index($0, "mv -f -- \"$tmp\" \"$LAM_RBAC_MANIFEST\"") {manifest=NR} inside && index($0, "candidate=$(lam_rbac_build_sudoers_candidate)") {candidate=NR} inside && /^lam_service_discover[(][)]/ {inside=0} END {exit !(manifest && candidate && manifest < candidate)}' "$ROOT/core/rbac.sh" || { echo "RBAC repair must install manifest before sudoers generation" >&2; failed=1; }
grep -q '^administrator[[:space:]].*[[:space:]]status,start,stop,restart,reload$' "$ROOT/config/rbac/roles.tsv" || { echo "Administrator status permission missing" >&2; failed=1; }
grep -q 'LAM_READONLY.*!= 1' "$ROOT/core/user.sh" || { echo "Read-only review audit-write guard missing" >&2; failed=1; }

if (( failed )); then exit 1; fi
echo "All Bash syntax and lifecycle checks passed."
 "$ROOT/helpers/lam-service" && ! sed -n '/^list)$/,/^;;/p' "$ROOT/helpers/lam-service" | grep -q 'secure_registry' || { echo "Attached-service list must not initialize registry" >&2; failed=1; }
grep -q 'lam_rbac_repair_rollback()' "$ROOT/core/rbac.sh" || { echo "RBAC repair rollback helper missing" >&2; failed=1; }
grep -q 'RBAC repair was rolled back' "$ROOT/core/rbac.sh" || { echo "RBAC repair rollback status missing" >&2; failed=1; }
awk '/^lam_rbac_repair[(][)]/ {inside=1} inside && index($0, "mv -f -- \"$tmp\" \"$LAM_RBAC_MANIFEST\"") {manifest=NR} inside && index($0, "candidate=$(lam_rbac_build_sudoers_candidate)") {candidate=NR} inside && /^lam_service_discover[(][)]/ {inside=0} END {exit !(manifest && candidate && manifest < candidate)}' "$ROOT/core/rbac.sh" || { echo "RBAC repair must install manifest before sudoers generation" >&2; failed=1; }
grep -q '^administrator[[:space:]].*[[:space:]]status,start,stop,restart,reload$' "$ROOT/config/rbac/roles.tsv" || { echo "Administrator status permission missing" >&2; failed=1; }
grep -q 'LAM_READONLY.*!= 1' "$ROOT/core/user.sh" || { echo "Read-only review audit-write guard missing" >&2; failed=1; }

if (( failed )); then exit 1; fi
echo "All Bash syntax and lifecycle checks passed."
