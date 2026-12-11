#!/usr/bin/env bash
set -euo pipefail

# Spec 08: create bronze.<domain> namespaces for one env, one CLI call per domain.yaml.
#
# Usage: apply_namespaces.sh <project_dir> <env>
# Requires LAKEHOUSE_CLI (the full command that runs LakehouseCli); catalog backend, name and
# properties are supplied through the LAKEHOUSE_* environment variables.
#
# Every manifest is attempted in lexicographic order; the script exits 1 if any failed.
# Prints one "ok:" / "failed:" line per domain and a Markdown summary to $GITHUB_STEP_SUMMARY.

[[ $# -eq 2 ]] || { echo "Usage: apply_namespaces.sh <project_dir> <env>" >&2; exit 2; }
project_dir="${1%/}"
env_name="$2"
[[ "$env_name" =~ ^(dev|uat|prod)$ ]] || { echo "ERROR: env must be dev, uat or prod." >&2; exit 2; }
: "${LAKEHOUSE_CLI:?LAKEHOUSE_CLI must be set}"

summary="${GITHUB_STEP_SUMMARY:-/dev/null}"
manifests=()
while IFS= read -r f; do manifests+=("$f"); done < <(
  find "${project_dir}/infra/envs/${env_name}/domains" -mindepth 2 -maxdepth 2 -name domain.yaml \
    -not -path '*/.terragrunt-cache/*' | LC_ALL=C sort
)

if [[ ${#manifests[@]} -eq 0 ]]; then
  echo "Nothing to do: no domain.yaml in ${env_name}."
  echo "### ${env_name} namespaces: nothing to do" >>"$summary"
  exit 0
fi

echo "### ${env_name} namespaces" >>"$summary"
echo "| Domain | Result |" >>"$summary"
echo "| :--- | :--- |" >>"$summary"
failed=0
for f in "${manifests[@]}"; do
  domain="$(basename "$(dirname "$f")")"
  # shellcheck disable=SC2086 # LAKEHOUSE_CLI is a multi-word command.
  if $LAKEHOUSE_CLI create-namespace --file "$f"; then
    echo "ok: ${domain}"
    echo "| ${domain} | ok |" >>"$summary"
  else
    echo "failed: ${domain} (${f})" >&2
    echo "| ${domain} | failed |" >>"$summary"
    failed=$((failed + 1))
  fi
done
[[ $failed -eq 0 ]] || { echo "ERROR: ${failed} domain(s) failed." >&2; exit 1; }
