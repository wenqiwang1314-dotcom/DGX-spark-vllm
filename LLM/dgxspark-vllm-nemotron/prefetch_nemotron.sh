#!/usr/bin/env bash
set -euo pipefail

ROOT="/home/lucas/LLM/dgxspark-vllm-nemotron"
cd "$ROOT"

source .venv/bin/activate

export HF_HOME="$ROOT/hf-cache"
export HUGGINGFACE_HUB_CACHE="$HF_HOME/hub"
export HF_HUB_DISABLE_TELEMETRY=1
export HF_HUB_ENABLE_HF_TRANSFER=1

mkdir -p "$HUGGINGFACE_HUB_CACHE"

huggingface-cli download nvidia/NVIDIA-Nemotron-3-Super-120B-A12B-NVFP4 \
  --cache-dir "$HUGGINGFACE_HUB_CACHE" \
  --max-workers 16
