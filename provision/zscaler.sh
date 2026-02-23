#!/usr/bin/env bash
# provision/zscaler.sh -- installs Zscaler Client Connector (v3.7.2.45) and
# VPN tooling.  The bundle is an RPM tarball hosted on CloudFront; alien
# converts the RPM to a .deb for installation on the Debian guest.
#
# WARNING: Zscaler is x86_64-only.  On ARM64 hosts, the VM runs under QEMU
# TCG emulation which is too slow for production use.  See README Known Issues.
#
# Assumes provision/base.sh has already run.  Runs as root.
#
# See: provision/base.sh, provision/tcg-tuning.sh, vms/zscaler-xfvwm.yml

set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

# QEMU user networking does not forward IPv6; force IPv4 on all curl calls.
CURL="curl -4"

# CloudFront bundle: RPM tarball containing zscaler-client-3.7.2.45-1.x86_64.rpm
# and an RPM-only install helper (not used on Debian).
ZSCALER_BUNDLE_URL="https://d32a6ru7mhaq0c.cloudfront.net/zscaler-client-3.7.2.45-rpm.tar"
ZSCALER_RPM="zscaler-client-3.7.2.45-1.x86_64.rpm"

# ------------------------------------------------------------------
# Wait for apt lock
# ------------------------------------------------------------------
echo "INFO: [zscaler] waiting for apt lock ..."
WAIT=0
while fuser /var/lib/apt/lists/lock >/dev/null 2>&1 || fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1 ; do
    if [ $WAIT -ge 300 ]; then
        echo "ERROR: apt lock held for >5 minutes, giving up"
        exit 1
    fi
    sleep 2
    WAIT=$((WAIT + 2))
done

# ------------------------------------------------------------------
# Prerequisites
# ------------------------------------------------------------------
echo "INFO: [zscaler] installing prerequisites ..."
apt-get update -qq
apt-get install -y -qq \
    alien \
    libssl3 \
    libglib2.0-0 \
    libnss3 \
    libnspr4 \
    libatk1.0-0 \
    libatk-bridge2.0-0 \
    libcups2 \
    libdrm2 \
    libxkbcommon0 \
    libxcomposite1 \
    libxdamage1 \
    libxfixes3 \
    libxrandr2 \
    libgbm1 \
    libpango-1.0-0 \
    libcairo2 \
    libasound2 \
    libgpgme11 \
    libdbus-glib-1-2

# ------------------------------------------------------------------
# Qt5 libraries for Zscaler GUI
# ------------------------------------------------------------------
echo "INFO: [zscaler] installing Qt5 libraries for GUI ..."
apt-get install -y -qq \
    libqt5webenginewidgets5 \
    libqt5webenginecore5 \
    libqt5quick5 \
    libqt5printsupport5 \
    libqt5widgets5 \
    libqt5gui5 \
    libqt5sql5 \
    libqt5qml5 \
    libqt5webchannel5 \
    libqt5network5 \
    libqt5positioning5 \
    libqt5core5a

# ------------------------------------------------------------------
# VPN clients
# ------------------------------------------------------------------
echo "INFO: [zscaler] installing VPN clients ..."
apt-get install -y -qq \
    openvpn \
    network-manager-openvpn \
    openconnect

# ------------------------------------------------------------------
# Zscaler Client Connector
# ------------------------------------------------------------------
echo "INFO: [zscaler] downloading bundle from CloudFront ..."
$CURL -fsSL "${ZSCALER_BUNDLE_URL}" -o /tmp/zscaler-bundle.tar

echo "INFO: [zscaler] extracting RPM ..."
tar -xf /tmp/zscaler-bundle.tar -C /tmp "${ZSCALER_RPM}"

echo "INFO: [zscaler] converting RPM to .deb via alien ..."
# Run alien from /tmp so the generated .deb lands there directly.
pushd /tmp >/dev/null
alien --to-deb --scripts "${ZSCALER_RPM}"
popd >/dev/null
ZSCALER_DEB=$(ls -1 /tmp/zscaler-client_*.deb 2>/dev/null | head -1)

echo "INFO: [zscaler] installing .deb package ..."
dpkg -i "${ZSCALER_DEB}"

echo "INFO: [zscaler] verifying installation ..."
dpkg -l | grep -i zscaler || echo "WARNING: [zscaler] package not listed in dpkg"

# ------------------------------------------------------------------
# Disable AppArmor profiles for Zscaler
# ------------------------------------------------------------------
# AppArmor blocks Zscaler operations under QEMU TCG emulation (x86_64
# on arm64 hosts), causing connection failures.  Remove the profile
# files so they cannot be loaded by systemd or the Zscaler services.
echo "INFO: [zscaler] removing AppArmor profile files ..."
rm -f /etc/apparmor.d/opt.zscaler.bin.zsaservice
rm -f /etc/apparmor.d/opt.zscaler.bin.zstunnel
rm -f /etc/apparmor.d/opt.zscaler.bin.zsupdater
echo "INFO: [zscaler] AppArmor profiles removed"

# ------------------------------------------------------------------
# Enable and start Zscaler services
# ------------------------------------------------------------------
echo "INFO: [zscaler] enabling and starting services ..."
systemctl daemon-reload

# List all Zscaler services that were installed
ZSCALER_SERVICES=$(systemctl list-unit-files | grep -i zscaler | awk '{print $1}' || true)

if [ -z "${ZSCALER_SERVICES}" ]; then
    echo "WARNING: [zscaler] no Zscaler systemd services found"
    echo "INFO: [zscaler] installed files:"
    dpkg -L zscaler-client | grep -E '(bin|service)' || true
else
    echo "INFO: [zscaler] found services: ${ZSCALER_SERVICES}"
    for SERVICE in ${ZSCALER_SERVICES}; do
        echo "INFO: [zscaler] enabling and starting ${SERVICE}"
        systemctl enable "${SERVICE}" || echo "WARNING: [zscaler] failed to enable ${SERVICE}"
        systemctl start "${SERVICE}" || echo "WARNING: [zscaler] failed to start ${SERVICE}"
    done
fi

# ------------------------------------------------------------------
# Cleanup
# ------------------------------------------------------------------
echo "INFO: [zscaler] cleaning up temporary files ..."
rm -f /tmp/zscaler-bundle.tar /tmp/"${ZSCALER_RPM}" "${ZSCALER_DEB}"

echo "INFO: [zscaler] done."
