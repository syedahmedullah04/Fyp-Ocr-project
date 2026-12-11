#!/usr/bin/env bash
# Pull the latest code from GitHub and rebuild/restart HarfScan.
#   cd /opt/harfscan/deploy && bash update.sh
set -euo pipefail
cd "$(dirname "$0")"
git pull --ff-only
docker compose up -d --build
docker image prune -f
docker compose ps
echo "Models load for about a minute; check: docker compose logs -f api"
