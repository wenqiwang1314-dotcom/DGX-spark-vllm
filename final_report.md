# DGX Spark vLLM / Nemotron NVFP4 Final Report

Date: 2026-03-20  
Workspace: `/home/lucas/LLM/dgxspark-vllm-nemotron`

## 1) Docker 路线是否成功

结论：**部分成功**（小模型成功，Nemotron 失败）。

- 已按官方 Spark 路线拉取镜像：`nvcr.io/nvidia/vllm:26.02-py3`
- 小模型 `Qwen/Qwen2.5-Math-1.5B-Instruct` 成功：
  - `GET /v1/models` 成功
  - `POST /v1/chat/completions` 成功（1 个真实请求）
- Nemotron 在 Docker 容器内失败（见第 3 节）

## 2) Nemotron NVFP4 是否成功加载

结论：**仍未完成稳定加载并成功返回 1 个请求**。

执行了两轮 Nemotron 测试：

1. Docker（`vllm 0.15.1+befbc472`）  
   启动即失败，未进入权重加载。

2. 源码构建（`vllm 0.17.2rc1.dev111+g7a6ebcbfc.cu130`）  
   已进入 `EngineCore`、开始模型加载，显存占用到约 `71.8GB`，并识别到 NVFP4 后端；但在长时间等待后 API 仍未就绪（`/v1/models` 不可达），未达到“1 请求成功”目标。

## 3) 失败点分层归因

### A. Docker 路线失败层

归因：**model loader / quant config 校验层**（非 ptxas/Triton/OOM）。

关键报错：

- `ValidationError ... ModelOpt currently only supports ['FP8', ... 'NVFP4'] ...`

### B. 源码路线主要失败层

先后出现两个问题：

1. **HF cache 权限层**（已绕过）
   - 报错为 `PermissionError`（`~/.cache/huggingface/hub/.locks/...`）
   - 原因是此前 Docker/root 写入缓存锁文件
   - 通过设置用户目录缓存解决：  
     `HF_HOME=/home/lucas/LLM/dgxspark-vllm-nemotron/hf-cache`

2. **模型加载/引擎就绪阶段卡住**（当前主要阻塞）
   - 日志已进入：
     - `Detected ModelOpt NVFP4 checkpoint`
     - `Using NvFp4LinearBackend.FLASHINFER_CUTLASS`
     - `Using FLASHINFER attention backend`
   - 但 API 长时间未起来（`/v1/models` 超时）
   - 现象上更接近：**model loader / backend init hang**（不是立即抛异常）

## 4) Triton ptxas 修复状态

结论：**已落实并验证**。

- 显式设置：
  - `CUDA_HOME=/usr/local/cuda`（容器）或 `/usr/local/cuda-13.0`（源码）
  - `TRITON_PTXAS_PATH=$CUDA_HOME/bin/ptxas`
  - `PATH` / `LD_LIBRARY_PATH` 包含 CUDA 13.0 路径
- 核验：
  - `ptxas` 指向 CUDA 13.0（`V13.0.88`）

## 5) 版本记录

### Docker（26.02-py3）内

- `torch.__version__` = `2.11.0a0+eb65b36914.nv26.02`
- `torch.version.cuda` = `13.1`
- `triton.__version__` = `3.6.0`
- `vllm.__version__` = `0.15.1+befbc472`
- GPU = `NVIDIA GB10`, capability `(12, 1)`

### 源码 venv 内

- `vllm` = `0.17.2rc1.dev111+g7a6ebcbfc.cu130`
- `torch` = `2.10.0+cu130`
- `torch.version.cuda` = `13.0`
- `triton` = `3.6.0`
- GPU = `NVIDIA GB10`, capability `(12, 1)`
- PyTorch 有告警：该 wheel 标注支持到 `sm_120`，当前设备是 `sm_121`

## 6) Step 6 源码构建执行结果

已完成：

- 建立 `python3.12` venv
- 安装 ARM64 `cu130` PyTorch 成功
- 安装 `python3.12-dev` 后，vLLM 源码编译成功
- 小模型源码路径验证成功（`/v1/models` + 1 请求成功）

未完成：

- Nemotron NVFP4 在源码路径达到“稳定 load + 1 请求成功”

## 7) 下一步建议（vLLM vs TRT-LLM/NIM）

建议优先级：

1. **生产优先：转 TRT-LLM / NIM**
   - 你当前目标是尽快稳定跑 Nemotron NVFP4
   - vLLM 源码已比 Docker 前进，但仍卡在加载/就绪阶段

2. **并行继续 vLLM 验证（研发路线）**
   - 维持当前源码环境
   - 下一轮建议先简化变量做定位：
     - 保留 `prefix-caching/chunked-prefill` 默认开启（先不强制关闭）
     - 用更短 `max-model-len`（例如 4096）先看是否能出首请求
     - 保持 `HF_HOME` 为用户可写目录

当前结论：**可继续研究 vLLM，但若要“尽快可用”，建议转 TRT-LLM/NIM。**

## 8) 最新定位补充（2026-03-20 00:30）

已完成一次更细粒度的前台 debug（`VLLM_LOGGING_LEVEL=DEBUG` + `--enforce-eager`）：

- 卡点位置已精确到：
  - `model_executor/model_loader/weight_utils.py`
  - 开始加载 `17` 个 `model-xxxxx-of-00017.safetensors` 分片后等待
- APIServer 持续打印：
  - `Waiting for 1 local, 0 remote core engine proc(s) to start.`
- EngineCore 已进入大量 HTTPS 连接下载阶段（`ss -tnp` 可见大量 `VLLM::EngineCore -> *.443` 连接）
- 本地缓存中存在多个 `*.incomplete` 大文件，且 60 秒内总字节持续增长：
  - `T0_bytes=10550778980`
  - `T60_bytes=10754352641`
  - 增长约 `203MB/min`

