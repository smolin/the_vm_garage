#!/usr/bin/env bash
# base/launch.sh -- generic QEMU VM launcher.  All per-VM configuration
# comes in via environment variables (the Taskfile sets these from the
# vms/*.yml manifests).  See base/launch-bg.sh for the nohup wrapper.
#
# Required env vars:
#   VM_NAME          human-readable name (used for the QEMU window title)
#   VM_IMAGE         path to the qcow2 overlay to boot
#   SSH_PORT         host-side SSH port to forward
#
# Optional env vars:
#   VNC_PORT         host-side VNC port; if set, adds VNC hostfwd + GPU device
#   MEMORY           RAM allocation (default: 8G)
#   CPUS             vCPU count (default: 4)
#   CLOUD_INIT_ISO   path to cloud-init.iso; if set, attaches as a CD-ROM
#
# See: vms/*.yml for the manifests that drive these values.

set -euo pipefail

# ------------------------------------------------------------------
# Mandatory vars
# ------------------------------------------------------------------
: "${VM_NAME:?VM_NAME is required}"
: "${VM_IMAGE:?VM_IMAGE is required}"
: "${SSH_PORT:?SSH_PORT is required}"

# ------------------------------------------------------------------
# Defaults
# ------------------------------------------------------------------
MEMORY="${MEMORY:-8G}"
CPUS="${CPUS:-4}"

# ------------------------------------------------------------------
# Architecture detection
# TARGET_ARCH may be set by the caller (Taskfile reads it from the
# VM manifest).  When it is not set, fall back to the host arch.
# ------------------------------------------------------------------
ARCH="${TARGET_ARCH:-$(uname -m)}"

# ------------------------------------------------------------------
# Build the QEMU command in an array to avoid quoting nightmares
# ------------------------------------------------------------------
# Build the hostfwd string; VNC is appended later if VNC_PORT is set.
HOSTFWDS="hostfwd=tcp::${SSH_PORT}-:22"

QEMU_ARGS=(
    -name        "$VM_NAME"
    -m           "$MEMORY"
    -smp         "cores=${CPUS},threads=1"
    -drive       "file=${VM_IMAGE},if=virtio"
    -serial      stdio
)

# ------------------------------------------------------------------
# Arch-specific: accelerator, firmware, GPU
# ------------------------------------------------------------------
case "$ARCH" in
    aarch64|arm64)
        # HVF is the macOS hypervisor framework (arm64 Macs).
        # On Linux, fall back to KVM or tcg.
        if [ "$(uname -s)" = "Darwin" ]; then
            QEMU_ARGS+=( -accel hvf )
        elif [ -c /dev/kvm ]; then
            QEMU_ARGS+=( -accel kvm )
        else
            QEMU_ARGS+=( -accel tcg )
        fi

        # arm64 needs UEFI pflash firmware.  The vars file is per-VM
        # (it is mutated at runtime) and lives next to the image.
        # Paths are for Homebrew QEMU on macOS; adjust if running on Linux.
        FIRMWARE_CODE="/opt/homebrew/share/qemu/edk2-aarch64-code.fd"
        VARS_TEMPLATE="/opt/homebrew/share/qemu/edk2-arm-vars.fd"
        VARS_FILE="${VM_IMAGE%.qcow2}-efi-vars.fd"
        if [ ! -f "$VARS_FILE" ]; then
            cp "$VARS_TEMPLATE" "$VARS_FILE"
        fi
        QEMU_ARGS+=(
            -drive "if=pflash,format=raw,readonly=on,file=${FIRMWARE_CODE}"
            -drive "if=pflash,format=raw,file=${VARS_FILE}"
            -machine virt,gic-version=3
        )

        # virtio-gpu-pci is intentionally omitted; the guest runs TigerVNC
        # which does not need a host-side GPU device.  See provision/desktop.sh.
        ;;

    x86_64|amd64)
        # KVM on Linux, tcg fallback
        if [ -c /dev/kvm ]; then
            QEMU_ARGS+=( -accel kvm )
        else
            QEMU_ARGS+=( -accel tcg )
        fi

        QEMU_ARGS+=( -machine pc-i440fx-6.2 )

        # Haswell exposes SSSE3/SSE4/AVX; required by e.g. Homebrew's
        # Linux binaries.  Under tcg this is just advertised flags --
        # no matching host hardware needed.  Under KVM it acts as a
        # cap (won't expose anything the host doesn't have).
        QEMU_ARGS+=( -cpu Haswell )

        # virtio-vga is intentionally omitted; see arm64 comment above.
        ;;

    *)
        echo "ERROR: unsupported architecture: ${ARCH}"
        exit 1
        ;;
esac

# ------------------------------------------------------------------
# VNC port-forward (only if VNC_PORT is set)
# ------------------------------------------------------------------
# Forward the VNC port through to TigerVNC in the guest (no -vnc flag;
# QEMU's built-in VNC would bind the same port and block the hostfwd).
# The guest always runs TigerVNC on display :1 (port 5901).  See provision/desktop.sh.
if [ -n "${VNC_PORT:-}" ]; then
    HOSTFWDS="${HOSTFWDS},hostfwd=tcp::${VNC_PORT}-:5901"
fi

# ------------------------------------------------------------------
# Netdev + NIC (emitted after VNC so all hostfwds are collected)
# ------------------------------------------------------------------
QEMU_ARGS+=(
    -netdev "user,id=net0,${HOSTFWDS}"
    -device virtio-net-pci,netdev=net0
)

# ------------------------------------------------------------------
# Cloud-init ISO (optional)
# ------------------------------------------------------------------
if [ -n "${CLOUD_INIT_ISO:-}" ] && [ -f "${CLOUD_INIT_ISO}" ]; then
    QEMU_ARGS+=( -cdrom "$CLOUD_INIT_ISO" )
fi

# ------------------------------------------------------------------
# Launch
# ------------------------------------------------------------------
# Normalize arch for the QEMU binary name.  macOS reports arm64 but
# the binary is qemu-system-aarch64; TARGET_ARCH may say amd64 but
# the binary is qemu-system-x86_64.
case "$ARCH" in
    arm64)     QEMU_ARCH="aarch64" ;;
    amd64)     QEMU_ARCH="x86_64"  ;;
    *)         QEMU_ARCH="$ARCH"   ;;
esac

echo "INFO: starting ${VM_NAME} (image: ${VM_IMAGE}, SSH: ${SSH_PORT}${VNC_PORT:+, VNC: $VNC_PORT})"
echo "INFO: qemu-system-${QEMU_ARCH} ${QEMU_ARGS[*]}"

exec qemu-system-"${QEMU_ARCH}" "${QEMU_ARGS[@]}"
