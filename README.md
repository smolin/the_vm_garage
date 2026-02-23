# the_vm_garage

QEMU-based VM sandbox with composition-based provisioning.  One pristine
base image; every VM is a thin overlay on top of it.  What gets installed
in each VM is determined by running a sequence of provisioning modules via
SSH.  Adding or changing a VM is a YAML file and a reprovision -- no
rebuild chain, no ordering constraints between VMs.

See REWRITE.md for the full design rationale.


## Prerequisites

All of these must be on PATH before you start.

- [task](https://taskfile.dev) -- task runner (3.x)
- [yq](https://github.com/mikefarah/yq) -- YAML processor (v4)
- [QEMU](https://www.qemu.org) -- qemu-system-aarch64 or qemu-system-x86_64
- mkisofs or genisoimage -- for building the cloud-init ISO
- ssh, scp -- for provisioning into the guest
- qemu-img -- ships with QEMU


## Layout

```
the_vm_garage/
├── Taskfile.yml            # all tasks; see "Daily use" below
├── wait-for-ssh.sh         # SSH readiness poller, called by Taskfile
├── .gitignore
├── base/
│   ├── cloud-init/
│   │   ├── meta-data       # cloud-init instance identity
│   │   └── user-data       # user, SSH key, DNS, .curlrc setup
│   ├── create-image.sh     # downloads Debian, builds base image + ISO
│   ├── launch.sh           # generic QEMU launcher (env-var driven)
│   └── launch-bg.sh        # nohup wrapper around launch.sh
├── provision/
│   ├── base.sh             # core CLI tools (curl, git, kubectl, yq, ...), Homebrew
│   ├── devops-tools.sh     # kubectl, AWS CLI, AWS Session Manager, Azure CLI
│   ├── desktop.sh          # X11, fvwm, TigerVNC, Chromium
│   └── zscaler.sh          # Zscaler CC prerequisites, openvpn, openconnect
├── vms/
│   ├── vanilla.yml         # base only -- good for smoke testing
│   ├── xfvwm.yml           # base + devops-tools + desktop (VNC)
│   └── zscaler-xfvwm.yml   # the full stack
└── images/                 # .gitignored; holds base and overlay qcow2 files
```


## First-time setup

Run this once.  Downloads the Debian 12 cloud image (~600 MB for arm64),
resizes it, and generates the cloud-init ISO.

```bash
task create-base
```

That produces `images/base-vm.qcow2` and `base/cloud-init.iso`.  Everything
else builds on top of those two files. Note that cloud-init is a misnomer,
it's used for init of local VM instances too.



## Daily use

All per-VM tasks take the VM short name after `--`.  The short name is the
filename in `vms/` without the `.yml`.

```bash
# Clean startup in one shot:
task quick-start -- vanilla

# Or step by step:
task create    -- vanilla      # overlay on base (generates unique password)
task start     -- vanilla      # boot in background
task wait      -- vanilla      # poll until SSH is up
task provision -- vanilla      # run the module sequence
```

### Security: Unique per-VM passwords

Each VM is created with a unique 16-character alphanumeric password.  The
password is displayed once during `task create` and must be saved by the user.
It is not stored anywhere in the repository.

To retrieve the password for an existing VM:

```bash
task get-password -- vanilla
```

This extracts the password from the VM's cloud-init ISO.  The password is used
for SSH, sudo, and VNC authentication.

```bash
# Connect:
task ssh       -- vanilla      # interactive shell (use VM password)
task ssh-x     -- vanilla      # shell with X11 forwarding
task vnc       -- xfvwm        # launch VNC Viewer (displays password)

# Inspect:
task status-all                # all VMs, running or stopped
task logs      -- vanilla      # tail console output
```

In day-to-day use, `task kill` followed by `task start` should
preserve your guest changes. `task clean` will start fresh.

```bash
# Tear down:
task kill      -- vanilla      # graceful stop
task clean     -- vanilla      # delete overlay + logs
task kill-all                  # stop everything
task clean-all                 # delete all overlays + logs
```

`provision` runs every module unconditionally each time.  There is no
hash-based skip in this build.  Reprovisioning is the intended way to
push a change to a single module -- it re-runs the whole list but the
package installs are fast on a warm cache.



## VM manifests

Each file in `vms/` is the complete definition of a VM.  Example:

```yaml
# vms/xfvwm.yml
name: xfvwm-vm          # QEMU window title and image filename stem
ssh_port: 2224           # host-side SSH port
vnc_port: 5901           # host-side VNC port (omit if no VNC)
memory: 8G
cpus: 4
modules:                 # provisioning modules, run in order
  - base
  - devops-tools
  - desktop
```

To add a new VM: copy an existing manifest, change the name, ports, and
module list.  No new shell scripts or Taskfile changes needed.

Rules:
- `name` must be unique across all manifests.
- `ssh_port` must be unique across all manifests.
- `vnc_port` must be unique if present; omit the key entirely for headless VMs.
- `base` must be the first module in the list.


## Provisioning modules

Each file in `provision/` is a standalone bash script.  They run as root
on the guest via `sudo`.  They do not source or call each other.  The only
ordering constraint is that `base` runs first (the others assume curl, gpg,
and unzip are present).

| Module          | Installs                                                      |
|-----------------|---------------------------------------------------------------|
| base            | git, curl, jq, yq, ripgrep, fd, bat, tmux, Homebrew, ...     |
| devops-tools    | kubectl, AWS CLI v2, AWS Session Manager plugin, Azure CLI   |
| desktop         | X11, fvwm, TigerVNC, Chromium; starts vncserver on boot       |
| zscaler         | Zscaler CC prereqs, openvpn, openconnect (see Known Issues)  |

Each module defines `CURL="curl -4"` at the top and uses `$CURL` for all
downloads.  QEMU user networking does not forward IPv6; the `-4` flag
forces IPv4.  New VMs also get `/root/.curlrc` and `/home/kilroy/.curlrc`
via cloud-init for interactive use.



## xfvwm usage

Remember, in X, select copies to the buffer like command-c on MacOS; paste
is middle-mouse.



## Zscaler usage

The zscaler module installs Zscaler Client Connector v3.7.2.45 from an RPM
bundle hosted on CloudFront, converting it to .deb via alien.  The service
(`zsaservice`) starts automatically and runs in the background.

To connect to Zscaler, launch the GUI tray application via VNC:

```bash
task vnc -- zscaler-xfvwm
# Then from within the VM desktop:
/opt/zscaler/bin/ZSTray.Rpm.Fedora &
```

Select zscalertwo

Authenticate through the tray application.  Once connected, verify your
IP has changed:

```bash
curl icanhazip.com
```

The CLI tool `zscaler-config` (requires root) is for configuration only,
not connection.  To set your organization's cloud name before first launch:

```bash
sudo zscaler-config -c your-cloud-name
```

## Known issues

**DNS on the guest.**  QEMU's built-in resolver (10.0.2.3) does not
reliably resolve all domains.  Cloud-init disables systemd-resolved and
writes a static `/etc/resolv.conf` pointing at 1.1.1.1 and 8.8.8.8.
If you are reprovisioning an existing VM that predates this fix, run
manually on the guest:

```bash
sudo systemctl stop --now systemd-resolved
sudo systemctl disable systemd-resolved
echo -e "nameserver 1.1.1.1\nnameserver 8.8.8.8" | sudo tee /etc/resolv.conf
```

**UEFI firmware paths are macOS/Homebrew-specific.**  `base/launch.sh`
references `/opt/homebrew/share/qemu/edk2-*`.  If you are running on
Linux, update those paths to match your QEMU installation.

**Zscaler on ARM64 Macs (TCG emulation).**  The `zscaler-xfvwm` VM is
configured with `arch: amd64` because Zscaler Client Connector only ships
as x86_64 binaries.  On ARM64 hosts (Apple Silicon Macs), QEMU falls back
to TCG software emulation instead of native hypervisor acceleration.

TCG emulation is 10-100x slower than native virtualization.  Under this
extreme slowness, the Linux kernel experiences severe RCU stalls, system
hangs, and may kill processes due to apparent lack of progress.  Zscaler
fails to connect and the VM becomes unresponsive within hours.

Workarounds attempted but insufficient:
- Disabled AppArmor profiles for Zscaler binaries
- Disabled systemd-journald watchdog
- Increased systemd service timeouts to 10 minutes
- Attempted to increase kernel RCU stall timeout (not available in Debian cloud kernel)

The fundamental issue is that TCG is too slow for production use with
complex software like Zscaler.  Alternatives:
- Run Zscaler on native x86_64 hardware
- Use a cloud x86_64 VM (AWS/Azure/GCP) for Zscaler connectivity
- Request an ARM64 build from Zscaler (not currently available)
- Use the other VMs (xfvwm, devops-console) which run natively on ARM64

See: provision/tcg-tuning.sh, provision/zscaler.sh

**AWS VDI Solution**: A complete implementation is available in `aws-vdi/` that
runs provision modules on native EC2 hardware (x86_64 or arm64).  Supports any
module combination with configurable Terraform variables.  Designed for
ephemeral, cost-optimized usage (~$5/month for typical use).  See
`aws-vdi/README.md` and `README_vdi_option.md` for details.


## Next steps

- Smoke-test xfvwm (desktop + VNC) on ARM64 hosts to verify native
  performance without Zscaler overhead.

- Investigate alternative architectures for Zscaler:
  - Native x86_64 hardware
  - Cloud x86_64 VM providers
  - Contact Zscaler regarding ARM64 Linux builds

- Add hash-based skip logic to the provision task.  The design is in
  REWRITE.md section 3.  Each module writes a marker containing its
  SHA-256; the harness compares before running.  This was intentionally
  left out of the first pass for simplicity.

- Make the UEFI firmware paths in `base/launch.sh` auto-detect rather
  than hardcode.  Walk common locations (Homebrew, /usr/share/qemu, etc.)
  or accept a QEMU_FIRMWARE env var.

- Consider adding a `reprovision` convenience alias in the Taskfile
  (kill + start + wait + provision) for the "I changed a module, push it"
  workflow.

- Add a `reprovision` convenience alias in the Taskfile (kill + start +
  wait + provision) for the "I changed a module, push it" workflow.
  
- Consider adding a `show-password` alias that doesn't require typing
  `get-password`.
