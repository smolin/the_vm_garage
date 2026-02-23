#!/usr/bin/env bash
# wait-for-ssh.sh -- poll until SSH is accepting connections on a given port.
# Usage: ./wait-for-ssh.sh <port> [host] [identity_file]
# Defaults host to 127.0.0.1 if omitted.
# Exits 0 once SSH responds, 1 if it times out after 5 minutes.
# See: Taskfile.yml (wait task), base/cloud-init/user-data (the key)

set -euo pipefail

PORT="${1:?Usage: wait-for-ssh.sh <port> [host] [identity_file]}"
HOST="${2:-127.0.0.1}"
IDENTITY="${3:-}"
TIMEOUT=300   # seconds
INTERVAL=2    # seconds between attempts

ELAPSED=0
while [ "$ELAPSED" -lt "$TIMEOUT" ]; do
    SSH_ARGS=( -o ConnectTimeout=2
               -o StrictHostKeyChecking=no
               -o UserKnownHostsFile=/dev/null
               -o BatchMode=yes
               -p "$PORT" )
    [ -n "$IDENTITY" ] && SSH_ARGS+=( -i "$IDENTITY" )

    if ssh "${SSH_ARGS[@]}" kilroy@"$HOST" echo "SSH ready" 2>/dev/null; then
        echo "INFO: SSH is up on ${HOST}:${PORT}"
        exit 0
    fi
    echo "INFO: waiting for SSH on ${HOST}:${PORT} ... (${ELAPSED}s elapsed)"
    sleep "$INTERVAL"
    ELAPSED=$(( ELAPSED + INTERVAL ))
done

echo "ERROR: SSH did not come up on ${HOST}:${PORT} within ${TIMEOUT}s"
exit 1
