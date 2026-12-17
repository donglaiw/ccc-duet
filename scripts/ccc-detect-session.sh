#!/usr/bin/env bash
set -euo pipefail

detect_agent_cli() {
  local is_claude=0
  local is_codex=0
  local is_agy=0
  local count=0

  if [ "${CLAUDECODE:-}" = "1" ] || [ -n "${CLAUDE_CODE_SESSION_ID:-}" ]; then
    is_claude=1
  fi

  if [ "${CODEX_CI:-}" = "1" ]; then
    is_codex=1
  fi

  if [ "${ANTIGRAVITY_AGENT:-}" = "1" ] || [ -n "${ANTIGRAVITY_CONVERSATION_ID:-}" ]; then
    is_agy=1
  fi

  count=$((is_claude + is_codex + is_agy))
  if [ "$count" -ne 1 ]; then
    echo "unknown"
  elif [ "$is_claude" -eq 1 ]; then
    echo "claude"
  elif [ "$is_codex" -eq 1 ]; then
    echo "codex"
  else
    echo "agy"
  fi
}

detect_agent_cli
