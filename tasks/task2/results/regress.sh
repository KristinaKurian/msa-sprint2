#!/usr/bin/env bash
set -euo pipefail

# Supports tasks/task2/regress.sh and tasks/task2/results/regress.sh.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -f "$SCRIPT_DIR/docker-compose.yml" ]]; then
  cd "$SCRIPT_DIR"
else
  cd "$SCRIPT_DIR/.."
fi

[[ -f docker-compose.yml ]] || { echo "Run this script from tasks/task2 or tasks/task2/results." >&2; exit 1; }

mkdir -p results
REPORT="results/test-log.txt"

section() {
  printf '\n========== %s ==========\n' "$1"
}

{
  echo "Task2 integration report: $(date -u +%FT%TZ)"

  section "1. Integration tests"

  # Wait for the monolith API and its database schema.
  for ((i=0; i<120; i++)); do
    if curl -fsS --max-time 3 http://localhost:8084/api/bookings >/dev/null; then
      break
    fi
    sleep 2
  done
  curl -fsS --max-time 5 http://localhost:8084/api/bookings >/dev/null

  # WARNING: resets legacy fixture tables. Use only the local Task2 database.
  docker compose exec -T monolith-db psql -U hotelio -d hotelio -v ON_ERROR_STOP=1 -1 < ../../test/init-fixtures.sql
  docker compose exec -T monolith-db psql -U hotelio -d hotelio -v ON_ERROR_STOP=1 -1 < ../../test/task2-fixtures.sql
  docker compose run --rm --no-deps tester

  section "2. Docker containers"
  docker ps --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}'

  section "3. Monolith startup and gRPC proxy"
  docker compose logs --no-color monolith |
    grep -E 'Using GRPC BookingService|Started MonolithApplication|BookingService beans:| - (bookingService|grpcBookingService):'

  section "4. Legacy database"
  docker compose exec -T monolith-db psql -U hotelio -d hotelio -P pager=off -c "SELECT * FROM booking ORDER BY id;"

  section "5. Booking Service database"
  docker compose exec -T booking-db psql -U booking -d booking -P pager=off -c "SELECT * FROM bookings ORDER BY id;"

  section "6. Booking History database"
  docker compose exec -T history-db psql -U history -d history -P pager=off -c "SELECT * FROM booking_history ORDER BY booking_id;"

  section "7. REST listing"
  curl -fsS http://localhost:8084/api/bookings
  printf '\n'

  section "8. gRPC listing"
  docker compose exec -T booking-service python grpc_list.py

  section "9. Booking statistics"
  for g in user hotel day; do
    printf '\n--- Group by %s ---\n' "$g"
    curl -fsS "http://localhost:8085/statistics?group_by=$g"
    printf '\n'
  done

  section "10. Result"
  echo "PASS: integration tests and evidence collection completed."
  echo "Evidence saved to tasks/task2/$REPORT"
} 2>&1 | tee "$REPORT"
