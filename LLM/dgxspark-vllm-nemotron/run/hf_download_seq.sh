#!/usr/bin/env bash
set -u
ROOT=/home/lucas/LLM/dgxspark-vllm-nemotron
HF="$ROOT/.venv/bin/huggingface-cli"
export HF_HOME="$ROOT/hf-cache"
export HUGGINGFACE_HUB_CACHE="$HF_HOME/hub"
mkdir -p "$HUGGINGFACE_HUB_CACHE"

models=(
  "openai/gpt-oss-120b"
  "Sehyo/Qwen3.5-122B-A10B-NVFP4"
  "nvidia/NVIDIA-Nemotron-3-Super-120B-A12B-NVFP4"
)

for m in "${models[@]}"; do
  echo "==== $(date '+%F %T %Z') START $m ===="
  if "$HF" download "$m" --resume-download; then
    echo "==== $(date '+%F %T %Z') DONE  $m ===="
  else
    echo "==== $(date '+%F %T %Z') FAIL  $m ===="
  fi
  echo
 done
