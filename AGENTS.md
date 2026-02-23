# AGENTS.md -- conventions and commands for the_vm_garage
#
# This file is the single source of truth for how code in this repo is
# structured, styled, and run.  Read it before touching anything.
# See: README.md for user-facing docs, REWRITE.md for design rationale.

---

## Commands

The task runner is `task` (https://taskfile.dev).  There is no Makefile.
There are no tests and no linter -- the repo is shell scripts and YAML only.

```bash
# Full lifecycle for a VM (the one command you need most often):
task quick-start -- xfvwm          # create overlay + start + wait + provision

# Individual steps:
task create    -- xfvwm            # qcow2 overlay on base
task start     -- xfvwm            # boot in background
task wait      -- xfvwm            # poll until SSH is up
task provision -- xfvwm            # run every module in the manifest

# Connect:
task ssh       -- xfvwm            # shell
task ssh-x     -- xfvwm            # shell with X11 forwarding
task vnc       -- xfvwm            # launch VNC Viewer

# Inspect and tear down:
task status-all                    # all VMs at once
task logs      -- xfvwm            # tail console log
task kill      -- xfvwm            # stop one VM
task clean     -- xfvwm            # delete overlay + logs
task kill-all                      # stop everything
task clean-all                     # delete all overlays + logs

# Base image (run once, before anything else):
task create-base                   # download Debian 12, build base-vm.qcow2
```

---

## Shell script conventions

### Header block (every script)

Shebang is always the portable env form.  Immediately after it: a comment
block.  First line is `# path/to/script.sh -- one-line purpose.`  The
double-dash separates filename from description.  Last line of the block is
always a `# See:` line pointing at related files.  No `---` bars.

```bash
#!/usr/bin/env bash
# provision/desktop.sh -- installs X11, fvwm, TigerVNC, Chromium ...
#
# Runs as root.  Assumes base.sh has already run.
#
# See: provision/base.sh, vms/xfvwm.yml, vms/zscaler-xfvwm.yml
```

### Strict mode -- no exceptions

Every script opens with exactly this after the header block:

```bash
set -euo pipefail
```

Never weaken to `set -e`.  Never add `set -x` for debugging in committed code.

### Section delimiters

Logical sections inside a script use a three-line comment block.  The dash
line is exactly 66 dashes.

```bash
# ------------------------------------------------------------------
# Section Title
# ------------------------------------------------------------------
```

### Log messages

All output is stdout (no `>&2`).  Prefix format is strict:

- `INFO: [module] ...`   -- normal progress.  Always at start and end of work.
- `WARNING: [module] ...` -- non-fatal; explain why and what to do.
- `ERROR: ...`            -- fatal; always followed immediately by `exit 1`.

The bracketed tag is the provision module name.  Scripts in `base/` omit the
tag and use bare `INFO:` / `ERROR:`.

### The CURL pattern

QEMU user networking does not forward IPv6.  Any script that downloads files
declares this near the top, with the comment explaining why:

```bash
# QEMU user networking does not forward IPv6; force IPv4 on all curl calls.
CURL="curl -4"
```

Use `$CURL` for every download.  Scripts that do no downloading omit it
entirely.

### Variables

All variables are UPPER_CASE.  No exceptions.  Double-quote every expansion.

Required env vars use the colon-question-mark idiom:

```bash
: "${VM_NAME:?VM_NAME is required}"
```

Optional vars with defaults:

```bash
MEMORY="${MEMORY:-8G}"
```

Scripts in subdirectories that need the repo root use this exact two-liner:

```bash
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
```

### Architecture detection

Used identically across the codebase.  Always list both Linux and macOS
names.  Always error on unknown arch.

```bash
ARCH="$(uname -m)"
case "$ARCH" in
    aarch64|arm64) TARGET_ARCH="arm64" ;;
    x86_64|amd64)  TARGET_ARCH="amd64" ;;
    *)             echo "ERROR: unsupported arch ${ARCH}"; exit 1 ;;
esac
```

### Heredocs

Use `<<'EOF'` (single-quoted) when the body must NOT be interpolated.  Use
`<<EOF` (unquoted) when variable expansion is needed.

### Tool discovery

Use `command -v`, never `which`.  Suppress output: `command -v foo >/dev/null 2>&1`.

### Structure

Scripts are linear and procedural.  No functions are defined anywhere in the
repo.  No shared utility files are sourced.  Each provision module is fully
self-contained.  Do not add functions or source files; keep this pattern.

### TODO markers

Use `# TODO:` (hash, space, TODO, colon) for follow-up items.

---

## Taskfile conventions

Task header comments use the same double-dash pattern as shell scripts, with
a 64-dash line:

```yaml
  # ----------------------------------------------------------------
  # task-name -- description
  # Usage: task task-name -- <arg>
  # ----------------------------------------------------------------
```

The VM name comes in via `CLI_ARGS`:

```yaml
VM: "{{.CLI_ARGS | trim}}"
```

When calling a subtask, pass it explicitly:

```yaml
    - task: create
      vars:
        VM: "{{.VM}}"
```

Preconditions use `sh: test -f ...` with a human-readable `msg:`.  yq
queries are single-quoted.  Optional YAML fields default with `// ""`:
`yq '.vnc_port // ""'`.

---

## VM manifest conventions (vms/*.yml)

- Header comment block with `# See:` references to `base/launch.sh` and
  `provision/`.
- `modules:` list order is the run order.  `base` is always first.
- `vnc_port` is omitted entirely for headless VMs -- do not set it to null
  or empty string.
- Values are unquoted YAML (ports as integers, memory as bare `8G`).
- `name` and `ssh_port` must be unique across all manifests.

---

## Cross-file references

When one file is closely related to another, put a `# See:` comment in each
pointing to the other.  This is the repo's primary navigation aid.

---

## What NOT to do

- Do not define functions in shell scripts.  Keep everything linear.
- Do not redirect errors to stderr.  The repo uses stdout for everything.
- Do not use `which`.  Use `command -v`.
- Do not create per-VM directories.  All VM config lives in `vms/*.yml`.
- Do not duplicate the arch-detection or SCRIPT_DIR/ROOT pattern.  Copy it
  exactly from an existing script.
- Do not add `set -x` to committed code.
- Do not create provision modules that source or call other modules.
