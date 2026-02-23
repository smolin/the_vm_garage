# Setting ZScaler on Ubuntu Linux

A lot of this information will be useful for the more general case of setting
up an Ubuntu with VNC server, but unless you have a need to use ZScaler, I
recommend using a saner distro - one that doesn't use snaps and Wayland, for
a start.

Red Hat Enterprise might work better with ZScaler, but I can't confirm. Rocky
9, which is supposed to be bug-for-bug compatible with RHEL 9, certainly didn't
work

This is an opionated guide that dumps snaps, Wayland and Gnome in
favor of proper installs, X11 and xfce4.

Ref https://revenuemasters.atlassian.net/wiki/spaces/Validate/pages/2967470083



---

## Prerequisites

- TigerVNC server installed (`apt install tigervnc-standalone-server tigervnc-common`)
- Window manager installed (e.g., `apt install xfce4`)
- SSH access to the machine
- User account with sudo privileges



---

## VNC Password Setup

VNC requires a password file before the server can start:

```bash
vncpasswd
```

Note: VNC passwords are truncated to 8 characters maximum.



---

## VNC Startup Script

Create `~/.vnc/xstartup` to define what runs when VNC starts:

```bash
cat > ~/.vnc/xstartup <<'EOF'
#!/bin/bash

# Force DISPLAY to match VNC session - do this FIRST
export DISPLAY=:5

# Unset Wayland completely
unset WAYLAND_DISPLAY
unset GDK_BACKEND
unset QT_QPA_PLATFORM

# Unset session manager to avoid conflicts
unset SESSION_MANAGER

# Prevent systemd from interfering with environment
unset XDG_SESSION_ID
unset XDG_RUNTIME_DIR

# Start dbus locally (don't use system session bus)
if [ -z "$DBUS_SESSION_BUS_ADDRESS" ]; then
    eval $(dbus-launch --sh-syntax)
fi

# Start full XFCE4 session
exec startxfce4
EOF

chmod +x ~/.vnc/xstartup
```

**Why the environment variable handling matters:**
- VNC sets `DISPLAY=:5` automatically, but systemd user sessions and autostart
  apps may inherit `DISPLAY=:0` or `DISPLAY=wayland-0` from the main desktop
- Explicitly exporting `DISPLAY=:5` at the top ensures all child processes use
  the VNC display
- Unsetting `XDG_SESSION_ID` and `XDG_RUNTIME_DIR` prevents systemd user
  session from polluting the VNC environment with Wayland display settings



---

## VNC Configuration File

Create `~/.vnc/config` to set default VNC server options:

```bash
cat > ~/.vnc/config << 'EOF'
# Listen on all interfaces, not just localhost
localhost=no

# Allow multiple simultaneous connections
alwaysshared=yes
EOF
```

Without this, the VNC server may only listen on `127.0.0.1` and refuse
remote connections.

Verify with:
```bash
ss -tuln | grep 5905
# Should show 0.0.0.0:5905, not 127.0.0.1:5905
```



---

## Systemd User Service

### Create the service file

```bash
# Create user systemd directory
mkdir -p ~/.config/systemd/user

# Create the service file
# NOTE: Using display :5 instead of :1 to avoid conflicts with physical X server
cat > ~/.config/systemd/user/vncserver.service <<'EOF'
[Unit]
Description=TigerVNC server (display :5)
After=network.target

[Service]
Type=forking
ExecStart=/usr/bin/vncserver :5 -geometry 1920x1080 -depth 24 -localhost no
ExecStop=/usr/bin/vncserver -kill :5
Restart=on-failure

[Install]
WantedBy=default.target
EOF
```

**IMPORTANT**:
- Display :1 may be reserved by the physical X server (GDM/LightDM). Use use :5 here
- TigerVNC supports `-localhost no` to allow remote connections.
- VNC port will be 5900 + display number (display :5 = port 5905).



### Environment setup for SSH sessions

