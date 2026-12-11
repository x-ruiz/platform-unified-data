#!/usr/bin/env bash
set -euo pipefail

# Small steps for udp-apply.yml. Usage: udp_apply.sh <step> [args]
# Env: PROJECT_DIR (default .)
root="${PROJECT_DIR:-.}"

# select_env <before_sha>: print the single env touched by the push diff ("" if none).
select_env() {
  git diff --name-only "$1" HEAD | bash "${root}/scripts/detect_affected_envs.sh" "$root" \
    | jq -r '[.[].env] | unique | if length > 1 then error("one env per run, got: \(join(","))") else (.[0] // "") end'
}

# require_released <env>: fail unless both of the env's stacks are released.
require_released() {
  local all; all="$(bash "${root}/scripts/detect_affected_envs.sh" --all "$root" </dev/null)"
  for unit in platform domains; do
    [[ "$all" == *"{\"env\":\"$1\",\"unit\":\"$unit\"}"* ]] || { echo "ERROR: $1/$unit is unreleased; promote it first." >&2; exit 1; }
  done
}

# tg_apply <env> <unit>: plan and apply one terragrunt unit.
tg_apply() {
  cd "${root}/infra/envs/$1/$2"
  terragrunt init --non-interactive -input=false
  terragrunt plan --non-interactive -input=false -no-color -out=tfplan
  terragrunt apply --non-interactive -input=false -no-color -auto-approve tfplan
}

# export_outputs <env>: export the platform outputs the namespaces step needs.
export_outputs() {
  local out; out="$(cd "${root}/infra/envs/$1/platform" && terragrunt init --non-interactive -input=false >&2 && terragrunt output --non-interactive -json)"
  {
    echo "LAKEHOUSE_PROP_GCP_PROJECT=$(jq -er .project_id.value <<< "$out")"
    echo "LAKEHOUSE_PROP_WAREHOUSE=$(jq -er .biglake_warehouse_uri.value <<< "$out")"
    echo "LAKEHOUSE_DDL_SA=$(jq -er .lakehouse_ddl_service_account.value <<< "$out")"
  } >> "$GITHUB_ENV"
}

# fetch_cli: download the pinned sdk-lakehouse CLI and export LAKEHOUSE_CLI.
fetch_cli() {
  local v; v="$(sed -nE 's/^sdk_lakehouse_version:[[:space:]]*"?(v[0-9]+\.[0-9]+\.[0-9]+)"?.*$/\1/p' "${root}/lakehouse-cli.yaml")"
  [[ -n "$v" ]] || { echo "ERROR: pin sdk_lakehouse_version as vX.Y.Z in lakehouse-cli.yaml." >&2; exit 1; }
  gh release download "$v" --repo x-ruiz/sdk-lakehouse --pattern '*.jar' --dir .lakehouse-cli
  echo "LAKEHOUSE_CLI=java -cp $(ls .lakehouse-cli/*.jar | paste -sd: -) x.ruiz.playground.data.engineering.lakehouse.iceberg.LakehouseCli" >> "$GITHUB_ENV"
}

"$@"
