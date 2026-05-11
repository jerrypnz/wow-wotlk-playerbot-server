#!/usr/bin/env bash
set -euo pipefail

# Stays project-name aware so the container reference resolves the same
# way as start.sh after the upstream/ restructure.
export COMPOSE_PROJECT_NAME=wow-wotlk-playerbot-server

BACKUP_DIR="$HOME/Backups/wow-playerbots"
KEEP=10

mkdir -p "$BACKUP_DIR"

TIMESTAMP=$(date +%Y%m%d_%H%M%S)
OUTFILE="$BACKUP_DIR/wow-backup-$TIMESTAMP.sql.gz"

echo "Backing up to $OUTFILE ..."

docker exec ac-database mysqldump \
    -uroot -ppassword \
    --single-transaction \
    --quick \
    --routines \
    --triggers \
    --databases acore_auth acore_characters acore_playerbots \
    | gzip > "$OUTFILE"

SIZE=$(du -h "$OUTFILE" | cut -f1)
echo "Done — $SIZE"

# Rotate: keep newest $KEEP, delete the rest
mapfile -t old < <(ls -1t "$BACKUP_DIR"/wow-backup-*.sql.gz 2>/dev/null | tail -n +$((KEEP + 1)))
if [ ${#old[@]} -gt 0 ]; then
    echo "Rotating ${#old[@]} old backup(s):"
    for f in "${old[@]}"; do
        echo "  rm $f"
        rm -- "$f"
    done
fi
