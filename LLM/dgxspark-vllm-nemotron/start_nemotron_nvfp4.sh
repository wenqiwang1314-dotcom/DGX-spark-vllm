#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_DIR="$ROOT/logs"
PID_FILE="$ROOT/nemotron-nvfp4.pid"
LATEST_LOG_LINK="$LOG_DIR/nemotron-latest.log"
PROFILE="${PROFILE:-stable}"

MODEL_ID="${MODEL_ID:-nvidia/NVIDIA-Nemotron-3-Super-120B-A12B-NVFP4}"
SERVED_MODEL_NAME="${SERVED_MODEL_NAME:-nvidia/nemotron-3-super}"
HOST="${HOST:-}"
PORT="${PORT:-}"
LOCAL_BASE_URL="${LOCAL_BASE_URL:-}"

GPU_MEMORY_UTILIZATION="${GPU_MEMORY_UTILIZATION:-}"
MAX_MODEL_LEN="${MAX_MODEL_LEN:-32768}"
MAX_NUM_SEQS="${MAX_NUM_SEQS:-}"
ENFORCE_EAGER="${ENFORCE_EAGER:-}"
ENABLE_AUTO_TOOL_CHOICE="${ENABLE_AUTO_TOOL_CHOICE:-}"
TOOL_CALL_PARSER="${TOOL_CALL_PARSER:-}"
REASONING_PARSER_PLUGIN="${REASONING_PARSER_PLUGIN:-}"
REASONING_PARSER="${REASONING_PARSER:-}"

STARTUP_TIMEOUT_SECONDS="${STARTUP_TIMEOUT_SECONDS:-1800}"
HEALTH_CHECK_INTERVAL_SECONDS="${HEALTH_CHECK_INTERVAL_SECONDS:-5}"

ACTION="${1:-start}"
if [[ "$ACTION" == "start-toolcall" ]]; then
  PROFILE="official_toolcall"
  ACTION="start"
fi

activate_venv() {
  if [[ ! -f "$ROOT/.venv/bin/activate" ]]; then
    echo "ERROR: missing venv activate script: $ROOT/.venv/bin/activate" >&2
    exit 1
  fi
  # shellcheck disable=SC1091
  source "$ROOT/.venv/bin/activate"
}

configure_env() {
  export CUDA_HOME=/usr/local/cuda-13.0
  export PATH="$CUDA_HOME/bin:$PATH"
  export LD_LIBRARY_PATH="$CUDA_HOME/lib64:${LD_LIBRARY_PATH:-}"
  export TRITON_PTXAS_PATH=/usr/local/cuda-13.0/bin/ptxas
  export HF_HUB_DISABLE_TELEMETRY=1
  export VLLM_LOGGING_LEVEL=INFO

  # Stability-first overrides: avoid FlashInfer/TRTLLM NVFP4 MoE path.
  export VLLM_USE_FLASHINFER_MOE_FP4="${VLLM_USE_FLASHINFER_MOE_FP4:-0}"
  export VLLM_NVFP4_GEMM_BACKEND="${VLLM_NVFP4_GEMM_BACKEND:-cutlass}"

  export HF_HOME="${HF_HOME:-$ROOT/hf-cache}"
  export HUGGINGFACE_HUB_CACHE="${HUGGINGFACE_HUB_CACHE:-$HF_HOME/hub}"

  # Prevent inheriting stale debug overrides that can break KV cache init.
  unset VLLM_NUM_GPU_BLOCKS_OVERRIDE || true
}

apply_profile() {
  if [[ "$PROFILE" == "official_toolcall" ]]; then
    HOST="${HOST:-0.0.0.0}"
    PORT="${PORT:-5000}"
    GPU_MEMORY_UTILIZATION="${GPU_MEMORY_UTILIZATION:-0.9}"
    MAX_NUM_SEQS="${MAX_NUM_SEQS:-512}"
    ENFORCE_EAGER="${ENFORCE_EAGER:-0}"
    ENABLE_AUTO_TOOL_CHOICE="${ENABLE_AUTO_TOOL_CHOICE:-1}"
    TOOL_CALL_PARSER="${TOOL_CALL_PARSER:-qwen3_coder}"
    REASONING_PARSER_PLUGIN="${REASONING_PARSER_PLUGIN:-./super_v3_reasoning_parser.py}"
    REASONING_PARSER="${REASONING_PARSER:-super_v3}"
  else
    HOST="${HOST:-0.0.0.0}"
    PORT="${PORT:-18003}"
    GPU_MEMORY_UTILIZATION="${GPU_MEMORY_UTILIZATION:-0.88}"
    MAX_NUM_SEQS="${MAX_NUM_SEQS:-1}"
    ENFORCE_EAGER="${ENFORCE_EAGER:-1}"
    ENABLE_AUTO_TOOL_CHOICE="${ENABLE_AUTO_TOOL_CHOICE:-0}"
    TOOL_CALL_PARSER="${TOOL_CALL_PARSER:-}"
    REASONING_PARSER_PLUGIN="${REASONING_PARSER_PLUGIN:-}"
    REASONING_PARSER="${REASONING_PARSER:-}"
  fi

  if [[ -z "$LOCAL_BASE_URL" ]]; then
    LOCAL_BASE_URL="http://127.0.0.1:${PORT}"
  fi
}

