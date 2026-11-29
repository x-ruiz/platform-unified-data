#!/usr/bin/env bash
# Offline tests for scripts/sync_repo_settings.sh using a stub `gh` on PATH.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SYNC="${SCRIPT_DIR}/sync_repo_settings.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

mkdir -p "${WORK}/bin"
cat >"${WORK}/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "gh $*" >>"${GH_STUB_LOG}"
if [[ "$1 $2" == "repo view" ]]; then echo "x-ruiz/stub-repo"; fi
STUB
chmod +x "${WORK}/bin/gh"
export PATH="${WORK}/bin:${PATH}" GH_STUB_LOG="${WORK}/gh.log"

pass=0
fail=0
check() { # check <name> <want_exit> <settings-content> <args...>
  local name="$1" want="$2" content="$3"
  shift 3
  printf '%b' "$content" >"${WORK}/settings.env"
  : >"$GH_STUB_LOG"
  local got=0
  bash "$SYNC" --file "${WORK}/settings.env" "$@" >"${WORK}/out" 2>&1 || got=$?
  if [[ "$got" == "$want" ]]; then pass=$((pass + 1)); echo "PASS: ${name}"; else
    fail=$((fail + 1)); echo "FAIL: ${name} (exit ${got}, want ${want})"; sed 's/^/    /' "${WORK}/out"; fi
}
log_has() { # log_has <name> <regex>
  if grep -qE -- "$2" "$GH_STUB_LOG"; then pass=$((pass + 1)); echo "PASS: $1"; else
    fail=$((fail + 1)); echo "FAIL: $1 (gh log missing /$2/)"; sed 's/^/    /' "$GH_STUB_LOG"; fi
}

VALID='# comment\nUDP_GCP_DEV_PROJECT_ID=udp-dev\nUDP_GCP_BUDGET_ALERT_EMAIL="alerts@example.com"\n'

check "valid settings apply" 0 "$VALID" --repo x-ruiz/demo
log_has "sets dev project variable" '^gh variable set UDP_GCP_DEV_PROJECT_ID --repo x-ruiz/demo --body udp-dev$'
log_has "sets budget email (quotes stripped)" '^gh variable set UDP_GCP_BUDGET_ALERT_EMAIL --repo x-ruiz/demo --body alerts@example.com$'
log_has "ensures sdd-review label" '^gh label create sdd-review --repo x-ruiz/demo --force'

check "repo auto-detected when --repo omitted" 0 "$VALID"
log_has "uses gh repo view result" 'variable set UDP_GCP_DEV_PROJECT_ID --repo x-ruiz/stub-repo'

check "dry-run makes no gh writes" 0 "$VALID" --repo x-ruiz/demo --dry-run
if grep -qE '^gh (variable|label)' "$GH_STUB_LOG"; then fail=$((fail + 1)); echo "FAIL: dry-run wrote"; else pass=$((pass + 1)); echo "PASS: dry-run wrote nothing"; fi

check "optional uat/prod applied when set" 0 "${VALID}UDP_GCP_UAT_PROJECT_ID=udp-uat\n" --repo x-ruiz/demo
log_has "sets uat project variable" 'variable set UDP_GCP_UAT_PROJECT_ID --repo x-ruiz/demo --body udp-uat$'

check "missing email rejected" 2 'UDP_GCP_DEV_PROJECT_ID=udp-dev\n' --repo x-ruiz/demo
check "bad email rejected" 2 'UDP_GCP_DEV_PROJECT_ID=udp-dev\nUDP_GCP_BUDGET_ALERT_EMAIL=not-an-email\n' --repo x-ruiz/demo
check "bad project id rejected" 2 'UDP_GCP_DEV_PROJECT_ID=UDP_DEV\nUDP_GCP_BUDGET_ALERT_EMAIL=a@b.co\n' --repo x-ruiz/demo
check "malformed line rejected" 2 'UDP_GCP_DEV_PROJECT_ID udp-dev\n' --repo x-ruiz/demo
check "no shell evaluation of values" 0 'UDP_GCP_DEV_PROJECT_ID=udp-dev\nUDP_GCP_BUDGET_ALERT_EMAIL=a@b.co\nUNUSED=$(touch '"${WORK}"'/pwned)\n' --repo x-ruiz/demo
if [[ -e "${WORK}/pwned" ]]; then fail=$((fail + 1)); echo "FAIL: settings file was evaluated"; else pass=$((pass + 1)); echo "PASS: settings file not evaluated"; fi
bash "$SYNC" --file "${WORK}/missing.env" --repo x-ruiz/demo >/dev/null 2>&1 && rc=0 || rc=$?
if [[ "$rc" == 2 ]]; then pass=$((pass + 1)); echo "PASS: missing settings file is a usage error"; else fail=$((fail + 1)); echo "FAIL: missing file exit ${rc}"; fi

echo "sync_repo_settings tests: ${pass} passed, ${fail} failed"
[[ "${fail}" -eq 0 ]]
