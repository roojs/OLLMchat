#!/usr/bin/env bash
# Phase 5: multi-hunk SEARCH/REPLACE in one <<write>>.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DATA="$ROOT/tests/data/always-on-edit-brace-poc"
mkdir -p "$DATA/runs"

export OLLMCHAT_SYSTEM_FILE="$DATA/system-search-replace.md"
export OLLMCHAT_USER_FILE="$DATA/user-phase-5.md"

if [[ $# -ge 1 && "$1" != -* ]]; then
	export OLLMCHAT_MODEL="$1"
	shift
fi

slug="${OLLMCHAT_MODEL:-ornith-1.5:35b}"
slug="${slug//\//-}"
slug="${slug//:/-}"
export OLLMCHAT_POC_OUT="${OLLMCHAT_POC_OUT:-$DATA/runs/last-run-phase-5-${slug}.txt}"
echo "Phase 5 (multi-hunk) model=${OLLMCHAT_MODEL:-ornith-1.5:35b} capture=${OLLMCHAT_POC_OUT}"

exec "$ROOT/tests/run-always-on-edit-brace-poc.sh" "$@"