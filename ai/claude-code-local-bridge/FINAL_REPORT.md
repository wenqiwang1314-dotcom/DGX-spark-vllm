# Final Report

## 结论
该方案在当前机器上可运行：
- Claude Code 已通过官方 native installer 安装。
- 本地 vLLM 可响应 OpenAI 兼容 `chat/completions`。
- 本项目 bridge 可接收 `POST /v1/messages` 并转发到 vLLM。
- 可通过 wrapper 用最小侵入方式将 Claude Code 指向本地 bridge。

## 官方 vs 非官方
官方部分：
- Claude Code 官方安装方式
- Claude Code 对 `ANTHROPIC_BASE_URL` 的环境变量支持

非官方部分：
- 让 Claude Code 走本地 vLLM 的协议桥接
- Anthropic Messages 与 OpenAI Chat Completions 的自定义映射层

## 已知限制
- 工具调用映射为 best-effort，不保证覆盖所有边界行为。
- 流式工具参数增量转换在复杂场景下可能需进一步增强。
- 多模态（image/audio）暂未实现，当前优先 text-only。

## 为什么选择自定义 FastAPI bridge
- ARM64 环境下最小依赖、可直接调试。
- 请求/响应日志可追溯，便于快速定位协议差异。
- 易于移除，不改系统网络配置。

本实现未依赖第三方 GitHub 代理项目，因此不存在额外 commit pin 维护成本。