User systemd services require `XDG_RUNTIME_DIR` to be set.  When SSH'ing in,
this may not be set automatically.  Add to `~/.bashrc`:

```bash
echo 'export XDG_RUNTIME_DIR=/run/user/$(id -u)' >> ~/.bashrc
```

Or set it manually in the current session:

```bash
export XDG_RUNTIME_DIR=/run/user/$(id -u)
```



### Enable and start the service

```bash
# Reload systemd user daemon
systemctl --user daemon-reload

# Enable service to start on boot
systemctl --user enable vncserver.service

# Start service now
systemctl --user start vncserver.service

# Check status
systemctl --user status vncserver.service
```



### Enable lingering (critical for boot startup)

By default, user services only start when the user logs in.  Enable
"lingering" so the VNC service starts at boot without requiring login:

```bash
sudo loginctl enable-linger $(whoami)

# Verify lingering is enabled
ls /var/lib/systemd/linger/
```

Your username should appear in that directory.



---

## Verification

```bash
# Check service is enabled
systemctl --user is-enabled vncserver.service

# Check service is running
systemctl --user status vncserver.service

# List VNC servers
vncserver -list

# Check what's listening on VNC port (5905 for display :5)
sudo ss -tlnp | grep :5905
```



---

## Troubleshooting

### "Cannot establish any listening sockets - server already running"

This usually means:

1. **Stale log file confusing vncserver**: TigerVNC checks the log before starting.
   If previous attempts failed, the log contains errors that make it think a
   server is already running.

   ```bash
   # Remove stale VNC files
   rm -f ~/.vnc/$(hostname):*.log
   rm -f ~/.vnc/$(hostname):*.pid
   
   # Clean start
   systemctl --user restart vncserver.service
   ```

2. **Display number conflict**: Display :1 is often reserved by the physical
   X server (GDM, LightDM, etc.). Try a higher display number like :5.

   ```bash
   # Test manually first
   /usr/bin/vncserver :5 -geometry 1920x1080 -depth 24 -localhost no
   
   # If that works, update the systemd service to use :5
   ```

3. **Actual stale lock files**:

   ```bash
   sudo rm -f /tmp/.X5-lock
   sudo rm -f /tmp/.X11-unix/X5
   ```

### "You will require a password to access your desktops"

VNC password not set.  Run `vncpasswd` and restart the service.

### "Failed to connect to bus: No medium found"

`XDG_RUNTIME_DIR` not set.  Set it as shown in the environment setup section.

### Grey screen with X cursor only (no window manager or terminal)

The `~/.vnc/xstartup` script is either missing, not executable, or failing.

```bash
# Check if xstartup exists and is executable
ls -la ~/.vnc/xstartup

# Check the VNC log for errors
cat ~/.vnc/$(hostname):5.log

# Recreate xstartup
cat > ~/.vnc/xstartup <<'EOF'
#!/bin/bash
xterm &
exec icewm-session
EOF

chmod +x ~/.vnc/xstartup

# Restart VNC
export XDG_RUNTIME_DIR=/run/user/$(id -u)
systemctl --user restart vncserver.service
```

### Font path errors

Check the VNC log:

```bash
cat ~/.vnc/$(hostname):5.log
```

Install missing font packages if needed:

```bash
sudo apt install xfonts-base xfonts-75dpi xfonts-100dpi
```



---

## SSH Service Check

For completeness, verify SSH starts on boot.  With tinysshd (socket-activated):

```bash
# Check socket is enabled (this is what starts on boot)
systemctl is-enabled tinysshd.socket

# Check current connections
systemctl list-units --type=service | grep tinysshd
```

The socket should show "enabled".  The service instances are spawned
on-demand when connections arrive.



---

## Zscaler Client Connector Setup

Zscaler Client Connector (ZCC) requires special handling in VNC sessions due to
Qt6 compatibility issues with certain window managers.

### Installation

Download the deb from https://zportal.elevatepfs.com/

```bash
# Download the .deb package (replace with actual version/URL)
# Install with apt to handle dependencies
sudo apt install ./zscaler-client_4.2.0.64-1_amd64.deb
```