is_running() {
  [[ -f "$PID_FILE" ]] || return 1
  local pid
  pid="$(cat "$PID_FILE")"
  [[ -n "$pid" ]] || return 1
  kill -0 "$pid" 2>/dev/null
}

print_preflight() {
  echo "===== Preflight ====="
  echo "ROOT=$ROOT"
  echo "python=$(command -v python)"
  echo "vllm=$(command -v vllm)"
  echo "TRITON_PTXAS_PATH=$TRITON_PTXAS_PATH"
  if [[ ! -x "$TRITON_PTXAS_PATH" ]]; then
    echo "ERROR: ptxas not executable: $TRITON_PTXAS_PATH" >&2
    exit 1
  fi
  python - <<'PY'
import sys
from importlib.metadata import version, PackageNotFoundError
import torch, triton
print("sys.executable=", sys.executable)
print("sys.version=", sys.version.replace("\n", " "))
print("torch=", torch.__version__, "cuda=", torch.version.cuda)
print("gpu_capability=", torch.cuda.get_device_capability(0) if torch.cuda.is_available() else "N/A")
try:
    vllm_version = version("vllm")
except PackageNotFoundError:
    vllm_version = "unknown"
print("vllm=", vllm_version)
print("triton=", triton.__version__)
PY
  echo "====================="
}

stop_server() {
  if ! is_running; then
    echo "No running process found via $PID_FILE"
    rm -f "$PID_FILE"
    return 0
  fi

  local pid
  pid="$(cat "$PID_FILE")"
  echo "Stopping PID $pid"
  kill "$pid" || true

  for _ in $(seq 1 30); do
    if ! kill -0 "$pid" 2>/dev/null; then
      rm -f "$PID_FILE"
      echo "Stopped."
      return 0
    fi
    sleep 1
  done

  echo "Process did not exit in time, sending SIGKILL"
  kill -9 "$pid" || true
  rm -f "$PID_FILE"
}

wait_for_health() {
  local timeout="$1"
  local start_ts now elapsed
  start_ts="$(date +%s)"

  while true; do
    if curl -fsS "$LOCAL_BASE_URL/health" >/dev/null 2>&1; then
      if curl -fsS "$LOCAL_BASE_URL/v1/models" >/dev/null 2>&1; then
        echo "Health check passed: $LOCAL_BASE_URL"
        return 0
      fi
    fi

    if [[ -f "$PID_FILE" ]] && ! kill -0 "$(cat "$PID_FILE")" 2>/dev/null; then
      echo "ERROR: server process exited during startup" >&2
      return 1
    fi

    now="$(date +%s)"
    elapsed=$((now - start_ts))
    if (( elapsed >= timeout )); then
      echo "ERROR: startup timeout after ${timeout}s" >&2
      return 1
    fi
    sleep "$HEALTH_CHECK_INTERVAL_SECONDS"
  done
}

smoke_test() {
  local resp
  resp="$(curl -sS "$LOCAL_BASE_URL/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    -d "{
      \"model\": \"${SERVED_MODEL_NAME}\",
      \"messages\": [{\"role\":\"user\",\"content\":\"Reply with only OK.\"}],
      \"temperature\": 0,
      \"max_tokens\": 256
    }")"

  echo "$resp" | rg -q '"choices"'
  echo "Smoke test passed."
  echo "$resp"
}

