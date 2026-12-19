#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
<<<<<<< HEAD
while IFS= read -r -d '' file; do
  bash -n "$file"
  printf 'OK  %s\n' "${file#"$ROOT"/}"
done < <(find "$ROOT" -type f \( -name 'lam' -o -name '*.sh' \) -print0)
=======
failed=0
while IFS= read -r -d '' file; do
  if ! bash -n "$file"; then
    printf 'FAIL %s\n' "$file" >&2
    failed=1
  fi
done < <(find "$ROOT" -type f \( -name '*.sh' -o -name lam \) -print0)
(( failed == 0 )) || exit 1
printf 'All Bash syntax checks passed.\n'
