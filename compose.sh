#!/usr/bin/env bash
# Thin wrapper around `docker compose` that pins the project name and the
# two compose files this stack uses. Anchors to this script's directory so
# the relative -f paths resolve regardless of the caller's CWD.
#
# Usage: ./compose.sh <any docker compose subcommand and args>
#   ./compose.sh ps
#   ./compose.sh logs -f ac-worldserver
#   ./compose.sh build ac-worldserver ac-authserver ac-db-import
#   ./compose.sh restart ac-worldserver
#   ./compose.sh down
set -euo pipefail

cd "$(dirname "$0")"

# Without this pin, docker compose derives the project name from the upstream
# tree's directory and creates new empty volumes — "losing" all DB and client data.
export COMPOSE_PROJECT_NAME=wow-wotlk-playerbot-server

exec docker compose \
    -f upstream/azerothcore-wotlk/docker-compose.yml \
    -f docker-compose.override.yml \
    "$@"
