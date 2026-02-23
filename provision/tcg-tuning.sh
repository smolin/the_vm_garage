#!/usr/bin/env bash
# provision/tcg-tuning.sh -- tunes kernel and systemd for QEMU TCG emulation.
# TCG is a software CPU emulator (x86_64 on arm64 hosts) and is 10-100x
# slower than native virtualization.  Default timeouts cause services to
# fail under this extreme slowness.
#
# Runs as root.  Assumes provision/base.sh has already run.
#
# See: provision/base.sh, provision/zscaler.sh, vms/zscaler-xfvwm.yml

set -euo pipefail

echo "INFO: [tcg-tuning] configuring kernel for TCG emulation ..."

# ------------------------------------------------------------------
# Kernel RCU stall timeout
# ------------------------------------------------------------------
# The kernel's RCU (Read-Copy-Update) watchdog detects CPU stalls.
# Under TCG, operations are so slow the kernel thinks CPUs are hung.
# Increase the stall timeout from 21s to 300s (5 minutes).
# See: logs showing "rcu_preempt self-detected stall on CPU"
# NOTE: This sysctl is only available if CONFIG_RCU_CPU_STALL_TIMEOUT
# is enabled in the kernel config.  Skip if not available.
if [ -f /proc/sys/kernel/rcu_cpu_stall_timeout ]; then
    echo "INFO: [tcg-tuning] increasing RCU stall timeout to 300s ..."
    echo "kernel.rcu_cpu_stall_timeout = 300" > /etc/sysctl.d/99-tcg-rcu.conf
    sysctl -p /etc/sysctl.d/99-tcg-rcu.conf
else
    echo "INFO: [tcg-tuning] RCU stall timeout not available, skipping ..."
fi

# ------------------------------------------------------------------
# systemd-journald watchdog timeout
# ------------------------------------------------------------------
# systemd-journald has a watchdog that kills it if it doesn't respond
# quickly enough.  Under TCG, fsync() operations are extremely slow,
# causing journald to miss its watchdog deadline.
# Disable the watchdog entirely for journald.
# See: logs showing "systemd-journald.service: Failed with result 'watchdog'"
echo "INFO: [tcg-tuning] disabling systemd-journald watchdog ..."
mkdir -p /etc/systemd/system/systemd-journald.service.d
cat > /etc/systemd/system/systemd-journald.service.d/watchdog.conf <<'EOF'
[Service]
WatchdogSec=0
EOF

# ------------------------------------------------------------------
# Global systemd default timeouts
# ------------------------------------------------------------------
# Increase default start/stop timeouts for all services from 90s to 10m.
# Zscaler and other services may take much longer to start under TCG.
echo "INFO: [tcg-tuning] increasing systemd default timeouts to 10m ..."
mkdir -p /etc/systemd/system.conf.d
cat > /etc/systemd/system.conf.d/tcg-timeouts.conf <<'EOF'
[Manager]
DefaultTimeoutStartSec=10min
DefaultTimeoutStopSec=10min
EOF

# ------------------------------------------------------------------
# Reload systemd configuration
# ------------------------------------------------------------------
echo "INFO: [tcg-tuning] reloading systemd configuration ..."
systemctl daemon-reload

echo "INFO: [tcg-tuning] restarting systemd-journald with new settings ..."
systemctl restart systemd-journald

echo "INFO: [tcg-tuning] done."
