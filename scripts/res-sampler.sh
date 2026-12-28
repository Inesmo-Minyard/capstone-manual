#!/usr/bin/env bash
# Node resource sampler for experiment 4 (works with or without K3s).
# Every 10 s: memory used/available, swap used (MiB) and CPU busy % since the last sample.
set -euo pipefail
LABEL="${1:?usage: $0 <label> [duration_s]}"
DUR="${2:-600}"
OUT="$HOME/capstone/results/resources/$(date +%Y%m%d-%H%M%S)-$LABEL.csv"
mkdir -p "$(dirname "$OUT")"
echo "ts,mem_used_mib,mem_avail_mib,swap_used_mib,cpu_busy_pct" > "$OUT"

cpu() { awk '/^cpu /{idle=$5+$6; t=0; for(i=2;i<=NF;i++) t+=$i; print t, idle}' /proc/stat; }
read -r T0 I0 < <(cpu)
END=$(( $(date +%s) + DUR ))
echo "Sampling '$LABEL' for $DUR s -> $OUT"
while [ "$(date +%s)" -lt "$END" ]; do
  sleep 10
  read -r T1 I1 < <(cpu)
  busy=$(awk -v dt=$((T1-T0)) -v di=$((I1-I0)) 'BEGIN{printf "%.1f", dt ? 100*(dt-di)/dt : 0}')
  T0=$T1; I0=$I1
  free -m | awk -v ts="$(date +%s)" -v b="$busy" '/^Mem:/{u=$3; a=$7} /^Swap:/{s=$3} END{print ts "," u "," a "," s "," b}' >> "$OUT"
  printf '.'
done
echo
awk -F, 'NR>1{n++; for(i=2;i<=5;i++){s[i]+=$i; if(n==1||$i<mn[i])mn[i]=$i; if(n==1||$i>mx[i])mx[i]=$i}}
  END{split("ts,mem_used,mem_avail,swap_used,cpu_busy_pct",h,",");
      printf "%d samples\n", n;
      for(i=2;i<=5;i++) printf "  %-13s mean %8.1f  min %8.1f  max %8.1f\n", h[i], s[i]/n, mn[i], mx[i]}' "$OUT"
