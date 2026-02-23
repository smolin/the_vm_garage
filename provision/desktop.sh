#!/usr/bin/env bash
# provision/desktop.sh -- installs X11, fvwm, TigerVNC, Chromium, and wires
# up the VNC service so a desktop is available immediately after provisioning.
#
# Assumes provision/base.sh has already run.  Runs as root.
# All user-facing config (xinitrc, fvwm, vnc) is written into kilroy's home.
#
# See: provision/base.sh, vms/*.yml

set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

# QEMU user networking does not forward IPv6; force IPv4 on all curl calls.
CURL="curl -4"

KILROY_HOME="/home/kilroy"

# ------------------------------------------------------------------
# Wait for apt lock
# ------------------------------------------------------------------
echo "INFO: [desktop] waiting for apt lock ..."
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
# Packages
# ------------------------------------------------------------------
echo "INFO: [desktop] installing X11 + desktop packages ..."
apt-get update -qq
apt-get install -y -qq \
    xserver-xorg-core \
    xserver-xorg-video-all \
    xserver-xorg-input-all \
    xinit \
    x11-xserver-utils \
    x11-utils \
    x11-apps \
    fvwm \
    xterm \
    xclip \
    xfonts-base \
    xfonts-100dpi \
    xfonts-75dpi \
    fonts-dejavu \
    chromium \
    chromium-sandbox \
    tigervnc-standalone-server \
    tigervnc-common

# ------------------------------------------------------------------
# .xinitrc
# ------------------------------------------------------------------
echo "INFO: [desktop] writing .xinitrc ..."
cat > "${KILROY_HOME}/.xinitrc" <<'EOF'
xsetroot -solid "#2b2b2b"
xterm &
exec fvwm
EOF

# ------------------------------------------------------------------
# .fvwm/config
# ------------------------------------------------------------------
echo "INFO: [desktop] writing fvwm config ..."
mkdir -p "${KILROY_HOME}/.fvwm"
cat > "${KILROY_HOME}/.fvwm/config" <<'EOF'
# Basic fvwm config -- see provision/desktop.sh
DefaultFont "xft:DejaVu Sans:size=10"
set_modekeys to Prefix

# Disable virtual desktop: single 1x1 desktop only
DesktopSize 1x1

Style * Font xft:DejaVu Sans:size=10

# ------------------------------------------------------------------
# Root menu
# ------------------------------------------------------------------
menu MainMenu pipe
    "Terminal"  Exec xterm
    "Browser"   Exec chromium --no-sandbox
    "Files"     Exec thunar
pipe end

RootMenu MainMenu

# ------------------------------------------------------------------
# Bindings
# ------------------------------------------------------------------
Key super_l A m any Popup MainMenu
Key Escape A A all ReturnToFocus

# ------------------------------------------------------------------
# Taskbar (FvwmTaskBar)
# ------------------------------------------------------------------
Module FvwmTaskBar
*FvwmTaskBar: UseIconNames, ShowActiveOnly
EOF

# ------------------------------------------------------------------
# VNC password
# ------------------------------------------------------------------
echo "INFO: [desktop] writing VNC password ..."
mkdir -p "${KILROY_HOME}/.vnc"

# Use the VM_PASSWORD env var if set (passed from Taskfile provision task)
# Otherwise fall back to reading from kilroy's password (for backwards compatibility)
if [ -n "${VM_PASSWORD:-}" ]; then
    echo "${VM_PASSWORD}" | vncpasswd -f > "${KILROY_HOME}/.vnc/passwd"
else
    echo "WARNING: [desktop] VM_PASSWORD not set, VNC password may not match SSH password"
    # Fallback: use a default password (not recommended for VDI)
    echo "changeme" | vncpasswd -f > "${KILROY_HOME}/.vnc/passwd"
fi
chmod 600 "${KILROY_HOME}/.vnc/passwd"

# ------------------------------------------------------------------
# .vnc/xstartup  (same content as .xinitrc)
# ------------------------------------------------------------------
echo "INFO: [desktop] writing .vnc/xstartup ..."
cat > "${KILROY_HOME}/.vnc/xstartup" <<'EOF'
#!/bin/bash
xsetroot -solid "#2b2b2b"
xterm &
exec fvwm
EOF
chmod +x "${KILROY_HOME}/.vnc/xstartup"

# ------------------------------------------------------------------
# systemd unit: vncserver-kilroy.service
# ------------------------------------------------------------------
echo "INFO: [desktop] writing vncserver-kilroy.service ..."
cat > /etc/systemd/system/vncserver-kilroy.service <<EOF
[Unit]
Description=TigerVNC server for user kilroy (display :1)
After=network.target syslog.target

[Service]
Type=forking
User=kilroy
ExecStart=/usr/bin/vncserver :1 -geometry 1920x1080 -depth 24 -localhost 0 -AcceptCutText=1 -SendCutText=1
ExecStop=/usr/bin/vncserver -kill :1
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF

# Disable the package-default vncserver@1.service -- it runs as daemon,
# not kilroy, and does not work correctly.  See the systemd unit above.
systemctl daemon-reload
systemctl disable vncserver@1.service 2>/dev/null || true
systemctl enable  vncserver-kilroy.service
systemctl start  vncserver-kilroy.service || true   # best-effort on first boot

# ------------------------------------------------------------------
# Fix ownership
# ------------------------------------------------------------------
chown -R kilroy:kilroy "${KILROY_HOME}/.vnc"
chown -R kilroy:kilroy "${KILROY_HOME}/.fvwm"
chown    kilroy:kilroy "${KILROY_HOME}/.xinitrc"

echo "INFO: [desktop] done."
