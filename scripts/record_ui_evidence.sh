#!/usr/bin/env bash
# Start, stop, or check macOS UI verification recordings in .agent-runs/.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ACTION="${1:-}"
RUN_NAME="${2:-ui-evidence}"
CLIP_NAME="${3:-ui}"
RUN_DIR="$ROOT/.agent-runs/$RUN_NAME"
PID_FILE="$RUN_DIR/record.pid"
OUT_FILE="$RUN_DIR/${CLIP_NAME}.mov"

usage() {
  cat <<'EOF'
usage:
  bash scripts/record_ui_evidence.sh --check
  bash scripts/record_ui_evidence.sh start <run> [clip]
  bash scripts/record_ui_evidence.sh stop <run> [clip]
EOF
}

have_video_flag() {
  local usage
  usage="$(screencapture -h 2>&1 || true)"
  printf '%s\n' "$usage" | grep -q -- '-v'
}

check_recording() {
  local tmp status
  echo "checking screencapture on $(uname -s)"
  if ! command -v screencapture >/dev/null 2>&1; then
    echo "screencapture not found"
    return 1
  fi
  if ! have_video_flag; then
    echo "screencapture is present but -v is not advertised"
    return 1
  fi
  echo "screencapture -v is advertised"
  tmp="$(mktemp -t larkfm-screencapture).mov"
  set +e
  screencapture -v -V 2 -x "$tmp"
  status=$?
  set -e
  if [ "$status" -eq 0 ] && [ -s "$tmp" ]; then
    echo "screencapture -v produced $(wc -c < "$tmp") bytes"
    rm -f "$tmp"
    return 0
  fi
  echo "screencapture -v failed: exit $status"
  if [ -f "$tmp" ]; then
    echo "output size: $(wc -c < "$tmp") bytes"
    rm -f "$tmp"
  fi
  return 1
}

start_recording() {
  mkdir -p "$RUN_DIR"
  if [ -f "$PID_FILE" ] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null; then
    echo "recording already running for $RUN_NAME"
    return 1
  fi
  rm -f "$OUT_FILE"
  screencapture -v -x "$OUT_FILE" >/dev/null 2>&1 &
  echo $! > "$PID_FILE"
  echo "recording started: $OUT_FILE"
}

stop_recording() {
  if [ ! -f "$PID_FILE" ]; then
    echo "no recording pid for $RUN_NAME"
    return 1
  fi
  local pid
  pid="$(cat "$PID_FILE")"
  if kill -0 "$pid" 2>/dev/null; then
    kill -INT "$pid" 2>/dev/null || true
    local i=0
    while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 25 ]; do
      i=$((i + 1))
      sleep 0.2
    done
    if kill -0 "$pid" 2>/dev/null; then
      kill -TERM "$pid" 2>/dev/null || true
    fi
  fi
  rm -f "$PID_FILE"
  if [ -s "$OUT_FILE" ]; then
    echo "recording saved: $OUT_FILE"
    return 0
  fi
  echo "recording file missing or empty: $OUT_FILE"
  return 1
}

case "$ACTION" in
  --check)
    check_recording
    ;;
  start)
    start_recording
    ;;
  stop)
    stop_recording
    ;;
  *)
    usage
    exit 2
    ;;
esac
