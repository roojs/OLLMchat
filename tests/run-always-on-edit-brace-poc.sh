#!/usr/bin/env bash
# Probe always-on edit tags with ollmchat-cli (no write tool).
# With OLLMCHAT_POC_OUT set: stream to terminal and capture (line-buffered; see stdbuf).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CLI_DEFAULT="$ROOT/build/ollmapp/ollmchat-cli"
CLI="${OLLMCHAT_CLI:-$CLI_DEFAULT}"
SYSTEM="${OLLMCHAT_SYSTEM_FILE:-$ROOT/tests/data/always-on-edit-brace-poc/system.md}"
USER="${OLLMCHAT_USER_FILE:-$ROOT/tests/data/always-on-edit-brace-poc/user.md}"
MODEL="${OLLMCHAT_MODEL:-ornith-1.5:35b}"
OUT="${OLLMCHAT_POC_OUT:-}"

if [[ ! -x "$CLI" ]]; then
	echo "Missing executable: $CLI" >&2
	echo "Build with: ninja -C build ollmapp/ollmchat-cli" >&2
	echo "(build/ollmchat-cli is only a wrapper; the binary lives under build/ollmapp/.)" >&2
	exit 1
fi

if [[ ! -f "$SYSTEM" ]]; then
	echo "Missing system file: $SYSTEM" >&2
	exit 1
fi
if [[ ! -f "$USER" ]]; then
	echo "Missing user file: $USER" >&2
	exit 1
fi

ARGS=(--system-file="$SYSTEM" --user-file="$USER" -m "$MODEL")
if [[ -n "${OLLMCHAT_DEBUG:-}" ]]; then
	ARGS=(-d "${ARGS[@]}")
fi

if [[ -n "$OUT" ]]; then
	# Pipe to tee makes stdout block-buffered; stdbuf restores live --- Assistant --- chunks.
	if command -v stdbuf >/dev/null 2>&1; then
		stdbuf -oL -eL "$CLI" "${ARGS[@]}" 2>&1 | tee "$OUT"
	else
		"$CLI" "${ARGS[@]}" 2>&1 | tee "$OUT"
	fi
else
	"$CLI" "${ARGS[@]}"
fi