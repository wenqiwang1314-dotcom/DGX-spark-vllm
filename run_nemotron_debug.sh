#!/usr/bin/env bash
set -euo pipefail

ROOT="/home/lucas/LLM/dgxspark-vllm-nemotron"
LOG="$ROOT/nemotron-debug.log"
PIDFILE="$ROOT/nemotron-debug.pid"

mkdir -p "$ROOT/hf-cache"

cd "$ROOT"
source .venv/bin/activate
export LD_LIBRARY_PATH="${LD_LIBRARY_PATH:-}"
source env.sh

export HF_HOME="$ROOT/hf-cache"
export HUGGINGFACE_HUB_CACHE="$HF_HOME/hub"
export HF_HUB_DISABLE_TELEMETRY=1
export VLLM_LOGGING_LEVEL=DEBUG

rm -f "$LOG" "$PIDFILE"

nohup vllm serve nvidia/NVIDIA-Nemotron-3-Super-120B-A12B-NVFP4 \
  --host 0.0.0.0 \
  --port 18003 \
  --trust-remote-code \
  --dtype auto \
  --kv-cache-dtype fp8 \
  --gpu-memory-utilization 0.90 \
  --tensor-parallel-size 1 \
  --pipeline-parallel-size 1 \
  --max-model-len 4096 \
  --max-num-seqs 1 \
  --enforce-eager \
  > "$LOG" 2>&1 &

echo $! > "$PIDFILE"
echo "started_pid=$(cat "$PIDFILE")"
