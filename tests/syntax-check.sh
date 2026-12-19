#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
failed=0
while IFS= read -r -d '' file; do
  if bash -n "$file"; then
    printf 'OK   %s\n' "${file#"$ROOT"/}"
  else
    printf 'FAIL %s\n' "${file#"$ROOT"/}" >&2
    failed=1
  fi
done < <(find "$ROOT" -type f \( -name '*.sh' -o -name lam \) -print0)
if (( failed != 0 )); then exit 1; fi
printf 'All Bash syntax checks passed.\n'