start_server() {
  mkdir -p "$LOG_DIR" "$HUGGINGFACE_HUB_CACHE"
  if is_running; then
    echo "ERROR: server already running with PID $(cat "$PID_FILE")" >&2
    exit 1
  fi

  local ts log_file
  ts="$(date +"%Y%m%d-%H%M%S")"
  log_file="$LOG_DIR/nemotron-$ts.log"
  ln -sfn "$log_file" "$LATEST_LOG_LINK"

  {
    echo "=================================================="
    echo "START TIME: $(date '+%F %T %Z')"
    echo "MODEL_ID: $MODEL_ID"
    echo "PROFILE: $PROFILE"
    echo "SERVED_MODEL_NAME: $SERVED_MODEL_NAME"
    echo "HOST: $HOST"
    echo "PORT: $PORT"
    echo "GPU_MEMORY_UTILIZATION: $GPU_MEMORY_UTILIZATION"
    echo "MAX_MODEL_LEN: $MAX_MODEL_LEN"
    echo "MAX_NUM_SEQS: $MAX_NUM_SEQS"
    echo "ENFORCE_EAGER: $ENFORCE_EAGER"
    echo "ENABLE_AUTO_TOOL_CHOICE: $ENABLE_AUTO_TOOL_CHOICE"
    echo "TOOL_CALL_PARSER: ${TOOL_CALL_PARSER:-<unset>}"
    echo "REASONING_PARSER_PLUGIN: ${REASONING_PARSER_PLUGIN:-<unset>}"
    echo "REASONING_PARSER: ${REASONING_PARSER:-<unset>}"
    echo "TRITON_PTXAS_PATH: $TRITON_PTXAS_PATH"
    echo "VLLM_USE_FLASHINFER_MOE_FP4: $VLLM_USE_FLASHINFER_MOE_FP4"
    echo "VLLM_NVFP4_GEMM_BACKEND: $VLLM_NVFP4_GEMM_BACKEND"
    echo "LOCAL_BASE_URL: $LOCAL_BASE_URL"
    echo "LOG_FILE: $log_file"
    print_preflight
    echo "=================================================="
  } >"$log_file" 2>&1

  local -a vllm_args
  if [[ "$PROFILE" == "official_toolcall" ]]; then
    if [[ ! -f "$REASONING_PARSER_PLUGIN" ]]; then
      echo "ERROR: reasoning parser plugin not found: $REASONING_PARSER_PLUGIN" >&2
      exit 1
    fi

    vllm_args=(
      --async-scheduling
      --served-model-name "$SERVED_MODEL_NAME"
      --dtype auto
      --kv-cache-dtype fp8
      --tensor-parallel-size 1
      --pipeline-parallel-size 1
      --data-parallel-size 1
      --trust-remote-code
      --attention-backend TRITON_ATTN
      --gpu-memory-utilization "$GPU_MEMORY_UTILIZATION"
      --enable-chunked-prefill
      --max-num-seqs "$MAX_NUM_SEQS"
      --host "$HOST"
      --port "$PORT"
      --enable-auto-tool-choice
      --tool-call-parser "$TOOL_CALL_PARSER"
      --reasoning-parser-plugin "$REASONING_PARSER_PLUGIN"
      --reasoning-parser "$REASONING_PARSER"
    )
  else
    vllm_args=(
      --served-model-name "$SERVED_MODEL_NAME"
      --host "$HOST"
      --port "$PORT"
      --trust-remote-code
      --dtype auto
      --kv-cache-dtype fp8
      --tensor-parallel-size 1
      --pipeline-parallel-size 1
      --data-parallel-size 1
      --attention-backend TRITON_ATTN
      --load-format fastsafetensors
      --gpu-memory-utilization "$GPU_MEMORY_UTILIZATION"
      --enable-chunked-prefill
      --async-scheduling
      --max-model-len "$MAX_MODEL_LEN"
      --max-num-seqs "$MAX_NUM_SEQS"
    )
  fi

  if vllm serve --help=all | rg -q -- "--swap-space"; then
    vllm_args+=(--swap-space 0)
  else
    echo "NOTE: current vLLM build does not support --swap-space; skipping it." >>"$log_file"
  fi

  if [[ "$ENFORCE_EAGER" == "1" ]]; then
    vllm_args+=(--enforce-eager)
  fi

  nohup vllm serve "$MODEL_ID" "${vllm_args[@]}" >>"$log_file" 2>&1 &

  echo $! >"$PID_FILE"
  echo "started_pid=$(cat "$PID_FILE")"
  echo "log_file=$log_file"

  if ! wait_for_health "$STARTUP_TIMEOUT_SECONDS" | tee -a "$log_file"; then
    echo "===== startup tail =====" >&2
    tail -n 120 "$log_file" >&2 || true
    exit 1
  fi

  smoke_test | tee -a "$log_file"
}

status_server() {
  if is_running; then
    echo "running pid=$(cat "$PID_FILE")"
  else
    echo "not running"
    rm -f "$PID_FILE"
  fi
}

health_only() {
  curl -fsS "$LOCAL_BASE_URL/health"
  echo
  curl -fsS "$LOCAL_BASE_URL/v1/models"
  echo
}

cd "$ROOT"
activate_venv
configure_env
apply_profile

case "$ACTION" in
  start)
    start_server
    ;;
  stop)
    stop_server
    ;;
  restart)
    stop_server
    start_server
    ;;
  status)
    status_server
    ;;
  health)
    health_only
    ;;
  smoke)
    smoke_test
    ;;
  *)
    echo "Usage: $0 {start|start-toolcall|stop|restart|status|health|smoke}" >&2
    exit 1
    ;;
esac
