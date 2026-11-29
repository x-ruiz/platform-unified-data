#!/usr/bin/env bash
# Fail-closed remote-state lookup for read-only PR plans (Spec 02 REQ-05).
#
# Decides whether <bucket>/<prefix>/default.tfstate exists, so udp-pr-check.yml can plan
# against real state, or (only when state is confirmed absent, e.g. Day-0 before the first
# apply) against an empty ephemeral state. Any other outcome fails the job instead of
# silently planning against nothing.
#
# Usage:  scripts/check_remote_state.sh <bucket> <prefix>
# Stdout: "exists" | "absent"            (exit 0)
# Stderr: diagnostics; exit 1 on any error that is not a confirmed absence.
#
# How: Cloud Storage JSON API "objects.list" with prefix=<prefix>/default.tfstate
# (needs only storage.objects.list, which the read-only plan SA has):
#   200 + exact object name in items -> exists
#   200 + no such object             -> absent (the only path to ephemeral state)
#   403 / 429 / 5xx / network error  -> retried with backoff (IAM propagation, transient), then fail
#   404 (bucket missing) / other     -> fail immediately
#
# Env (optional): STATE_CHECK_ATTEMPTS (default 6), STATE_CHECK_BACKOFF_SECONDS (default 10),
#                 STATE_CHECK_TOKEN (default: `gcloud auth print-access-token`)
set -uo pipefail

if [[ $# -ne 2 || -z "$1" || -z "$2" ]]; then
  echo "usage: $0 <bucket> <prefix>" >&2
  exit 1
fi
bucket="$1"
object="${2%/}/default.tfstate"
attempts="${STATE_CHECK_ATTEMPTS:-6}"
backoff="${STATE_CHECK_BACKOFF_SECONDS:-10}"

token="${STATE_CHECK_TOKEN:-}"
if [[ -z "$token" ]]; then
  if ! token="$(gcloud auth print-access-token 2>/dev/null)" || [[ -z "$token" ]]; then
    echo "ERROR: could not obtain a GCP access token (is the job authenticated via WIF?)." >&2
    exit 1
  fi
fi

encoded_prefix="$(python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$object")"
url="https://storage.googleapis.com/storage/v1/b/${bucket}/o?prefix=${encoded_prefix}&fields=items(name)&maxResults=10"
body="$(mktemp)"
trap 'rm -f "$body"' EXIT

for ((i = 1; i <= attempts; i++)); do
  code="$(curl -sS -o "$body" -w '%{http_code}' -H "Authorization: Bearer ${token}" "$url" 2>/dev/null)" || code="000"
  case "$code" in
    200)
      if python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); sys.exit(0 if any(i.get("name") == sys.argv[2] for i in d.get("items", [])) else 1)' "$body" "$object"; then
        echo "exists"
      else
        echo "absent"
      fi
      exit 0
      ;;
    404)
      echo "ERROR: bucket gs://${bucket} not found (HTTP 404); check UDP_GCP_STATE_BUCKET. Refusing to plan against empty state." >&2
      exit 1
      ;;
    403 | 429 | 5?? | 000)
      echo "WARN: state lookup for gs://${bucket}/${object} returned HTTP ${code} (attempt ${i}/${attempts})." >&2
      if ((i < attempts)); then sleep $((backoff * i)); fi
      ;;
    *)
      echo "ERROR: unexpected HTTP ${code} looking up gs://${bucket}/${object}: $(head -c 300 "$body")" >&2
      exit 1
      ;;
  esac
done

echo "ERROR: could not confirm whether gs://${bucket}/${object} exists after ${attempts} attempts (last HTTP ${code}). Refusing to plan against empty state; re-run once access is restored." >&2
exit 1
