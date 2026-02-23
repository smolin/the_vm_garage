#!/usr/bin/env bash
# base/launch-bg.sh -- nohup wrapper around launch.sh.  Logs console output
# to logs/<VM_NAME>.log.  All env vars expected by launch.sh must be set
# before calling this script (the Taskfile does this).
#
# Usage:  VM_NAME=foo VM_IMAGE=... SSH_PORT=... ./base/launch-bg.sh
#
# See: base/launch.sh for the full list of env vars.

set -euo pipefail

: "${VM_NAME:?VM_NAME is required}"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LOG_DIR="${ROOT}/logs"

mkdir -p "$LOG_DIR"

LOG_FILE="${LOG_DIR}/${VM_NAME}.log"

echo "INFO: launching ${VM_NAME} in background, log: ${LOG_FILE}"

nohup env \
    VM_NAME="$VM_NAME" \
    VM_IMAGE="${VM_IMAGE}" \
    SSH_PORT="${SSH_PORT}" \
    VNC_PORT="${VNC_PORT:-}" \
    MEMORY="${MEMORY:-8G}" \
    CPUS="${CPUS:-4}" \
    CLOUD_INIT_ISO="${CLOUD_INIT_ISO:-}" \
    TARGET_ARCH="${TARGET_ARCH:-}" \
    bash "${SCRIPT_DIR}/launch.sh" \
    >"$LOG_FILE" 2>&1 &

echo "INFO: PID $!"
