
#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR/.."

mkdir -p results

section() {
  printf '\n========== %s ==========\n' "$1"
}

{
  echo "Task 2 integration report"
  echo "Date: $(date -u +%FT%TZ)"

  section "1. Waiting for monolith"

  for ((i=0; i<120; i++)); do
    if curl -fsS --max-time 3 \
      http://localhost:8084/api/bookings >/dev/null; then
      break
    fi
    sleep 2
  done

  curl -fsS --max-time 5 \
    http://localhost:8084/api/bookings >/dev/null

  section "2. Initialize fixtures"

  docker compose exec -T monolith-db \
    psql -U hotelio -d hotelio -v ON_ERROR_STOP=1 -1 \
    < ../../test/init-fixtures.sql

  docker compose exec -T monolith-db \
    psql -U hotelio -d hotelio -v ON_ERROR_STOP=1 -1 \
    < ../../test/task2-fixtures.sql

  section "3. Integration tests"

  docker compose run --rm --no-deps tester

  section "4. Running containers"

  docker ps | tee results/docker-ps.txt

  section "5. Monolith gRPC proxy"

  docker compose logs --no-color monolith |
    grep -E 'Using GRPC BookingService|Started MonolithApplication|BookingService beans:| - (bookingService|grpcBookingService):'

  section "6. Legacy bookings"

  docker compose exec -T monolith-db \
    psql -U hotelio -d hotelio -P pager=off \
    -c "SELECT * FROM booking ORDER BY id;" |
    tee results/legacy-bookings.txt

  section "7. New service bookings"

  docker compose exec -T booking-db \
    psql -U booking -d booking -P pager=off \
    -c "SELECT * FROM bookings ORDER BY id;" |
    tee results/new-bookings.txt

  section "8. Booking history"

  docker compose exec -T history-db \
    psql -U history -d history -P pager=off \
    -c "SELECT * FROM booking_history ORDER BY booking_id;" |
    tee results/booking-history.txt

  section "9. REST bookings"

  curl -fsS http://localhost:8084/api/bookings |
    python3 -m json.tool |
    tee results/rest-bookings.json

  section "10. gRPC bookings"

  docker compose exec -T booking-service \
    python grpc_list.py |
    tee results/grpc-bookings.json

  section "11. Kafka events"

  docker compose exec -T kafka \
    kafka-console-consumer \
    --bootstrap-server kafka:9092 \
    --topic booking.created \
    --from-beginning \
    --max-messages 3 \
    --timeout-ms 10000

  section "12. Kafka consumer"

  docker compose logs --no-color booking-history-service |
    grep -F 'Processed BookingCreated' |
    tail -n 6

  section "13. Booking statistics"

  for g in user hotel day; do
    echo "--- Group by $g ---"
    curl -fsS "http://localhost:8085/statistics?group_by=$g"
    printf '\n'
  done

  section "14. Result"

  echo "PASS: integration tests and evidence collection completed."

} 2>&1 | tee results/test-log.txt
