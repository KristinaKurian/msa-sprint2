#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
for v in v1 v2; do
  docker build --progress=plain --build-arg "APP_VERSION=$v" -t "booking-service:task5-$v" booking-service
done
