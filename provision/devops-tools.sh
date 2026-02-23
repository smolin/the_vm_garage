#!/usr/bin/env bash
# provision/devops-tools.sh -- installs DevOps and development tools:
# kubectl, AWS CLI v2, AWS Session Manager plugin, and Azure CLI.
#
# Assumes provision/base.sh has already run (curl, gpg, unzip, Node.js present).
# Runs as root.
#
# See: provision/base.sh, provision/ai_tools.sh, vms/*.yml

set -euo pipefail

# QEMU user networking does not forward IPv6; force IPv4 on all curl calls.
CURL="curl -4"

# ------------------------------------------------------------------
# kubectl (disabled for now)
# ------------------------------------------------------------------
# echo "INFO: [devops-tools] installing kubectl ..."
# ARCH="$(uname -m)"
# case "$ARCH" in
#     aarch64|arm64) KUBECTL_ARCH="arm64" ;;
#     x86_64|amd64)  KUBECTL_ARCH="amd64" ;;
#     *)             echo "ERROR: unsupported arch ${ARCH}"; exit 1 ;;
# esac
# KUBECTL_VERSION=$($CURL -fsSL https://dl.k8s.io/release/stable.txt)
# $CURL -fsSL \
#     "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/${KUBECTL_ARCH}/kubectl" \
#     -o /usr/local/bin/kubectl
# chmod +x /usr/local/bin/kubectl

# ------------------------------------------------------------------
# AWS CLI v2
# ------------------------------------------------------------------
echo "INFO: [devops-tools] installing AWS CLI v2 ..."
apt-get install -y -qq awscli

# ------------------------------------------------------------------
# AWS Session Manager plugin
# ------------------------------------------------------------------
echo "INFO: [devops-tools] installing AWS Session Manager plugin ..."
ARCH="$(uname -m)"
case "$ARCH" in
    aarch64|arm64) SSM_ARCH="ubuntu_arm64" ;;
    x86_64|amd64)  SSM_ARCH="ubuntu_64bit" ;;
    *)             echo "ERROR: unsupported arch ${ARCH}"; exit 1 ;;
esac
$CURL -fsSL \
    "https://s3.amazonaws.com/session-manager-downloads/plugin/latest/${SSM_ARCH}/session-manager-plugin.deb" \
    -o /tmp/session-manager-plugin.deb
dpkg -i /tmp/session-manager-plugin.deb
rm -f /tmp/session-manager-plugin.deb

# ------------------------------------------------------------------
# Azure CLI
# ------------------------------------------------------------------
echo "INFO: [devops-tools] installing Azure CLI ..."
apt-get install -y -qq azure-cli

echo "INFO: [devops-tools] done."
