#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

mkdir -p upstream/azerothcore-wotlk/env/dist/etc/modules
cp -f config/modules/*.conf upstream/azerothcore-wotlk/env/dist/etc/modules/

./compose.sh restart ac-worldserver
