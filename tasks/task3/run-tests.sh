#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
mkdir -p results

LOG="results/test-log.txt"

exec > >(tee "$LOG") 2>&1

echo "=== Docker containers ==="
docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'

START="$(date -u +%FT%TZ)"
status=0

echo "=== Task 3 tests ==="
docker compose exec -T apollo-gateway \
    node test/live-check.js || status=$?

echo "=== Subgraph logs ==="
logs="$(docker compose logs --since "$START" --no-color \
    booking-subgraph hotel-subgraph promocode-subgraph)"

echo "$logs"

if [[ "$status" != 0 ]]; then
    echo "Task 3 checks failed"
    exit "$status"
fi

echo "=== Log validation ==="

grep -F 'HOTEL_BATCH count=3 ids=test-hotel-2,test-hotel-1,task3-missing-hotel' <<< "$logs"
grep -F 'ACL_ALLOW' <<< "$logs"
grep -F 'ACL_DENY' <<< "$logs"
grep -F 'PROMO_OVERRIDE' <<< "$logs"

echo "=== All checks passed ==="
echo "Evidence saved to $LOG"