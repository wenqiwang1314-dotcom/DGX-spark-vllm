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
: "${VLLM_BASE_URL:=http://127.0.0.1:18003/v1}"
: "${VLLM_MODEL:=nvidia/NVIDIA-Nemotron-3-Super-120B-A12B-NVFP4}"
: "${HEALTHCHECK_VLLM_WAIT_SECS:=120}"
: "${HEALTHCHECK_CONNECT_TIMEOUT:=2}"
: "${HEALTHCHECK_MAX_TIME:=6}"
: "${HEALTHCHECK_MSG_MAX_TIME:=90}"

BRIDGE_BASE="http://${BRIDGE_HOST}:${BRIDGE_PORT}"

echo "[1/3] 检查 bridge 存活..."
curl -fsS "${BRIDGE_BASE}/healthz" >/tmp/bridge_health.json
python3 -c 'import json; d=json.load(open("/tmp/bridge_health.json")); assert d.get("ok") is True; print("bridge ok")'

echo "[2/3] 检查 vLLM 后端..."
if ! curl --connect-timeout "$HEALTHCHECK_CONNECT_TIMEOUT" --max-time "$HEALTHCHECK_MAX_TIME" -fsS "${VLLM_BASE_URL}/models" >/tmp/vllm_models.json 2>/dev/null; then
  for FALLBACK_BASE in "http://127.0.0.1:18003/v1" "http://127.0.0.1:5000/v1"; do
    [[ "$FALLBACK_BASE" == "$VLLM_BASE_URL" ]] && continue
    if curl --connect-timeout "$HEALTHCHECK_CONNECT_TIMEOUT" --max-time "$HEALTHCHECK_MAX_TIME" -fsS "${FALLBACK_BASE}/models" >/tmp/vllm_models.json 2>/dev/null; then
      echo "检测到可用 vLLM，切换为: ${FALLBACK_BASE}"
      VLLM_BASE_URL="$FALLBACK_BASE"
      break
    fi
  done
fi

DEADLINE=$((SECONDS + HEALTHCHECK_VLLM_WAIT_SECS))
ATTEMPT=0
until curl --connect-timeout "$HEALTHCHECK_CONNECT_TIMEOUT" --max-time "$HEALTHCHECK_MAX_TIME" -fsS "${VLLM_BASE_URL}/models" >/tmp/vllm_models.json 2>/dev/null; do
  ATTEMPT=$((ATTEMPT + 1))
  if (( SECONDS >= DEADLINE )); then
    echo "vLLM 不可达: ${VLLM_BASE_URL}/models"
    exit 1
  fi
  REMAIN=$((DEADLINE - SECONDS))
  echo "vLLM 未就绪，重试中... attempt=${ATTEMPT}, remain=${REMAIN}s, url=${VLLM_BASE_URL}/models"
  sleep 3
done
python3 -c 'import json; d=json.load(open("/tmp/vllm_models.json")); assert isinstance(d.get("data"), list) and len(d["data"]) > 0; print("vllm ok")'

echo "[3/3] 检查 bridge Anthropic 消息请求..."
RESP_FILE="/tmp/bridge_messages_resp.json"
curl --connect-timeout "$HEALTHCHECK_CONNECT_TIMEOUT" --max-time "$HEALTHCHECK_MSG_MAX_TIME" -fsS "${BRIDGE_BASE}/v1/messages" \
  -H 'Content-Type: application/json' \
  -H 'x-api-key: local-test-key' \
  -d '{
    "model": "claude-sonnet-4-6",
    "max_tokens": 64,
    "messages": [
      {"role": "user", "content": "仅回复 pong"}
    ]
  }' > "$RESP_FILE"
python3 -c 'import json; d=json.load(open("/tmp/bridge_messages_resp.json")); assert d.get("type") == "message"; assert d.get("role") == "assistant"; print("anthropic bridge ok")'

echo "全部健康检查通过"
