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
: "${API_KEY_PLACEHOLDER:=local-bridge-key}"

export PATH="$HOME/.local/bin:$PATH"

if ! command -v claude >/dev/null 2>&1; then
  echo "未找到 claude 命令，请先安装 Claude Code"
  exit 1
fi

export ANTHROPIC_BASE_URL="http://${BRIDGE_HOST}:${BRIDGE_PORT}"
export ANTHROPIC_API_KEY="${ANTHROPIC_API_KEY:-$API_KEY_PLACEHOLDER}"
export CLAUDE_CODE_DISABLE_EXPERIMENTAL_BETAS=1
# Use an isolated Claude config dir for this local bridge workflow.
export CLAUDE_CONFIG_DIR="${CLAUDE_CONFIG_DIR:-$SCRIPT_DIR/.claude-local-config}"

if [[ -n "${VLLM_MODEL:-}" ]]; then
  export ANTHROPIC_CUSTOM_MODEL_OPTION="$VLLM_MODEL"
  export ANTHROPIC_CUSTOM_MODEL_OPTION_NAME="local-vllm"
  export ANTHROPIC_CUSTOM_MODEL_OPTION_DESCRIPTION="Local vLLM model via Anthropic-compatible bridge"
fi

if [[ -n "${CLAUDE_LAUNCH_CWD:-}" ]]; then
  if [[ -d "$CLAUDE_LAUNCH_CWD" ]]; then
    cd "$CLAUDE_LAUNCH_CWD"
  else
    echo "警告: CLAUDE_LAUNCH_CWD 不存在，保持当前目录: $CLAUDE_LAUNCH_CWD"
  fi
fi

echo "使用本地 Bridge 启动 Claude Code"
echo "ANTHROPIC_BASE_URL=${ANTHROPIC_BASE_URL}"
echo "工作目录: $(pwd -P)"
if [[ "${CLAUDE_LOCAL_BARE:-1}" == "1" ]]; then
  echo "模式: --bare (跳过 OAuth/登录向导，直接使用本地 bridge)"
  exec claude --bare "$@"
else
  exec claude "$@"
fi
