# Claude Code Local Bridge (vLLM on DGX Spark ARM64)

本项目在 Ubuntu 24.04 ARM64 + NVIDIA DGX Spark 上，把 Claude Code 请求转发到本地 vLLM（OpenAI 兼容接口）。

重要声明：
- 这不是 Anthropic 官方宣布的“Claude Code 直连本地 LLM”能力。
- 这是基于 `ANTHROPIC_BASE_URL` 的本地桥接 workaround，目标是可验证、可回滚。

## 目录
- `bridge_server.py`: FastAPI bridge 核心
- `start.sh` / `stop.sh`: 启停脚本
- `healthcheck.sh`: 三段健康检查
- `claude-local-wrapper.sh`: Claude Code 本地桥接启动器
- `.env.example`: 配置模板
- `logs/`: 请求与响应日志
- `runtime/`: PID 与运行日志

## A. 当前环境检查结果
检查时间（本机）: 2026-03-21

- OS: Ubuntu 24.04.4 LTS (Noble)
- Arch: aarch64
- Python: 3.12.3
- Node: v22.22.1
- Claude Code: 2.1.81（通过官方 native installer 安装）
- Claude 二进制位置: `~/.local/bin/claude` -> `~/.local/share/claude/versions/2.1.81`
- vLLM endpoint: `http://127.0.0.1:18003/v1` 可达
- vLLM 模型: `nvidia/NVIDIA-Nemotron-3-Super-120B-A12B-NVFP4`

已验证 Claude Code 支持 Base URL 覆盖：
- 文档存在 `ANTHROPIC_BASE_URL`
- 本地二进制字符串中可检索到 `process.env.ANTHROPIC_BASE_URL`

## B. 快速开始

统一入口（推荐）：
```bash
cd /home/lucas/ai/claude-code-local-bridge
./run.sh
```

说明：
- 默认会重启 bridge 以加载最新 `.env`（可用 `RUN_FORCE_RESTART_BRIDGE=0` 关闭）。
- 默认会执行健康检查（可用 `RUN_HEALTHCHECK=0` 关闭）。

1. 初始化配置
```bash
cd /home/lucas/ai/claude-code-local-bridge
cp .env.example .env
```

2. 可选：修改 `.env` 中模型名
```bash
VLLM_MODEL=nvidia/NVIDIA-Nemotron-3-Super-120B-A12B-NVFP4
```

3. 启动 bridge
```bash
./start.sh
```

4. 运行健康检查
```bash
./healthcheck.sh
```

5. 停止 bridge
```bash
./stop.sh
```

## C. 桥接协议说明

已实现：
- `POST /v1/messages`
- 非流式响应
- 流式响应（SSE，文本流 + tool_use 增量 best-effort）
- `tools` 与 `tool_choice` 的 best-effort 映射
- 请求/响应落盘日志（`logs/`）

映射方向：
- Anthropic Messages -> OpenAI Chat Completions (`/chat/completions`)
- OpenAI Chat Completions -> Anthropic Messages 结构

文本优先策略：
- 优先保证 text-only 场景稳定
- 工具调用可用但属于 best-effort，详见 `TROUBLESHOOTING.md`

## D. Claude Code 集成（最小侵入）

推荐方式：使用 wrapper，不改系统 DNS/iptables。

```bash
cd /home/lucas/ai/claude-code-local-bridge
./claude-local-wrapper.sh
```

它会自动设置：
- `ANTHROPIC_BASE_URL=http://127.0.0.1:<BRIDGE_PORT>`
- `ANTHROPIC_API_KEY=<占位值或你自定义值>`
- `CLAUDE_CODE_DISABLE_EXPERIMENTAL_BETAS=1`

## D.1 vLLM 工具调用必备参数（重要）

如果你看到报错：
- `"auto" tool choice requires --enable-auto-tool-choice and --tool-call-parser to be set`

说明你的 vLLM 启动参数缺少工具调用开关。  
请在 vLLM 启动命令中加入：

```bash
--enable-auto-tool-choice \
--tool-call-parser openai
```

你当前 `run_nemotron_final.sh` 里尚未包含这些参数。

临时绕过（会降低 Claude Code 的工具能力）：
在 bridge `.env` 设置

```bash
BRIDGE_FORCE_DISABLE_TOOLS=1
```

然后重启 bridge：

```bash
cd /home/lucas/ai/claude-code-local-bridge
./stop.sh
./start.sh
```

## E. 精确验证命令

1) 直接测试 vLLM：
```bash
curl -sS http://127.0.0.1:18003/v1/models

curl -sS http://127.0.0.1:18003/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{
    "model": "nvidia/NVIDIA-Nemotron-3-Super-120B-A12B-NVFP4",
    "messages": [{"role":"user","content":"只输出 pong"}],
    "max_tokens": 32,
    "temperature": 0
  }'
```

2) 启动 bridge：
```bash
cd /home/lucas/ai/claude-code-local-bridge
./start.sh
```

3) 向 bridge 发送 Anthropic-style 请求：
```bash
curl -sS http://127.0.0.1:8008/v1/messages \
  -H 'Content-Type: application/json' \
  -H 'x-api-key: local-test-key' \
  -d '{
    "model": "claude-sonnet-4-6",
    "max_tokens": 64,
    "messages": [
      {"role": "user", "content": "只回复 pong"}
    ]
  }'
```

4) 通过 wrapper 启动 Claude Code：
```bash
cd /home/lucas/ai/claude-code-local-bridge
./claude-local-wrapper.sh
```

## F. 卸载 / 回滚

这是局部方案，回滚简单：
- 停止 bridge: `./stop.sh`
- 不再使用 wrapper，直接运行 `claude`
- 删除项目目录：`/home/lucas/ai/claude-code-local-bridge`

不会修改系统 DNS、iptables、全局代理。

## 参考文档
- Claude Code setup: https://docs.anthropic.com/es/docs/claude-code/setup
- Claude Code environment variables (`ANTHROPIC_BASE_URL`): https://code.claude.com/docs/en/env-vars
