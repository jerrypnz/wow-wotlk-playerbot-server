#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

# Same project-name pin as start.sh so we're stopping the right stack.
export COMPOSE_PROJECT_NAME=wow-wotlk-playerbot-server

echo "Stopping AzerothCore Playerbots stack..."
docker compose \
    -f upstream/azerothcore-wotlk/docker-compose.yml \
    -f docker-compose.override.yml \
    down

echo
echo "Done. Volumes preserved — DB and client data survive."
echo "Resume with ./start.sh"