### Prerequisites for GUI

Zscaler's GUI (ZSTray) is built with Qt6 and requires:

1. **XFCE4 desktop environment** (Qt6 apps have compatibility issues with IceWM)
2. **dbus-x11** for D-Bus session support
3. **Proper DISPLAY variable** set to the VNC display

```bash
# Install XFCE4 and required packages
sudo apt install xfce4 xfce4-goodies dbus-x11
```



### Disable ZSTray and Other Problematic Auto-Start Apps

The Zscaler package installs a systemd user service that auto-starts ZSTray
on the wrong display. Additionally, many GNOME apps auto-start and cause
errors in XFCE VNC sessions.

**Disable the ZSTray systemd service:**

```bash
# Stop and mask the service
systemctl --user stop ZSTray.service
systemctl --user mask ZSTray.service
```

Masking prevents the service from being started by anything (including the
backend Zscaler services).

**Disable problematic autostart applications:**

System-wide autostart files are in `/etc/xdg/autostart/`. Override them
per-user by creating `~/.config/autostart/` with disabled entries:

```bash
mkdir -p ~/.config/autostart

# Disable ZSTray desktop autostart
echo '[Desktop Entry]
Hidden=true' > ~/.config/autostart/ZSTray.desktop

# Disable GNOME apps that don't work well in XFCE VNC
echo '[Desktop Entry]
Hidden=true' > ~/.config/autostart/nm-applet.desktop

echo '[Desktop Entry]
Hidden=true' > ~/.config/autostart/org.gnome.Evolution-alarm-notify.desktop

echo '[Desktop Entry]
Hidden=true' > ~/.config/autostart/ubuntu-advantage-notification.desktop

echo '[Desktop Entry]
Hidden=true' > ~/.config/autostart/update-notifier.desktop

# Disable all GNOME Settings Daemon components (not needed in XFCE)
for file in /etc/xdg/autostart/org.gnome.SettingsDaemon.*.desktop; do
    basename="$(basename "$file")"
    echo '[Desktop Entry]
Hidden=true' > ~/.config/autostart/"$basename"
done
```

These overrides prevent the apps from starting in your VNC session while
leaving them enabled in your main desktop session.



### Backend Services

The Zscaler backend services should be disabled by default and started manually
when needed:

```bash
# Disable auto-start
sudo systemctl disable zsaservice.service
sudo systemctl disable zstunnel.service
sudo systemctl disable ZSAUpm.service
```

### Manual Start Script

Create a helper script to start Zscaler with the correct display:

```bash
cat > ~/start-zscaler.sh << 'EOF'
#!/bin/bash
# Start Zscaler services and GUI on current VNC display

# Start backend services
sudo systemctl start zsaservice.service
sudo systemctl start zstunnel.service

# Launch ZSTray on current display
DISPLAY=${DISPLAY:-:5} /opt/zscaler/bin/ZSTray &

echo "Zscaler started. ZSTray window should appear in a moment."
EOF

chmod +x ~/start-zscaler.sh
```

Usage:

```bash
# After connecting to VNC session
~/start-zscaler.sh
```



### Troubleshooting

#### ZSTray window doesn't appear

Check what display ZSTray is using:

```bash
pgrep ZSTray | head -1 | xargs -I {} cat /proc/{}/environ | tr '\0' '\n' | grep "^DISPLAY="
```

If it shows `DISPLAY=:0` or `DISPLAY=:1` instead of your VNC display:

```bash
# Kill the wrong instance
pkill -9 ZSTray

# Start with correct display
DISPLAY=:5 /opt/zscaler/bin/ZSTray &
```

#### ZSTray keeps restarting on wrong display

Verify the systemd service is masked:

```bash
systemctl --user status ZSTray.service
# Should show "Loaded: masked"
```

If not masked:

```bash
systemctl --user mask ZSTray.service
```

#### Black screen or "connection refused" after VNC restart

