export CUDA_HOME=/usr/local/cuda-13.0
export TRITON_PTXAS_PATH=$CUDA_HOME/bin/ptxas
export PATH=$CUDA_HOME/bin:$PATH
export LD_LIBRARY_PATH=$CUDA_HOME/lib64:${LD_LIBRARY_PATH:-}
export MAX_JOBS=4
export VLLM_TARGET_DEVICE=cuda
export PATH=$HOME/.opencode/bin:$PATH
export OPENCODE_MODEL=vllm-local/nemotron-120b-nvfp4
