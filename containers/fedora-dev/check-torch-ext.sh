#!/bin/bash
# Heavy check (downloads PyTorch, several GB): build a small PyTorch CUDA extension
# with this image's nvcc, the way custom ops / flash-attn-style packages are built.
# No GPU needed to *compile*; nothing is run on a device.
#   podman run --rm fedora-dev-cuda-slim bash /check-torch-ext.sh
# TORCH_INDEX picks the wheel index (default cu130; nvcc 13.x minor mismatches only warn).
set -euo pipefail
TORCH_INDEX="${TORCH_INDEX:-cu130}"
export PATH="$HOME/.local/bin:$PATH"

command -v uv >/dev/null || curl -LsSf https://astral.sh/uv/install.sh | sh
uv venv --python 3.12 /tmp/tv
# shellcheck disable=SC1091
. /tmp/tv/bin/activate
uv pip install torch ninja setuptools --index-url "https://download.pytorch.org/whl/${TORCH_INDEX}" \
    --extra-index-url https://pypi.org/simple

export TORCH_CUDA_ARCH_LIST="8.0;9.0;12.0"
python - <<'PY'
import torch
from torch.utils.cpp_extension import load_inline, CUDA_HOME
print("torch", torch.__version__, "built for CUDA", torch.version.cuda, "| CUDA_HOME", CUDA_HOME)
cuda_src = r"""
#include <cublas_v2.h>
__global__ void add1(float* x) { x[threadIdx.x] += 1.f; }
void run(torch::Tensor t) { add1<<<1, t.numel()>>>(t.data_ptr<float>()); }
"""
m = load_inline("slim_check", cpp_sources="void run(torch::Tensor t);",
                cuda_sources=cuda_src, functions=["run"], verbose=False,
                extra_cuda_cflags=["-lineinfo"], extra_ldflags=["-lcublas"])
print("PASS: built and imported a CUDA extension:", m.__name__)
PY
