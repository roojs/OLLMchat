#!/usr/bin/env bash
# Phase 1: new file via path + fenced body (system-search-replace.md).
# Model comes from OLLMchat config (same as ollmchat-cli -m); not from local `ollama list`.
#
# Usage:
#   ./tests/run-always-on-edit-phase-1.sh
#   ./tests/run-always-on-edit-phase-1.sh qwen3.5:35b
#   OLLMCHAT_MODEL=other:35b ./tests/run-always-on-edit-phase-1.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DATA="$ROOT/tests/data/always-on-edit-brace-poc"
mkdir -p "$DATA/runs"

export OLLMCHAT_SYSTEM_FILE="$DATA/system-search-replace.md"
export OLLMCHAT_USER_FILE="$DATA/user-phase-1.md"

if [[ $# -ge 1 && "$1" != -* ]]; then
	export OLLMCHAT_MODEL="$1"
	shift
fi

slug="${OLLMCHAT_MODEL:-ornith-1.5:35b}"
slug="${slug//\//-}"
slug="${slug//:/-}"
# Capture unless terminal-only: OLLMCHAT_POC_OUT= …
export OLLMCHAT_POC_OUT="${OLLMCHAT_POC_OUT:-$DATA/runs/last-run-phase-1-${slug}.txt}"
echo "Phase 1 model=${OLLMCHAT_MODEL:-ornith-1.5:35b} capture=${OLLMCHAT_POC_OUT}"

exec "$ROOT/tests/run-always-on-edit-brace-poc.sh" "$@"