#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
failed=0
while IFS= read -r -d '' file; do
  if bash -n "$file"; then printf 'OK   %s\n' "${file#"$ROOT"/}"; else printf 'FAIL %s\n' "${file#"$ROOT"/}" >&2; failed=1; fi
done < <(find "$ROOT" -type f \( -name '*.sh' -o -name lam \) -print0)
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
if (( failed )); then exit 1; fi
echo "All Bash syntax and lifecycle checks passed."
