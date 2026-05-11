#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

# Refresh runtime configs from the user-owned source of truth.
mkdir -p upstream/azerothcore-wotlk/env/dist/etc/modules
cp -f config/modules/*.conf upstream/azerothcore-wotlk/env/dist/etc/modules/

echo "Starting AzerothCore Playerbots stack..."
./compose.sh up -d

echo
echo -n "Waiting for worldserver to bind :8085 inside the container "
for i in $(seq 1 300); do
    state=$(docker inspect -f '{{.State.Status}}' ac-worldserver 2>/dev/null || echo missing)
    if [ "$state" != "running" ]; then
        echo
        echo "ac-worldserver is in state '$state' — bailing." >&2
        echo "Check: ./compose.sh logs ac-worldserver" >&2
        exit 1
    fi
    # 8085 = 0x1F95 in /proc/net/tcp's hex local-address column.
    # Checking from inside the container avoids the host port-forwarder false positive.
    listening=$(docker exec ac-worldserver awk '$2 ~ /:1F95$/' /proc/net/tcp 2>/dev/null || true)
    if [ -n "$listening" ]; then
        echo
        echo "Ready in $((i * 2))s."
        echo
        echo "  Auth:  127.0.0.1:3724"
        echo "  World: 127.0.0.1:8085"
        echo
        echo "Logs:  ./compose.sh logs -f ac-worldserver"
        echo "Stop:  ./stop.sh"
        exit 0
    fi
    printf "."
    sleep 2
done

echo
echo "Timed out after 600s. Check: ./compose.sh logs ac-worldserver" >&2
exit 1
