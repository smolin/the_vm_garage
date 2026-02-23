#!/usr/bin/env bash
# provision/base.sh -- base provisioning module.  Installs common CLI tools
# that other modules depend on (curl, gpg, unzip, Node.js, etc.).  This
# module must run first; see vms/*.yml for the ordering.
#
# Runs as root (the Taskfile SCPs this to the guest and invokes via sudo).
# Does NOT write its own marker file -- the provisioning harness handles that.
#
# See: provision/devops-tools.sh, provision/desktop.sh, provision/zscaler.sh

set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

# QEMU user networking does not forward IPv6; force IPv4 on all curl calls.
# See base/cloud-init/user-data for the .curlrc equivalent for interactive use.
CURL="curl -4"

KILROY_HOME="/home/kilroy"

# ------------------------------------------------------------------
# Wait for apt lock
# ------------------------------------------------------------------
# cloud-init and systemd may trigger background apt activity
# (unattended-upgrades, package installs).  Wait for the lock.
echo "INFO: [base] waiting for apt lock ..."
WAIT=0
while fuser /var/lib/apt/lists/lock >/dev/null 2>&1 || fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1 ; do
    if [ $WAIT -ge 300 ]; then
        echo "ERROR: apt lock held for >5 minutes, giving up"
        exit 1
    fi
    sleep 2
    WAIT=$((WAIT + 2))
done

echo "INFO: [base] updating package index ..."
apt-get update -qq

# ------------------------------------------------------------------
# Core packages
# ------------------------------------------------------------------
echo "INFO: [base] installing core packages ..."
apt-get install -y -qq \
    age \
    bat \
    ca-certificates \
    curl \
    direnv \
    git \
    gnupg \
    htop \
    jq \
    lsb-release \
    tmux \
    unzip \
    vim \
    wget \
    ripgrep \
    fd-find \
    tree \
    ncdu

# Debian ships bat as "batcat"; create the expected symlink.
if [ ! -e /usr/local/bin/bat ] && command -v batcat >/dev/null 2>&1; then
    ln -sf "$(command -v batcat)" /usr/local/bin/bat
fi

# ------------------------------------------------------------------
# Node.js 22 via NodeSource
# ------------------------------------------------------------------
echo "INFO: [base] installing Node.js 22 ..."
$CURL -fsSL https://deb.nodesource.com/setup_22.x | bash -
apt-get install -y -qq nodejs

# ------------------------------------------------------------------
# yq  (binary download, not the python wrapper)
# ------------------------------------------------------------------
echo "INFO: [base] installing yq ..."
ARCH="$(uname -m)"
case "$ARCH" in
    aarch64|arm64) YQ_ARCH="arm64" ;;
    x86_64|amd64)  YQ_ARCH="amd64" ;;
    *)             echo "ERROR: unsupported arch ${ARCH}"; exit 1 ;;
esac

YQ_VERSION="v4.40.5"
$CURL -fsSL \
    "https://github.com/mikefarah/yq/releases/download/${YQ_VERSION}/yq_linux_${YQ_ARCH}" \
    -o /usr/local/bin/yq
chmod +x /usr/local/bin/yq

# ------------------------------------------------------------------
# Home directory ownership (before Homebrew install)
# ------------------------------------------------------------------
# cloud-init does not always chown the home directory correctly
# (observed on x86_64 guests under tcg).  Fix it here before
# installing Homebrew as kilroy.  Idempotent; safe on guests where
# cloud-init already got it right.
echo "INFO: [base] fixing kilroy home ownership ..."
chown -R kilroy:kilroy /home/kilroy

# ------------------------------------------------------------------
# Homebrew  (installed as kilroy) (commented out for now)
# ------------------------------------------------------------------
# echo "INFO: [base] installing Homebrew ..."
# su - kilroy -c 'eval "$(curl -4 -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" <<< ""'

# Append the shellenv line so brew is on PATH in new shells.
# The exact path differs by arch; detect it.
BREW_PREFIX="/home/linuxbrew/.linuxbrew"
if [ -d "$BREW_PREFIX" ]; then
    SHELLENV_LINE='eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"'
    if ! grep -qF "$SHELLENV_LINE" "${KILROY_HOME}/.bashrc"; then
        echo "$SHELLENV_LINE" >> "${KILROY_HOME}/.bashrc"
    fi
fi

echo "INFO: [base] done."
