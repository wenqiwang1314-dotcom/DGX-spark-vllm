#!/usr/bin/env bash
set -euo pipefail

BASE_URL="${1:-http://127.0.0.1:18003}"
MODEL_ID="${2:-nvidia/NVIDIA-Nemotron-3-Super-120B-A12B-NVFP4}"

echo "==> GET ${BASE_URL}/v1/models"
curl -sS "${BASE_URL}/v1/models"
echo
echo

echo "==> POST ${BASE_URL}/v1/chat/completions"
curl -sS "${BASE_URL}/v1/chat/completions" \
  -H 'Content-Type: application/json' \
  -d "{
    \"model\": \"${MODEL_ID}\",
    \"messages\": [{\"role\":\"user\",\"content\":\"只输出 OK\"}],
    \"temperature\": 0,
    \"max_tokens\": 64
  }"
echo
