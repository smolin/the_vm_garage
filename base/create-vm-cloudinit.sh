#!/usr/bin/env bash
# base/create-vm-cloudinit.sh -- generates a per-VM cloud-init ISO with unique password.
# Called by Taskfile.yml create task.  The generated ISO is used only on first boot.
#
# Required env vars:
#   VM_NAME    VM name (used for the ISO filename)
#   PASSWORD   The unique password to set for the kilroy user
#   OUTPUT_DIR Directory where the ISO will be written
#
# See: Taskfile.yml create task, base/cloud-init/user-data

set -euo pipefail

# ------------------------------------------------------------------
# Mandatory vars
# ------------------------------------------------------------------
: "${VM_NAME:?VM_NAME is required}"
: "${PASSWORD:?PASSWORD is required}"
: "${OUTPUT_DIR:?OUTPUT_DIR is required}"

# ------------------------------------------------------------------
# Paths
# ------------------------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TEMPLATE_DIR="${SCRIPT_DIR}/cloud-init"
TEMP_DIR="$(mktemp -d)"
OUTPUT_ISO="${OUTPUT_DIR}/${VM_NAME}-cloud-init.iso"

# ------------------------------------------------------------------
# Generate cloud-init files
# ------------------------------------------------------------------
echo "INFO: generating cloud-init ISO for ${VM_NAME}"

# Copy base user-data and meta-data
cp "${TEMPLATE_DIR}/meta-data" "${TEMP_DIR}/"
cp "${TEMPLATE_DIR}/user-data" "${TEMP_DIR}/"

# Insert password-setting command into the runcmd section at the marker
# This sets the password on first boot, making each VM unique
sed -i.bak "s|# MARKER: unique password will be inserted here by create-vm-cloudinit.sh|  - echo \"kilroy:${PASSWORD}\" \| chpasswd|" "${TEMP_DIR}/user-data"
rm -f "${TEMP_DIR}/user-data.bak"

# ------------------------------------------------------------------
# Build the ISO
# ------------------------------------------------------------------
if command -v genisoimage >/dev/null 2>&1; then
    MKISOFS="genisoimage"
elif command -v mkisofs >/dev/null 2>&1; then
    MKISOFS="mkisofs"
else
    echo "ERROR: neither genisoimage nor mkisofs found"
    exit 1
fi

"${MKISOFS}" -output "${OUTPUT_ISO}" \
             -volid cidata \
             -joliet \
             -rock \
             "${TEMP_DIR}" >/dev/null 2>&1

rm -rf "${TEMP_DIR}"

echo "INFO: cloud-init ISO created at ${OUTPUT_ISO}"
