#!/usr/bin/env bash
set -euo pipefail

CALLER_CWD="$(pwd -P)"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

if [[ -f .env ]]; then
  set -a
  source .env
  set +a
fi

: "${VLLM_BASE_URL:=http://127.0.0.1:18003/v1}"
: "${RUN_AUTO_START_VLLM:=1}"
: "${RUN_VLLM_WAIT_SECS:=600}"

NEMOTRON_DIR="/home/lucas/LLM/dgxspark-vllm-nemotron"
NEMOTRON_TOOLCALL_SCRIPT="$NEMOTRON_DIR/start_nemotron_nvfp4.sh"
NEMOTRON_LEGACY_SCRIPT="$NEMOTRON_DIR/run_nemotron_final.sh"
VLLM_PORT="$(printf '%s' "$VLLM_BASE_URL" | sed -nE 's#^https?://[^:/]+:([0-9]+)(/.*)?$#\1#p')"
if [[ -z "$VLLM_PORT" ]]; then
  VLLM_PORT=18003
fi

# Prefer the maintained toolcall starter; keep legacy fallback for older setups.
if [[ -z "${VLLM_START_CMD:-}" ]]; then
  if [[ -x "$NEMOTRON_TOOLCALL_SCRIPT" ]]; then
    VLLM_START_CMD="cd $NEMOTRON_DIR && PORT=$VLLM_PORT ./start_nemotron_nvfp4.sh start-toolcall"
  elif [[ -x "$NEMOTRON_LEGACY_SCRIPT" ]]; then
    VLLM_START_CMD="$NEMOTRON_LEGACY_SCRIPT"
  else
    VLLM_START_CMD="cd $NEMOTRON_DIR && PORT=$VLLM_PORT ./start_nemotron_nvfp4.sh start-toolcall"
  fi
fi

VLLM_MODELS_URL="${VLLM_BASE_URL%/}/models"

check_models() {
  curl -fsS "$1" >/tmp/run_vllm_models.json 2>/dev/null
}

if ! check_models "$VLLM_MODELS_URL"; then
  for FALLBACK_BASE in "http://127.0.0.1:18003/v1" "http://127.0.0.1:5000/v1"; do
    [[ "$FALLBACK_BASE" == "$VLLM_BASE_URL" ]] && continue
    FALLBACK_MODELS_URL="${FALLBACK_BASE%/}/models"
    if check_models "$FALLBACK_MODELS_URL"; then
      echo "检测到可用 vLLM，切换为: $FALLBACK_BASE"
      VLLM_BASE_URL="$FALLBACK_BASE"
      VLLM_MODELS_URL="$FALLBACK_MODELS_URL"
      break
    fi
  done
fi

if ! check_models "$VLLM_MODELS_URL"; then
  if [[ "$RUN_AUTO_START_VLLM" == "1" ]]; then
    echo "vLLM 不可达: $VLLM_MODELS_URL"
    echo "尝试自动启动 vLLM: $VLLM_START_CMD"
    set +e
    START_OUTPUT="$(bash -lc "$VLLM_START_CMD" 2>&1)"
    START_RC=$?
    set -e
    if (( START_RC != 0 )); then
      if [[ -n "$START_OUTPUT" ]]; then
        echo "$START_OUTPUT"
      fi
      echo "vLLM 启动命令返回非零（可能已在运行），继续等待就绪..."
    fi

    DEADLINE=$((SECONDS + RUN_VLLM_WAIT_SECS))
    until check_models "$VLLM_MODELS_URL"; do
      if (( SECONDS >= DEADLINE )); then
        echo "等待 vLLM 超时（${RUN_VLLM_WAIT_SECS}s）: $VLLM_MODELS_URL"
        echo "请检查 vLLM 日志后重试。"
        exit 1
      fi
      sleep 5
    done
    echo "vLLM 已就绪: $VLLM_MODELS_URL"
  else
    echo "vLLM 不可达且 RUN_AUTO_START_VLLM=0: $VLLM_MODELS_URL"
    exit 1
  fi
fi

# 1) Restart bridge by default to ensure latest .env is applied.
if [[ "${RUN_FORCE_RESTART_BRIDGE:-1}" == "1" ]]; then
  ./stop.sh >/dev/null 2>&1 || true
fi

# 2) Ensure bridge is up.
./start.sh

# 3) Optional healthcheck (default on).
if [[ "${RUN_HEALTHCHECK:-1}" == "1" ]]; then
  ./healthcheck.sh
fi

export CLAUDE_LAUNCH_CWD="${CLAUDE_LAUNCH_CWD:-$CALLER_CWD}"
cd "$SCRIPT_DIR"
exec ./claude-local-wrapper.sh "$@"
