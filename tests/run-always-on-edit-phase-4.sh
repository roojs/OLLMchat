#!/usr/bin/env bash
# Phase 4: partial edit — Aider-style SEARCH/REPLACE (not <<remove>>/<<add>>).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DATA="$ROOT/tests/data/always-on-edit-brace-poc"
mkdir -p "$DATA/runs"

export OLLMCHAT_SYSTEM_FILE="$DATA/system-search-replace.md"
export OLLMCHAT_USER_FILE="$DATA/user-phase-4.md"

if [[ $# -ge 1 && "$1" != -* ]]; then
	export OLLMCHAT_MODEL="$1"
	shift
fi

slug="${OLLMCHAT_MODEL:-ornith-1.5:35b}"
slug="${slug//\//-}"
slug="${slug//:/-}"
export OLLMCHAT_POC_OUT="${OLLMCHAT_POC_OUT:-$DATA/runs/last-run-phase-4-${slug}.txt}"
echo "Phase 4 (SEARCH/REPLACE) model=${OLLMCHAT_MODEL:-ornith-1.5:35b} capture=${OLLMCHAT_POC_OUT}"

exec "$ROOT/tests/run-always-on-edit-brace-poc.sh" "$@"