# DGX Spark GB10 上 vLLM + Nemotron NVFP4 启动失败分层排查报告

## Executive conclusion
- 结论 1：这**不是模型文件损坏**。权重每次都能完整加载（约 `69.54 GiB`，约 `383~411s`）。
- 结论 2：高置信度是 **`FLASHINFER_CUTLASS + NVFP4 MoE` 在当前 GB10/SM12.1 路径上的兼容性问题**，失败点稳定出现在 `flashinfer.jit autotuning` 的 `cutlass TMA WS grouped gemm` 初始化。
- 结论 3：存在**软件栈对齐风险**（尤其是 PyTorch 对 `12.1` 的告警、以及 `TRITON_PTXAS_PATH` 对 Blackwell 不生效），但这更像“风险放大器”，不是本次唯一根因。
- 结论 4（最小可行 workaround）：切到保守 NVFP4 路线（`VLLM_CUTLASS` MoE/GEMM）可成功起服。
- 结论 5：短期**不建议强推 FlashInfer NVFP4 路线**；优先稳定在保守 backend，或转 BF16/FP8 版本做生产验证。

## Environment snapshot
- Host: Ubuntu 24.04.4 LTS, kernel `6.17.0-1008-nvidia`, `aarch64`
- GPU: NVIDIA GB10 (Blackwell), CUDA capability `12.1`
- Driver/CUDA: `580.126.09` / CUDA Toolkit `13.0` (`nvcc 13.0.88`, `ptxas 13.0.88`)
- Python: `3.12.3`
- 关键包:
  - `torch 2.10.0+cu130`
  - `triton 3.6.0`
  - `vllm 0.17.2rc1.dev111+g7a6ebcbfc.cu130`
  - `flashinfer-python 0.6.6`
- 关键告警：PyTorch 运行期提示“当前版本支持 capability 8.0~12.0，检测到 12.1”。

## Key evidence
1. 失败点稳定：
- 基线日志与复现日志均显示：模型加载完成后，进入 `flashinfer.jit` autotuning，随后报
  - `Failed to initialize cutlass TMA WS grouped gemm`
  - 路径命中 `.../flashinfer/0.6.6/121a/.../cutlass_instantiations/120/...`
  - 栈命中 `fused_moe_120.so`

2. `TRITON_PTXAS_PATH` 生效性验证：
- Triton 源码在 `arch >= 100` 时走 `ptxas-blackwell`。
- 实测在仅设置 `TRITON_PTXAS_PATH` 时，解析到的是 Triton wheel 内置 `ptxas-blackwell 12.9`。
- 设置 `TRITON_PTXAS_BLACKWELL_PATH=/usr/local/cuda-13.0/bin/ptxas` 后，才切到系统 `ptxas 13.0`。

3. 即便修正 ptxas 仍失败：
- 仅修正 `TRITON_PTXAS_BLACKWELL_PATH` 后，故障仍在同一 `flashinfer autotune -> cutlass TMA WS grouped gemm` 位置复现。

4. 保守后端可启动：
- 配置 `VLLM_USE_FLASHINFER_MOE_FP4=0` + `VLLM_NVFP4_GEMM_BACKEND=cutlass` + `--moe-backend cutlass` + `--no-enable-flashinfer-autotune` 后：
  - 后端切换为 `NvFp4LinearBackend.VLLM_CUTLASS`
  - MoE 切换为 `VLLM_CUTLASS`
  - 服务成功启动并暴露 `/health`。

5. cache 清理复测：
- 已备份并清理 `~/.cache/flashinfer/0.6.6/121a` 后重跑。
- 重跑仍选择 `FLASHINFER_CUTLASS`，并完整加载模型；未恢复到稳定起服（本轮在加载后长时间无进展，人工停止）。
- 这不支持“仅缓存污染导致”的假设。

