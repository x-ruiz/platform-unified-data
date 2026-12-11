#!/usr/bin/env bash
set -euo pipefail

# Spec 08: create bronze.<domain> namespaces for one env, one CLI call per domain.yaml.
# Usage: apply_namespaces.sh <project_dir> <env>   (needs LAKEHOUSE_CLI and LAKEHOUSE_* settings)
# Every manifest is attempted in sorted order; exits 1 if any failed.

[[ $# -eq 2 && "$2" =~ ^(dev|uat|prod)$ ]] || { echo "Usage: apply_namespaces.sh <project_dir> dev|uat|prod" >&2; exit 2; }
: "${LAKEHOUSE_CLI:?LAKEHOUSE_CLI must be set}"

files="$(find "${1%/}/infra/envs/$2/domains" -mindepth 2 -maxdepth 2 -name domain.yaml -not -path '*/.terragrunt-cache/*' | LC_ALL=C sort)"
[[ -n "$files" ]] || { echo "Nothing to do: no domain.yaml in $2."; exit 0; }

failed=0
while IFS= read -r f; do
  # shellcheck disable=SC2086 # LAKEHOUSE_CLI is a multi-word command.
  if $LAKEHOUSE_CLI create-namespace --file "$f"; then echo "ok: $f"; else echo "failed: $f" >&2; failed=1; fi
done <<< "$files"
exit "$failed"