结论更新：

- 当前“卡住”本质是 **Nemotron 超大权重分片下载慢**，不是 Triton/FlashInfer 初始化死锁。
- 在下载完成前，`/v1/models` 不会就绪，这是预期行为。

## 9) 最新定位补充（2026-03-20 01:20）

继续跟踪后，结论进一步收敛：

- 预拉取进程仍在运行：  
  `huggingface-cli download nvidia/NVIDIA-Nemotron-3-Super-120B-A12B-NVFP4 --max-workers 16`
- 快照权重完成度已从 `3/17` 增长到 `8/17`（可见 `model-00001` 到 `model-00008` 已落盘）
- 网络连接持续存在（大量到 `*.443` 的 ESTAB），进程 CPU 约 `14%`
- 现象存在“速度波动 + 分片重试”：
  - 某些 20~60 秒窗口内增量为 `0`
  - 某些窗口可见单分片高速增长（曾测到约 `575 MB/min`）
  - 个别 `.incomplete` 文件出现回退/重建，说明有重试而非彻底死锁

本轮判断：

- 当前瓶颈层仍是 **HF 权重下载链路（吞吐抖动/重试）**。
- 不是 `ptxas`、不是 Triton 编译挂死、也不是 vLLM 进程崩溃。
- 在 `17/17` 分片完成前，Nemotron 服务“看起来卡住”是可解释现象。

## 10) 最终验证补充（2026-03-20 22:36）

已按任务 Step 5 的保守参数完成一次完整 Nemotron 启动验证（未启 speculative/MTP）：

- `--trust-remote-code`
- `--dtype auto`
- `--kv-cache-dtype fp8`
- `--gpu-memory-utilization 0.90`
- `--tensor-parallel-size 1`
- `--pipeline-parallel-size 1`
- `--max-model-len 8192`
- `--max-num-seqs 4`
- `--no-enable-prefix-caching`
- `--no-enable-chunked-prefill`

执行结果：

- `17/17` safetensors 分片全部加载成功（约 `415s`）
- 模型加载显存记录约 `69.54 GiB`
- 进入 EngineCore 初始化后，在 profile/dummy run 阶段失败并退出，API 未能监听 `18003`

关键报错（根因）：

- `NotImplementedError: No compiled nvfp4 quantization kernel`
- 调用栈定位在：
  `vllm/model_executor/layers/quantization/utils/nvfp4_utils.py -> _custom_ops.scaled_fp4_quant`

结论更新：

- Nemotron NVFP4 失败层已从“下载等待”推进到 **NVFP4 量化内核层（custom CUDA kernel / SM121 支持缺口）**。
- 这不是 `ptxas` 路径问题；`TRITON_PTXAS_PATH` 已正确。
- 当前源码 vLLM + torch cu130 组合在本机上仍无法完成 NVFP4 首次推理请求。

## 11) 结果更新（2026-03-21，继续 vLLM 路线）

在继续 vLLM 路线后，已完成根因修复与再次验证，状态更新为：

- **Nemotron NVFP4 已成功加载**
- **`/v1/models` 可正常返回**
- **`/v1/chat/completions` 已成功返回（完成 1 次真实请求）**

### 11.1 关键修复链路

1. 发现源码构建时 CUDA 架构自动探测异常  
   - CMake 日志出现 `CUDA target architectures: 2.0`，导致多个 CUDA kernel（含 NVFP4）未编译。

2. 通过显式设置构建架构修复  
   - 构建时导出：`TORCH_CUDA_ARCH_LIST=12.0`
   - 重新构建 `_C/_moe_C` 后，确认 `vllm/_C.abi3.so` 内包含符号：
     - `scaled_fp4_quant_sm1xxa`
     - `scaled_fp4_experts_quant_sm1xxa`
     - `silu_and_mul_nvfp4_quant_sm1xxa`
   - 运行时直接调用 `torch.ops._C.scaled_fp4_quant(...)` 成功，不再触发
     `No compiled nvfp4 quantization kernel`。

3. 第二阶段遇到显存阈值失败，继续参数收敛  
   - `--gpu-memory-utilization 0.90` 在本机启动时触发内存检查失败（可用显存低于目标阈值）。
   - 调整为 `--gpu-memory-utilization 0.74` 后通过。

4. 启动稳定性收敛  
   - 使用 `--enforce-eager` 规避 compile/cudagraph 路径的不稳定初始化。
   - 恢复默认 chunked prefill（不再强行关闭），避免模型侧告警路径带来的不确定性。

### 11.2 当前可用启动参数（实测可用）

- `--trust-remote-code`
- `--dtype auto`
- `--kv-cache-dtype fp8`
- `--gpu-memory-utilization 0.74`
- `--tensor-parallel-size 1`
- `--pipeline-parallel-size 1`
- `--max-model-len 8192`
- `--max-num-seqs 4`
- `--enforce-eager`

### 11.3 分层结论（最终）

- `ptxas`: 已修复并生效（CUDA 13.0 路径）
- `Triton`: 非当前主阻塞
- `FlashInfer`: 存在 autotuner tactic 失败告警（TensorRT-LLM assertion），但可降级并继续，不阻断服务启动
- `model loader`: 已可完成 17/17 权重加载
- `OOM/显存阈值`: 通过下调 `gpu_memory_utilization` 解决
- `illegal instruction`: 未观察到

最终结论：**在 DGX Spark（CUDA 13.0 基线）上，vLLM 源码路线已可运行 Nemotron NVFP4 并完成实际 API 请求。**
