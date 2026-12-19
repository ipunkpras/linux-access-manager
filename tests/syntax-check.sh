#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
while IFS= read -r -d '' file; do
  bash -n "$file"
  printf 'OK  %s\n' "${file#"$ROOT"/}"
done < <(find "$ROOT" -type f \( -name 'lam' -o -name '*.sh' \) -print0)
