#!/usr/bin/env bash
set -euo pipefail

# Non-interactive wrapper around `agy` using stream-json so large CCC prompts
# travel over stdin without hitting argv length limits.

AGY_BIN="${CCC_AGY_BIN:-agy}"
READ_ONLY=0
OUTPUT_FILE=""
EXTRA_ARGS=()

usage() {
  cat <<'USAGE' >&2
Usage: ccc-agy-exec.sh [--read-only] [--output-last-message FILE] [-- <agy args...>]

Reads a UTF-8 prompt from stdin, runs `agy --input-format stream-json
--output-format stream-json --disable-slash-commands`, and writes the final
response text to stdout or --output-last-message FILE.

  --read-only                  deny file, command, URL, and MCP tools via --settings
  --output-last-message FILE   write final response text atomically to FILE
  --                           forward remaining arguments to agy (e.g. --model, --effort, --sandbox)
USAGE
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --read-only)
      READ_ONLY=1
      shift
      ;;
    --output-last-message)
      [ "$#" -ge 2 ] || { echo "ccc-agy-exec: --output-last-message requires a file" >&2; exit 2; }
      OUTPUT_FILE="$2"
      shift 2
      ;;
    --)
      shift
      EXTRA_ARGS=("$@")
      break
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "ccc-agy-exec: unknown argument: $1" >&2
      usage
      exit 2
      ;;
  esac
done

command -v "$AGY_BIN" >/dev/null || {
  echo "ccc-agy-exec: $AGY_BIN not found on PATH" >&2
  exit 127
}

CMD=("$AGY_BIN" --input-format stream-json --output-format stream-json --disable-slash-commands)
if [ "$READ_ONLY" -eq 1 ]; then
  DENY_SETTINGS='{"permissions":{"deny":["read_file(*)","write_file(*)","command(*)","read_url(*)","execute_url(*)","mcp(*)"]}}'
  CMD+=(--settings "$DENY_SETTINGS")
fi
if [ "${#EXTRA_ARGS[@]}" -gt 0 ]; then
  CMD+=("${EXTRA_ARGS[@]}")
fi

python3 -c '
import json
import os
import subprocess
import sys
import tempfile

output_file = sys.argv[1]
cmd = sys.argv[2:]
prompt = sys.stdin.read()
if not prompt:
    sys.stderr.write("ccc-agy-exec: empty prompt on stdin\n")
    sys.exit(2)
payload = json.dumps({"event": "user", "message": {"content": prompt}}, ensure_ascii=False) + "\n"

proc = subprocess.Popen(
    cmd,
    stdin=subprocess.PIPE,
    stdout=subprocess.PIPE,
    text=True,
    encoding="utf-8",
)
assert proc.stdin is not None and proc.stdout is not None
proc.stdin.write(payload)
proc.stdin.close()

response = None
status = None
error_msg = None
for raw in proc.stdout:
    line = raw.strip()
    if not line:
        continue
    try:
        ev = json.loads(line)
    except json.JSONDecodeError:
        continue
    if ev.get("event") == "result" and isinstance(ev.get("result"), dict):
        res = ev["result"]
        status = res.get("status")
        response = res.get("response", "")
        error_msg = res.get("error")

rc = proc.wait()
if rc != 0:
    sys.stderr.write(f"ccc-agy-exec: agy exited with code {rc}\n")
    sys.exit(rc)
if status != "SUCCESS" or response is None:
    detail = error_msg or f"status={status!r}"
    sys.stderr.write(f"ccc-agy-exec: agy failed ({detail})\n")
    sys.exit(1)

if output_file:
    parent = os.path.dirname(os.path.abspath(output_file)) or "."
    fd, tmp_path = tempfile.mkstemp(prefix=".ccc-agy.", dir=parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(response)
        os.replace(tmp_path, output_file)
    except Exception:
        if os.path.exists(tmp_path):
            os.unlink(tmp_path)
        raise
else:
    sys.stdout.write(response)
' "$OUTPUT_FILE" "${CMD[@]}"
