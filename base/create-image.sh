#!/usr/bin/env bash
# base/create-image.sh -- download the Debian 12 cloud image, resize it,
# and generate the cloud-init ISO.  Produces images/base-vm.qcow2 and
# base/cloud-init.iso.  Run this once; per-VM overlays are created by the
# Taskfile "create" task.
#
# Requires: qemu-img, wget, genisoimage (or mkisofs), uname
# See: vms/*.yml for the per-VM manifests that sit on top of this base.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

CLOUD_INIT_ISO="${SCRIPT_DIR}/cloud-init.iso"
CLOUD_INIT_DIR="${SCRIPT_DIR}/cloud-init"

# ------------------------------------------------------------------
# Architecture detection
# TARGET_ARCH may be set by the caller (Taskfile reads it from the
# VM manifest).  When it is not set, fall back to the host arch.
# ------------------------------------------------------------------
ARCH="${TARGET_ARCH:-$(uname -m)}"
case "$ARCH" in
    aarch64|arm64)
        DEBIAN_URL="https://cloud.debian.org/images/cloud/bookworm/latest/debian-12-genericcloud-arm64.qcow2"
        BASE_IMAGE="${ROOT}/images/base-vm.qcow2"
        ;;
    x86_64|amd64)
        DEBIAN_URL="https://cloud.debian.org/images/cloud/bookworm/latest/debian-12-genericcloud-amd64.qcow2"
        BASE_IMAGE="${ROOT}/images/base-vm-amd64.qcow2"
        ;;
    *)
        echo "ERROR: unsupported architecture: ${ARCH}"
        exit 1
        ;;
esac

# ------------------------------------------------------------------
# Download base image (skip if already present and non-empty)
# ------------------------------------------------------------------
mkdir -p "${ROOT}/images"

if [ -s "$BASE_IMAGE" ]; then
    echo "INFO: ${BASE_IMAGE} already exists, skipping download"
else
    echo "INFO: downloading Debian 12 cloud image (${ARCH}) ..."
    wget -O "$BASE_IMAGE" "$DEBIAN_URL"
fi

# ------------------------------------------------------------------
# Resize
# ------------------------------------------------------------------
echo "INFO: resizing base image to 40G ..."
qemu-img resize "$BASE_IMAGE" 40G

# ------------------------------------------------------------------
# Cloud-init ISO
# ------------------------------------------------------------------
echo "INFO: generating cloud-init ISO ..."

# Prefer genisoimage; fall back to mkisofs (same binary on many systems)
if command -v genisoimage >/dev/null 2>&1; then
    ISOIMG=genisoimage
elif command -v mkisofs >/dev/null 2>&1; then
    ISOIMG=mkisofs
else
    echo "ERROR: neither genisoimage nor mkisofs found"
    exit 1
fi

"$ISOIMG" \
    -output  "$CLOUD_INIT_ISO" \
    -volid   CIDATA \
    -joliet  \
    -rock    \
    -no-pad  \
    "${CLOUD_INIT_DIR}"

echo "INFO: done.  Base image: ${BASE_IMAGE}"
echo "INFO: cloud-init ISO: ${CLOUD_INIT_ISO}"
