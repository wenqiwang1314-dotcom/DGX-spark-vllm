# Troubleshooting

## 1) 协议不匹配（Protocol mismatch）
症状：`422 协议映射失败` 或 `400 请求字段校验失败`

排查：
```bash
tail -n 200 /home/lucas/ai/claude-code-local-bridge/runtime/bridge.log
ls -1 /home/lucas/ai/claude-code-local-bridge/logs | tail -n 10
```

说明：
- bridge 目前主打 text + tools best-effort。
- 如果传入不支持的 block type，会明确报错。

## 2) 流式问题（Streaming issues）
症状：CLI 卡住、SSE 不完整、只收到部分 delta

排查：
- 先验证非流式请求是否正常。
- 再检查 vLLM 本身 streaming 是否稳定。
- 临时降低复杂度：仅文本，不带 tools。

## 3) 工具调用问题（Tool call issues）
症状：tool 参数 JSON 解析失败、tool_use_id 不匹配

说明：
- 当前是 best-effort 映射：Anthropic `tool_use/tool_result` <-> OpenAI `tool_calls/tool`。
- 若模型输出非标准 JSON，bridge 会保留 `raw_arguments` 以便诊断。

建议：
- 工具 schema 尽量严格（明确 `type/properties/required`）。
- 优先在非流式下复现，便于查看完整日志。

## 4) Claude Code 更新导致兼容性变化
症状：之前可用，升级后异常

排查：
```bash
claude --version
```

建议：
- 保留本项目目录与日志作为对照。
- 若升级后 `ANTHROPIC_BASE_URL` 语义变化，优先调整 wrapper 与 bridge 映射层。

## 5) ARM64 依赖问题
症状：依赖安装失败、二进制 wheel 缺失

建议：
- 使用 Python 3.12 venv（本项目已验证）。
- 固定依赖版本（见 `requirements.txt`）。
- 如需重装：
```bash
rm -rf .venv
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
```
