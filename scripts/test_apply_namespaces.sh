#!/usr/bin/env bash
# Offline tests for scripts/apply_namespaces.sh using a stub CLI (Spec 08 TC-006).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APPLY="${SCRIPT_DIR}/apply_namespaces.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

cat >"${WORK}/cli" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"${CLI_LOG}"
[[ "$3" != *"/broken/"* ]]
STUB
chmod +x "${WORK}/cli"
export LAKEHOUSE_CLI="${WORK}/cli" CLI_LOG="${WORK}/cli.log" GITHUB_STEP_SUMMARY="${WORK}/summary.md"

mk() { mkdir -p "${WORK}/p/infra/envs/$1/domains/$2" && echo "domain: $2" >"${WORK}/p/infra/envs/$1/domains/$2/domain.yaml"; }
mk dev zeta; mk dev alpha; mk dev broken; mk uat alpha
mkdir -p "${WORK}/p/infra/envs/prod/domains"

pass=0; fail=0
ok() { pass=$((pass + 1)); echo "PASS: $1"; }
ko() { fail=$((fail + 1)); echo "FAIL: $1"; }

: >"$CLI_LOG"; got=0
bash "$APPLY" "${WORK}/p" dev >"${WORK}/out" 2>&1 || got=$?
[[ $got -eq 1 ]] && ok "failing domain fails the job" || ko "failing domain fails the job (exit $got)"
[[ "$(wc -l <"$CLI_LOG" | tr -d ' ')" == 3 ]] && ok "every manifest attempted" || ko "every manifest attempted"
[[ "$(sed 's/ --file.*//' "$CLI_LOG" | sort -u)" == "create-namespace" ]] && ok "uses create-namespace only" || ko "uses create-namespace only"
[[ "$(head -1 "$CLI_LOG")" == *"/alpha/domain.yaml" ]] && ok "lexicographic order" || ko "lexicographic order"
grep -q "^ok: .*/alpha/" "${WORK}/out" && grep -q "failed: .*/broken/" "${WORK}/out" && ok "per-domain results" || ko "per-domain results"

: >"$CLI_LOG"; got=0
bash "$APPLY" "${WORK}/p" uat >/dev/null 2>&1 || got=$?
[[ $got -eq 0 && "$(wc -l <"$CLI_LOG" | tr -d ' ')" == 1 ]] && ok "other env untouched, success exit 0" || ko "uat run"

: >"$CLI_LOG"; got=0
bash "$APPLY" "${WORK}/p" prod >"${WORK}/out" 2>&1 || got=$?
[[ $got -eq 0 && ! -s "$CLI_LOG" ]] && grep -q "Nothing to do" "${WORK}/out" && ok "empty env is a no-op" || ko "empty env"

got=0; bash "$APPLY" "${WORK}/p" staging >/dev/null 2>&1 || got=$?
[[ $got -eq 2 ]] && ok "bad env is a usage error" || ko "bad env"

echo "passed=${pass} failed=${fail}"
[[ $fail -eq 0 ]]
