#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
bash scripts/build-images.sh
bash scripts/test-image.sh
bash scripts/deploy-mesh.sh
