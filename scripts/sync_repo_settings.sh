#!/usr/bin/env bash
# Idempotently apply the platform-owned GitHub repository settings (Spec 02 §4.4).
#
# Org-owned variables (WIF, state, folder, billing, CI App) are synced by
# platform_gcp_org_bootstrap; this script owns only the settings that belong to this repo:
#   variables: UDP_GCP_DEV_PROJECT_ID, UDP_GCP_BUDGET_ALERT_EMAIL
#              (+ UDP_GCP_UAT_PROJECT_ID / UDP_GCP_PROD_PROJECT_ID when set)
#   label:     sdd-review (opt-in trigger for the SDD PR reviewer)
#
# Values come from a gitignored settings file (default: ./repo-settings.env), so personal
# values such as the budget alert email never land in this public repository.
#
# Usage:
#   cp repo-settings.env.example repo-settings.env   # then fill in values
#   scripts/sync_repo_settings.sh [--dry-run] [--file PATH] [--repo OWNER/NAME]
#
# Exit codes: 0 ok · 1 gh failure · 2 usage/validation error. Requires: gh (authenticated).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SETTINGS_FILE="${SCRIPT_DIR}/../repo-settings.env"
REPO=""
DRY_RUN=false

usage() { sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=true; shift ;;
    --file) SETTINGS_FILE="${2:?--file needs a path}"; shift 2 ;;
    --repo) REPO="${2:?--repo needs OWNER/NAME}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: unknown argument '$1'" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ ! -f "$SETTINGS_FILE" ]]; then
  echo "ERROR: settings file not found: ${SETTINGS_FILE} (copy repo-settings.env.example and fill it in)." >&2
  exit 2
fi

# Parse KEY=VALUE lines into CFG_<KEY> variables (no shell evaluation of the file; bash 3.2 compatible).
while IFS= read -r line || [[ -n "$line" ]]; do
  line="${line%%#*}"
  line="${line#"${line%%[![:space:]]*}"}"; line="${line%"${line##*[![:space:]]}"}"
  [[ -z "$line" ]] && continue
  if [[ ! "$line" =~ ^([A-Z][A-Z0-9_]*)=(.*)$ ]]; then
    echo "ERROR: invalid line in ${SETTINGS_FILE}: '${line}'" >&2; exit 2
  fi
  value="${BASH_REMATCH[2]}"; value="${value%\"}"; value="${value#\"}"
  printf -v "CFG_${BASH_REMATCH[1]}" '%s' "$value"
done <"$SETTINGS_FILE"
cfg() { local n="CFG_$1"; printf '%s' "${!n:-}"; }

errors=0
require() { # require KEY REGEX DESCRIPTION
  local v; v="$(cfg "$1")"
  if [[ -z "$v" ]]; then echo "ERROR: $1 is required." >&2; errors=$((errors + 1)); return; fi
  [[ "$v" =~ $2 ]] || { echo "ERROR: $1='${v}' is not a valid $3." >&2; errors=$((errors + 1)); }
}
optional() { [[ -z "$(cfg "$1")" ]] || require "$1" "$2" "$3"; }
project_re='^[a-z][a-z0-9-]{4,24}[a-z0-9]$'
require UDP_GCP_DEV_PROJECT_ID "$project_re" "GCP project ID prefix"
require UDP_GCP_BUDGET_ALERT_EMAIL '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' "email address"
optional UDP_GCP_UAT_PROJECT_ID "$project_re" "GCP project ID prefix"
optional UDP_GCP_PROD_PROJECT_ID "$project_re" "GCP project ID prefix"
[[ "$errors" -eq 0 ]] || exit 2

if [[ -z "$REPO" ]]; then
  REPO="$(gh repo view --json nameWithOwner --jq .nameWithOwner)" || { echo "ERROR: could not resolve repo; pass --repo." >&2; exit 1; }
fi

run() {
  if [[ "$DRY_RUN" == true ]]; then printf 'DRY-RUN: %s\n' "$*"; else "$@"; fi
}

echo "Syncing platform-owned settings to ${REPO}"
for key in UDP_GCP_DEV_PROJECT_ID UDP_GCP_BUDGET_ALERT_EMAIL UDP_GCP_UAT_PROJECT_ID UDP_GCP_PROD_PROJECT_ID; do
  value="$(cfg "$key")"
  [[ -n "$value" ]] || continue
  run gh variable set "$key" --repo "$REPO" --body "$value"
  echo "  variable ${key}: set"
done
run gh label create sdd-review --repo "$REPO" --force --color 5319E7 \
  --description "Request an advisory SDD Staff PR review"
echo "  label sdd-review: ensured"
echo "Done."