## Experiment matrix
| ID | 命令/变量（核心） | 结果 | 关键日志 | 这一步排除/确认 |
|---|---|---|---|---|
| E0 | 现有基线日志 `nemotron-20260321-235239.log` | FAIL | `Model loading took 69.54 GiB` 后报 `Failed to initialize cutlass TMA WS grouped gemm` | 非 checkpoint 损坏；失败在 FlashInfer/CUTLASS autotune |
| E1 | `TRITON_PTXAS_BLACKWELL_PATH=/usr/local/cuda-13.0/bin/ptxas`（其余近基线） | FAIL | 同一 `flashinfer.jit` + 同一 cutlass 初始化失败 | “仅 ptxas 版本不对”不是唯一根因 |
| E2 | 本地 tiny BF16 模型 smoke test | PASS | `Application startup complete` | vLLM 基础服务栈可用（同机同 torch/triton） |
| E3 | `VLLM_USE_FLASHINFER_MOE_FP4=0`, `VLLM_NVFP4_GEMM_BACKEND=cutlass`, `--moe-backend cutlass`, `--no-enable-flashinfer-autotune` | PASS | `Using 'VLLM_CUTLASS'...`，`Starting vLLM server...`，`Route: /health` | 绕开 FlashInfer NVFP4 MoE 后可稳定启动 |
| E4 | 清理 `~/.cache/flashinfer/0.6.6/121a` 后按基线重跑 | TIMEOUT_MANUAL_STOP | 仍为 `FLASHINFER_CUTLASS`，模型加载完成但未恢复起服 | 非“简单 JIT cache 污染”即可解释 |

## Root-cause ranking
1. **最高优先级**：`FLASHINFER_CUTLASS` NVFP4 MoE 在 GB10/SM12.1 当前组合下不稳定（直接证据最强，且可通过切后端规避）。
2. **中优先级**：SM12.1 软件栈边界问题（PyTorch 对 12.1 告警、Triton Blackwell ptxas 变量特殊性）可能放大不稳定性。
3. **低优先级**：模型文件问题（证据反向，已基本排除）。

## 5 个必须回答的问题
1. 这是不是模型文件损坏问题？
- **不是**。权重可稳定完整加载，失败发生在加载后 autotune 阶段。

2. 这是不是 `FLASHINFER_CUTLASS + NVFP4 MoE` 在 GB10/SM12.1 的兼容性问题？
- **是，高置信度**。同一错误签名可复现；切到 `VLLM_CUTLASS` 后可起服。

3. 这是不是 `torch / triton / vllm / ptxas` 栈未完全对齐问题？
- **是，存在且重要，但更像叠加风险而非唯一触发点**。尤其 `TRITON_PTXAS_BLACKWELL_PATH` 才是对 GB10 真正生效变量。

4. 当前最小可行 workaround 是什么？
- 启动前设置：
  - `export TRITON_PTXAS_BLACKWELL_PATH=/usr/local/cuda-13.0/bin/ptxas`
  - `export VLLM_USE_FLASHINFER_MOE_FP4=0`
  - `export VLLM_NVFP4_GEMM_BACKEND=cutlass`
- 启动参数追加：
  - `--moe-backend cutlass`
  - `--no-enable-flashinfer-autotune`

5. 下一步建议继续强推 NVFP4 还是先退回保守路线？
- **建议先退回保守路线**：
  - 短期生产/验证用 `VLLM_CUTLASS` fallback。
  - 并行评估 `FP8/BF16` Nemotron 变体（仓库存在，但未在本机下载完整权重）。

## Recommended next action
1. 把当前可起服参数固化到 `run_nemotron_diag.sh`（不改原脚本）并做一次 API 回归（`/health`, `/v1/models`, 一条简短 generation）。
2. 单独开支线验证 `NVIDIA-Nemotron-3-Super-120B-A12B-FP8` 或 `...-BF16`，用于区分“NVFP4 特有问题”与“Nemotron 架构问题”。
3. 若必须追 FlashInfer NVFP4：升级/对齐 `flashinfer + triton + vllm` 的 GB10 官方推荐组合，再回归 E1/E4。

## Artifact index
- 诊断目录：`/home/lucas/LLM/dgxspark-vllm-nemotron/artifacts/triage-20260322-001007`
- 关键汇总：`notes/key_evidence_extracts.txt`
- 环境快照：`env/*`
- 运行日志：`runs/*`
