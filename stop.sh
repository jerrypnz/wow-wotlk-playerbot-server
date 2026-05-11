#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

echo "Stopping AzerothCore Playerbots stack..."
./compose.sh down

echo
echo "Done. Volumes preserved — DB and client data survive."
echo "Resume with ./start.sh"