XFCE session failed to start. Check the VNC log:

```bash
tail -100 ~/.vnc/$(hostname):5.log
```

Common issues and solutions:

**1. XFCE components using wrong display**

Look for errors like:
```
xfce4-panel-Message: Unable to open display from environment variable DISPLAY='wayland-0'
(xfwm4:12345): Gtk-WARNING **: cannot open display: wayland-0
```

This means autostart apps are inheriting the wrong DISPLAY from your main
desktop session. Fix by:
- Ensuring `export DISPLAY=:5` is at the top of `~/.vnc/xstartup`
- Unsetting `XDG_SESSION_ID` and `XDG_RUNTIME_DIR` in xstartup
- Using `startxfce4` instead of launching components individually

**2. Session manager errors**

Look for errors like:
```
xfce4-panel: Failed to connect to session manager: SESSION_MANAGER environment variable not defined
Segmentation fault (core dumped)
```

This happens when launching XFCE components individually. Fix by using
`exec startxfce4` in your xstartup instead of starting `xfwm4`, `xfce4-panel`,
etc. separately.

**3. VNC server listening only on localhost**

Check the log for:
```
vncext: Listening for VNC connections on local interface(s), port 5905
```

If it says "local interface(s)" instead of "all interface(s)", create
`~/.vnc/config`:

```bash
cat > ~/.vnc/config << 'EOF'
# Listen on all interfaces, not just localhost
localhost=no
alwaysshared=yes
EOF
```

Then restart: `vncserver -kill :5 && vncserver :5`

**4. Other environmental issues**

- WAYLAND_DISPLAY not unset in xstartup
- Missing dbus-x11 package: `sudo apt install dbus-x11`
- ZSTray or other apps crashing during startup (disable via autostart overrides)

#### D-Bus errors in logs

Install dbus-x11 if missing:

```bash
sudo apt install dbus-x11
```

### Why XFCE4 Instead of IceWM?

ZSTray (Qt6) and Firefox (modern GTK) have compatibility issues with IceWM
in VNC sessions:

- **IceWM**: Lightweight but limited system tray support; Qt6 apps fail to detect tray
- **XFCE4**: Full desktop environment with proper Qt/GTK support and session management

Chromium and xclock work fine with IceWM because they use older/simpler GUI
toolkits. Modern Qt6 and GTK4 applications require a more complete desktop
environment.

If you don't need Zscaler, IceWM is perfectly fine and much lighter weight.



---

## Browser Choice

### Use Google Chrome, Not Firefox

For ZScaler-protected environments, use Google Chrome. Firefox has a known
issue where it bypasses the system DNS resolver (`systemd-resolved`) and
contacts public DNS servers directly, returning real public IPs instead of
the ZScaler-assigned private IPs. This causes ZPA-routed hostnames to
resolve to their public addresses, bypassing the `zcctun0` tunnel entirely,
and resulting in 403 errors or connection failures on protected resources.

Chrome uses the system resolver correctly and routes tunnel traffic as
expected.

NOTE: Firefox's behavior is arguably a security feature -- a compromised
system resolver could redirect DNS to intercept traffic. However, Firefox
does this silently with no warning, making it very difficult to diagnose.
The common explanation is DNS-over-HTTPS (DoH), but setting
`network.trr.mode=0` in `about:config` (which disables DoH) did not fix
it. The system resolver (`dig`, `nslookup`) correctly returned the ZScaler
private IP, but Firefox's internal DNS cache showed public IPs matching
`dig @8.8.8.8`. The exact mechanism is unclear; the fix is to use Chrome.

### Install Google Chrome (non-snap)

Ubuntu's default Chromium package is a snap wrapper and has the same
sandboxing issues as the Firefox snap (no access to system cert store).
Install Google Chrome as a native deb instead:

```bash
curl -4 -Lo /tmp/chrome.deb https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb
sudo apt install -y /tmp/chrome.deb
```

Launch from terminal:

```bash
google-chrome &
```

