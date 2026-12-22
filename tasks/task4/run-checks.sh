#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p results
# The four named jobs have explicit dependencies and run on the local shell.
gitlab-ci-local build test deploy tag 2>&1 | tee results/build-log.txt
bash collect-results.sh
