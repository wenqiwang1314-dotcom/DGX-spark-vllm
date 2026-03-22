#!/usr/bin/env bash
set -euo pipefail

ROOT="/home/lucas/LLM/dgxspark-vllm-nemotron"
LOG_DIR="$ROOT/logs"
PIDFILE="$ROOT/nemotron-final.pid"

MODEL_CKPT="${MODEL_CKPT:-nvidia/NVIDIA-Nemotron-3-Super-120B-A12B-NVFP4}"
SERVED_MODEL_NAME="${SERVED_MODEL_NAME:-nvidia/nemotron-3-super}"
VLLM_HOST="${VLLM_HOST:-0.0.0.0}"
# Keep default 18003 to match existing local bridge config.
VLLM_PORT="${VLLM_PORT:-18003}"
VLLM_GPU_MEMORY_UTILIZATION="${VLLM_GPU_MEMORY_UTILIZATION:-0.88}"
VLLM_MAX_MODEL_LEN="${VLLM_MAX_MODEL_LEN:-32768}"
VLLM_MAX_NUM_SEQS="${VLLM_MAX_NUM_SEQS:-1}"
VLLM_MAX_NUM_BATCHED_TOKENS="${VLLM_MAX_NUM_BATCHED_TOKENS:-4096}"
VLLM_TOOL_CALL_PARSER="${VLLM_TOOL_CALL_PARSER:-openai}"
VLLM_REASONING_PARSER="${VLLM_REASONING_PARSER:-super_v3}"
VLLM_REASONING_PARSER_PLUGIN="${VLLM_REASONING_PARSER_PLUGIN:-$ROOT/super_v3_reasoning_parser.py}"

TIMESTAMP=$(date +"%Y%m%d-%H%M%S")
LOG="$LOG_DIR/nemotron-$TIMESTAMP.log"

cd "$ROOT"
source .venv/bin/activate
export LD_LIBRARY_PATH="${LD_LIBRARY_PATH:-}"
source env.sh

export HF_HOME="$ROOT/hf-cache"
export HUGGINGFACE_HUB_CACHE="$HF_HOME/hub"
export HF_HUB_DISABLE_TELEMETRY=1
export VLLM_LOGGING_LEVEL=INFO

mkdir -p "$HUGGINGFACE_HUB_CACHE"

if [[ ! -f "$VLLM_REASONING_PARSER_PLUGIN" ]]; then
  CACHED_PARSER="$(find "$HUGGINGFACE_HUB_CACHE" -maxdepth 6 -name 'super_v3_reasoning_parser.py' | head -n 1 || true)"
  if [[ -n "$CACHED_PARSER" && -f "$CACHED_PARSER" ]]; then
    cp "$CACHED_PARSER" "$VLLM_REASONING_PARSER_PLUGIN"
    echo "copied reasoning parser plugin from cache: $CACHED_PARSER -> $VLLM_REASONING_PARSER_PLUGIN"
  fi
fi

if [[ ! -f "$VLLM_REASONING_PARSER_PLUGIN" ]]; then
  echo "ERROR: reasoning parser plugin not found: $VLLM_REASONING_PARSER_PLUGIN" >&2
  echo "Please download it from Hugging Face model files first." >&2
  exit 1
fi

rm -f "$PIDFILE"

{
  echo "=================================================="
  echo "START TIME: $(date '+%F %T %Z')"
  echo "ROOT: $ROOT"
  echo "LOG: $LOG"
  echo "PYTHON: $(which python)"
  echo "VLLM: $(which vllm)"
  echo "MODEL_CKPT: $MODEL_CKPT"
  echo "SERVED_MODEL_NAME: $SERVED_MODEL_NAME"
  echo "VLLM_HOST: $VLLM_HOST"
  echo "VLLM_PORT: $VLLM_PORT"
  echo "VLLM_TOOL_CALL_PARSER: $VLLM_TOOL_CALL_PARSER"
  echo "VLLM_REASONING_PARSER: $VLLM_REASONING_PARSER"
  echo "VLLM_REASONING_PARSER_PLUGIN: $VLLM_REASONING_PARSER_PLUGIN"
  echo "TRITON_PTXAS_PATH: ${TRITON_PTXAS_PATH:-<unset>}"
  echo "=================================================="
} > "$LOG"

nohup vllm serve "$MODEL_CKPT" \
  --served-model-name "$SERVED_MODEL_NAME" \
  --host "$VLLM_HOST" \
  --port "$VLLM_PORT" \
  --trust-remote-code \
  --dtype auto \
  --kv-cache-dtype fp8 \
  --gpu-memory-utilization "$VLLM_GPU_MEMORY_UTILIZATION" \
  --tensor-parallel-size 1 \
  --pipeline-parallel-size 1 \
  --data-parallel-size 1 \
  --enable-chunked-prefill \
  --max-model-len "$VLLM_MAX_MODEL_LEN" \
  --max-num-seqs "$VLLM_MAX_NUM_SEQS" \
  --max-num-batched-tokens "$VLLM_MAX_NUM_BATCHED_TOKENS" \
  --enable-prefix-caching \
  --enable-auto-tool-choice \
  --tool-call-parser "$VLLM_TOOL_CALL_PARSER" \
  --reasoning-parser-plugin "$VLLM_REASONING_PARSER_PLUGIN" \
  --reasoning-parser "$VLLM_REASONING_PARSER" \
  --enforce-eager \
  >> "$LOG" 2>&1 &

echo $! > "$PIDFILE"
echo "started_pid=$(cat "$PIDFILE")"
echo "log_file=$LOG"
