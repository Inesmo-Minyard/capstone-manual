#!/usr/bin/env bash
# Stopwatch for the manual rollback procedure (PROCEDURE.md, Rollback).
# The bad release must already be running; the argument is the last good version.
set -euo pipefail

VERSION="${1:?usage: $0 <good-version>}"
NS=app-manual
DEPLOY=capstone-app
MANIFEST="$HOME/capstone/k8s-manual/deployment.yaml"
CSV="$HOME/capstone/results/recovery-runs.csv"
RUN_ID="$(date +%Y%m%d-%H%M%S)"

mkdir -p "$(dirname "$CSV")"
[ -f "$CSV" ] || echo "run_id,method,version,step,start,end,duration_s,status" > "$CSV"

AVAIL="$HOME/capstone/results/availability.csv"
[ -f "$AVAIL" ] || echo "run_id,method,version,requests,errors,mean_latency_s,max_latency_s" > "$AVAIL"
IP=$(kubectl get svc "$DEPLOY" -n "$NS" -o jsonpath='{.spec.clusterIP}')

# --- Measurement conditions -----------------------------------------------
[ -z "$(docker ps -q)" ] || { echo "Stop all Docker containers first (docker ps is not empty)"; exit 1; }
awk '{ exit !($1 > 300) }' /proc/uptime || { echo "Server booted less than 5 minutes ago, wait"; exit 1; }
CURRENT=$(curl -s -m 2 "http://$IP/" | grep -o '"version":"[^"]*"' | cut -d'"' -f4)
[ "$CURRENT" != "$VERSION" ] || { echo "Already running $VERSION: deploy the bad release first"; exit 1; }

now() { date +%s.%N; }

record() {  # step start end status
  local dur
  dur=$(awk "BEGIN {printf \"%.3f\", $3 - $2}")
  echo "$RUN_ID,manual,$VERSION,$1,$2,$3,$dur,$4" >> "$CSV"
  printf '  %-12s %8.1f s  %s\n' "$1" "$dur" "$4"
}

manual_step() {  # name description
  local start
  start=$(now)
  read -rp "[$1] $2 -> press Enter when done "
  record "$1" "$start" "$(now)" ok
}

wait_ready() {
  local start ip
  start=$(now)
  if ! kubectl rollout status "deployment/$DEPLOY" -n "$NS" --timeout=300s >/dev/null; then
    record wait_ready "$start" "$(now)" failed
    exit 1
  fi
  ip=$(kubectl get svc "$DEPLOY" -n "$NS" -o jsonpath='{.spec.clusterIP}')
  until curl -s -m 1 "http://$ip/" | grep -q "\"version\":\"$VERSION\""; do
    sleep 0.2
  done
  record wait_ready "$start" "$(now)" ok
}

echo "Run $RUN_ID: manual rollback from $CURRENT to $VERSION"
read -rp "Press Enter to START the clock "

WLOG=$(mktemp)
( while true; do
    r=$(curl -s -o /dev/null -m 1 -w '%{http_code} %{time_total}' "http://$IP/" || true)
    if [ "${r%% *}" = "200" ]; then echo "ok ${r#* }"; else echo err; fi >> "$WLOG"
    sleep 0.5
  done ) &
WPID=$!
trap 'kill $WPID 2>/dev/null || true; rm -f "$WLOG"' EXIT

T0=$(now)
manual_step undo "kubectl rollout undo"
echo "[wait_ready] waiting for rollout and the good version..."
wait_ready
record restored "$T0" "$(now)" ok
kill $WPID 2>/dev/null || true
REQ=$(wc -l < "$WLOG")
ERR=$(grep -c '^err' "$WLOG" || true)
LAT=$(awk '$1=="ok"{n++; s+=$2; if($2>m) m=$2} END{if(n) printf "%.3f,%.3f", s/n, m; else printf ","}' "$WLOG")
echo "$RUN_ID,manual-rollback,$VERSION,$REQ,$ERR,$LAT" >> "$AVAIL"
echo "  availability: $REQ requests, $ERR errors, latency mean,max: $LAT s"

manual_step fix    "set image back to $VERSION in deployment.yaml"
manual_step record "kubectl diff, git commit and push"
END=$(now)
if kubectl diff -f "$MANIFEST" >/dev/null 2>&1; then DRIFT=no-drift; else DRIFT=DRIFT; fi
record consistent "$T0" "$END" "$DRIFT"

echo "Done. Results appended to $CSV"
