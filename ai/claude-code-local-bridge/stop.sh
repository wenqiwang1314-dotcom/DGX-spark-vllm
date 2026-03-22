#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

PID_FILE="runtime/bridge.pid"

if [[ ! -f "$PID_FILE" ]]; then
  echo "未找到 PID 文件，Bridge 可能未运行"
  exit 0
fi

PID="$(cat "$PID_FILE" || true)"
if [[ -z "$PID" ]]; then
  echo "PID 文件为空，删除并退出"
  rm -f "$PID_FILE"
  exit 0
fi

if kill -0 "$PID" 2>/dev/null; then
  kill "$PID"
  sleep 1
  if kill -0 "$PID" 2>/dev/null; then
    echo "进程仍在运行，发送 SIGKILL"
    kill -9 "$PID"
  fi
  echo "Bridge 已停止: PID=$PID"
else
  echo "进程不存在: PID=$PID"
fi

rm -f "$PID_FILE"
