#!/usr/bin/env bash
set -euo pipefail

export COMPOSE_PROJECT_NAME=wow-wotlk-playerbot-server

BACKUP_DIR="$HOME/Backups/wow-playerbots"
FILE="${1:-}"

if [ -z "$FILE" ]; then
    echo "Usage: $0 <backup-file.sql.gz>"
    echo
    echo "Available backups:"
    ls -1tlh "$BACKUP_DIR"/wow-backup-*.sql.gz 2>/dev/null || echo "  (none)"
    exit 1
fi

if [ ! -f "$FILE" ]; then
    echo "File not found: $FILE" >&2
    exit 1
fi

echo "About to RESTORE from $FILE."
echo "This will OVERWRITE acore_auth, acore_characters, acore_playerbots."
read -r -p "Type 'yes' to proceed: " confirm
[ "$confirm" = "yes" ] || { echo "Aborted."; exit 1; }

gunzip -c "$FILE" | docker exec -i ac-database mysql -uroot -ppassword

echo
echo "Restore complete. Restarting worldserver to pick up the new state..."
cd "$(dirname "$0")"
docker compose \
    -f upstream/azerothcore-wotlk/docker-compose.yml \
    -f docker-compose.override.yml \
    restart ac-worldserver
echo "Done."
