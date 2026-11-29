#!/usr/bin/env bash
# Offline tests for scripts/check_remote_state.sh (Spec 02 TC-009) using stub `curl`/`gcloud` on PATH.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECK="${SCRIPT_DIR}/check_remote_state.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
mkdir -p "${WORK}/bin"

# Stub curl: replays a queue of "<http_code> <body>" lines from $CURL_SCRIPT, one per call.
cat >"${WORK}/bin/curl" <<'STUB'
#!/usr/bin/env bash
out=""
while [[ $# -gt 0 ]]; do case "$1" in -o) out="$2"; shift 2 ;; *) shift ;; esac; done
n=$(( $(cat "${CURL_COUNT}") + 1 )); echo "$n" >"${CURL_COUNT}"
line="$(sed -n "${n}p" "${CURL_SCRIPT}")"
code="${line%% *}"; body="${line#* }"
[[ "$code" == "NETERR" ]] && exit 7
printf '%s' "$body" >"$out"; printf '%s' "$code"
STUB
cat >"${WORK}/bin/gcloud" <<'STUB'
#!/usr/bin/env bash
[[ "${GCLOUD_FAIL:-}" == "1" ]] && exit 1
echo "stub-token"
STUB
chmod +x "${WORK}/bin/curl" "${WORK}/bin/gcloud"
export PATH="${WORK}/bin:${PATH}" CURL_SCRIPT="${WORK}/curl.txt" CURL_COUNT="${WORK}/count" STATE_CHECK_BACKOFF_SECONDS=0

pass=0
fail=0
# case <name> <want_exit> <want_stdout|-> <stderr_regex|-> <want_calls|-> <curl responses...>
case_() {
  local name="$1" want_exit="$2" want_out="$3" err_re="$4" want_calls="$5"
  shift 5
  printf '%s\n' "$@" >"$CURL_SCRIPT"; echo 0 >"$CURL_COUNT"
  local got=0 out
  out="$(bash "$CHECK" my-bucket envs/dev 2>"${WORK}/err")" || got=$?
  local ok=true
  [[ "$got" == "$want_exit" ]] || ok=false
  [[ "$want_out" == "-" || "$out" == "$want_out" ]] || ok=false
  [[ "$err_re" == "-" ]] || grep -qE -- "$err_re" "${WORK}/err" || ok=false
  [[ "$want_calls" == "-" || "$(cat "$CURL_COUNT")" == "$want_calls" ]] || ok=false
  if $ok; then pass=$((pass + 1)); echo "PASS: ${name}"; else
    fail=$((fail + 1)); echo "FAIL: ${name} (exit ${got}, out '${out}', calls $(cat "$CURL_COUNT"))"; sed 's/^/    /' "${WORK}/err"; fi
}

case_ "existing state -> exists" 0 exists - 1 '200 {"items":[{"name":"envs/dev/default.tfstate"}]}'
case_ "empty prefix -> absent (Day-0)" 0 absent - 1 '200 {}'
case_ "only a sibling object -> absent" 0 absent - 1 '200 {"items":[{"name":"envs/dev/default.tfstate.backup"}]}'
case_ "403 then 200 (IAM propagation) -> retried, exists" 0 exists "HTTP 403 \(attempt 1/6\)" 2 '403 {}' '200 {"items":[{"name":"envs/dev/default.tfstate"}]}'
case_ "persistent 403 -> fail closed, no output" 1 "" "Refusing to plan against empty state" 6 '403 {}' '403 {}' '403 {}' '403 {}' '403 {}' '403 {}'
case_ "5xx then network error then 200" 0 exists - 3 '503 {}' 'NETERR' '200 {"items":[{"name":"envs/dev/default.tfstate"}]}'
case_ "404 bucket missing -> fail immediately" 1 "" "not found \(HTTP 404\)" 1 '404 {"error":{"message":"The specified bucket does not exist."}}'
case_ "unexpected 400 -> fail immediately" 1 "" "unexpected HTTP 400" 1 '400 {"error":"bad"}'

GCLOUD_FAIL=1 case_ "no access token -> fail" 1 "" "could not obtain a GCP access token" 0 '200 {}'
out="$(bash "$CHECK" only-one-arg 2>/dev/null)" && rc=0 || rc=$?
if [[ "$rc" == 1 && -z "$out" ]]; then pass=$((pass + 1)); echo "PASS: usage error"; else fail=$((fail + 1)); echo "FAIL: usage error"; fi

echo "check_remote_state tests: ${pass} passed, ${fail} failed"
[[ "${fail}" -eq 0 ]]
