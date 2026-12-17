#!/usr/bin/env bash
# Stopwatch for the manual deployment procedure (PROCEDURE.md).
# The operator performs every step by hand; this script only records times.
set -euo pipefail

VERSION="${1:?usage: $0 <version>}"
NS=app-manual
DEPLOY=capstone-app
CSV="$HOME/capstone/results/manual-runs.csv"
RUN_ID="$(date +%Y%m%d-%H%M%S)"

mkdir -p "$(dirname "$CSV")"
[ -f "$CSV" ] || echo "run_id,method,version,step,start,end,duration_s,status" > "$CSV"

AVAIL="$HOME/capstone/results/availability.csv"
[ -f "$AVAIL" ] || echo "run_id,method,version,requests,errors,mean_latency_s,max_latency_s" > "$AVAIL"
IP=$(kubectl get svc "$DEPLOY" -n "$NS" -o jsonpath='{.spec.clusterIP}')

# --- Measurement conditions -----------------------------------------------
[ -z "$(docker ps -q)" ] || { echo "Stop all Docker containers first (docker ps is not empty)"; exit 1; }
awk '{ exit !($1 > 300) }' /proc/uptime || { echo "Server booted less than 5 minutes ago, wait"; exit 1; }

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

echo "Run $RUN_ID: manual deployment of version $VERSION"
read -rp "Press Enter to START the clock "

WLOG=$(mktemp)
( while true; do
    r=$(curl -s -o /dev/null -m 1 -w '%{http_code} %{time_total}' "http://$IP/" || true)
    if [ "${r%% *}" = "200" ]; then echo "ok ${r#* }"; else echo err; fi >> "$WLOG"
    sleep 0.5
  done ) &
WPID=$!
trap 'kill $WPID 2>/dev/null || true; rm -f "$WLOG"' EXIT

manual_step build  "docker build"
manual_step push   "docker push"
manual_step edit   "set image tag in deployment.yaml"
manual_step apply  "kubectl apply"
echo "[wait_ready] waiting for rollout and new version..."
wait_ready
kill $WPID 2>/dev/null || true
REQ=$(wc -l < "$WLOG")
ERR=$(grep -c '^err' "$WLOG" || true)
LAT=$(awk '$1=="ok"{n++; s+=$2; if($2>m) m=$2} END{if(n) printf "%.3f,%.3f", s/n, m; else printf ","}' "$WLOG")
echo "$RUN_ID,manual,$VERSION,$REQ,$ERR,$LAT" >> "$AVAIL"
echo "  availability: $REQ requests, $ERR errors, latency mean,max: $LAT s"
manual_step record "git commit and push in capstone-manual"

echo "Done. Results appended to $CSV"
