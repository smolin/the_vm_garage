#!/usr/bin/env bash
# provision/ai_tools.sh -- installs AI coding assistants: Claude Code and
# OpenCode.  Both are global npm packages installed as kilroy.
#
# Assumes provision/base.sh has already run (Node.js is present).
# Runs as root.  Packages install to /usr/lib/node_modules (the npm global prefix).
#
# See: provision/base.sh, provision/devops-tools.sh, vms/*.yml

set -euo pipefail

# ------------------------------------------------------------------
# Claude Code  (global npm install, as kilroy)
# ------------------------------------------------------------------
echo "INFO: [ai_tools] installing Claude Code ..."
npm install -g @anthropic-ai/claude-code

# ------------------------------------------------------------------
# OpenCode  (global npm install, as kilroy)
# ------------------------------------------------------------------
echo "INFO: [ai_tools] installing OpenCode ..."
npm install -g opencode-ai

echo "INFO: [ai_tools] done."
