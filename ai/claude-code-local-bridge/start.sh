#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

if [[ -f .env ]]; then
  set -a
  source .env
  set +a
fi

: "${BRIDGE_HOST:=127.0.0.1}"
: "${BRIDGE_PORT:=8008}"

mkdir -p runtime logs
PID_FILE="runtime/bridge.pid"
LOG_FILE="runtime/bridge.log"

if [[ -f "$PID_FILE" ]]; then
  OLD_PID="$(cat "$PID_FILE" || true)"
  if [[ -n "$OLD_PID" ]] && kill -0 "$OLD_PID" 2>/dev/null; then
    echo "Bridge 已在运行: PID=$OLD_PID"
    exit 0
  fi
fi

source .venv/bin/activate
nohup uvicorn bridge_server:app --host "$BRIDGE_HOST" --port "$BRIDGE_PORT" >> "$LOG_FILE" 2>&1 &
NEW_PID=$!
echo "$NEW_PID" > "$PID_FILE"

sleep 1
if kill -0 "$NEW_PID" 2>/dev/null; then
  echo "Bridge 启动成功: PID=$NEW_PID"
  echo "监听地址: http://${BRIDGE_HOST}:${BRIDGE_PORT}"
  echo "日志文件: $LOG_FILE"
else
  echo "Bridge 启动失败，请查看: $LOG_FILE"
  exit 1
fi
