#!/usr/bin/env bash
# Availability and correctness probe for fault-injection runs.
# Every 0.5 s logs: time, HTTP code, version, and whether the response is correct
# ("message" field present with the expected text). Press Enter to stop.
set -euo pipefail
NS="${1:?usage: $0 <namespace> <label>}"
LABEL="${2:?usage: $0 <namespace> <label>}"
IP=$(kubectl get svc capstone-app -n "$NS" -o jsonpath='{.spec.clusterIP}')
LOG="$HOME/capstone/results/faults/$(date +%Y%m%d-%H%M%S)-$NS-$LABEL.log"
mkdir -p "$(dirname "$LOG")"

( while true; do
    body=$(curl -s -m 1 -w ' %{http_code}' "http://$IP/" || echo ' 000')
    code=${body##* }
    ver=$(echo "$body" | grep -o '"version":"[^"]*"' | cut -d'"' -f4 || true)
    if echo "$body" | grep -q '"message":"Hello from capstone-app"'; then ok=correct; else ok=WRONG; fi
    echo "$(date +%s.%N) $code ${ver:-none} $ok" >> "$LOG"
    sleep 0.5
  done ) &
PID=$!
trap 'kill $PID 2>/dev/null || true' EXIT

echo "Probing $NS ($IP), log: $LOG"
read -rp "Inject the fault, observe, then press Enter to stop "
kill $PID 2>/dev/null || true
echo "requests: $(wc -l < "$LOG")"
echo "by HTTP code:";  awk '{print "  " $2}' "$LOG" | sort | uniq -c
echo "by version:";    awk '{print "  " $3}' "$LOG" | sort | uniq -c
echo "by content:";    awk '{print "  " $4}' "$LOG" | sort | uniq -c
