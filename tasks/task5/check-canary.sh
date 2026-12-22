#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source scripts/common.sh
N="${CANARY_REQUESTS:-200}"
[[ "$N" =~ ^[0-9]+$ ]] && (( N >= 100 )) || { echo "CANARY_REQUESTS must be >=100" >&2; exit 1; }
start_gateway
wait_gateway
echo "[INFO] Canary: sending $N requests without feature header"
v1=0
v2=0
for ((i=1;i<=N;i++)); do
  request /ping
  expect_pong
  case "$version" in v1) v1=$((v1+1));; v2) v2=$((v2+1));; esac
done
awk -v n="$N" -v v1="$v1" -v v2="$v2" 'BEGIN {
  printf "v1: %d/%d (%.1f%%)\nv2: %d/%d (%.1f%%)\n",v1,n,100*v1/n,v2,n,100*v2/n
}'
# Random sample is not expected to yield exactly 90:10. Require both versions
# and a reasonable tolerance around the configured 10% canary.
if (( v2*100 < N*4 || v2*100 > N*16 )); then
  echo "[FAIL] v2 outside 4-16% statistical tolerance; inspect routes or retry with CANARY_REQUESTS=500" >&2
  exit 1
fi
echo "[PASS] Canary 90/10 within sampling tolerance; all $N responses HTTP 200/pong"
