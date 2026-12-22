#!/bin/bash
# Checks that the fedora-dev-cuda image has what deep-learning development needs
# to *build* things. No GPU required: nothing here runs a kernel.
#   podman run --rm fedora-dev-cuda bash /check-cuda.sh   (mount or COPY it in)
set -uo pipefail
pass=0; fail=0
ok()   { echo "  PASS  $1"; pass=$((pass+1)); }
bad()  { echo "  FAIL  $1"; fail=$((fail+1)); }
check() { local d="$1"; shift; if "$@" >/tmp/check.out 2>&1; then ok "$d"; else bad "$d"; sed 's/^/        /' /tmp/check.out | head -6; fi; }

W=$(mktemp -d); cd "$W"
STUBS=/usr/local/cuda/lib64/stubs

echo "== toolchain"
check "nvcc on PATH"                      command -v nvcc
check "CUDA_HOME points at a toolkit"     test -x "${CUDA_HOME:-/nonexistent}/bin/nvcc"
for t in ptxas fatbinary nvlink cuobjdump nvdisasm compute-sanitizer; do check "$t present" command -v "$t"; done

echo "== compile for the architectures DL cares about (Ampere, Hopper, Blackwell)"
cat > k.cu <<'CU'
#include <cuda_fp16.h>
#include <cuda_bf16.h>
#include <cuda_fp8.h>
#include <cooperative_groups.h>
#include <cuda/std/array>
#include <cub/cub.cuh>
#include <thrust/device_vector.h>
#include <thrust/reduce.h>
namespace cg = cooperative_groups;
__global__ void k(__nv_bfloat16 *x, __half *y, float *z) {
  auto b = cg::this_thread_block();
  using BR = cub::BlockReduce<float, 128>; __shared__ typename BR::TempStorage t;
  float v = BR(t).Sum(__bfloat162float(x[threadIdx.x]) + __half2float(y[threadIdx.x]));
  if (b.thread_rank() == 0) *z = v;
}
int main() { thrust::device_vector<int> d(4, 1); return thrust::reduce(d.begin(), d.end()) == 4 ? 0 : 1; }
CU
check "kernel builds for sm_80, sm_90, sm_120 (+ PTX)" \
  nvcc -std=c++17 -gencode arch=compute_80,code=sm_80 -gencode arch=compute_90,code=sm_90 \
       -gencode arch=compute_120,code=sm_120 -gencode arch=compute_120,code=compute_120 -o k k.cu

echo "== link against the libraries DL stacks use"
cat > libs.cu <<'CU'
#include <cublas_v2.h>
#include <cublasLt.h>
#include <cusparse.h>
#include <cusolverDn.h>
#include <cufft.h>
#include <curand.h>
#include <nvrtc.h>
#include <nvJitLink.h>
#include <nvml.h>
#include <cuda.h>
#include <cupti.h>
#include <nvtx3/nvToolsExt.h>
#include <cuda_profiler_api.h>
int main(int argc, char **) {
  if (argc > 99) {   // reference everything so it must link, never execute
    cublasHandle_t a; cublasCreate(&a); cublasLtHandle_t l; cublasLtCreate(&l);
    cusparseHandle_t s; cusparseCreate(&s); cusolverDnHandle_t d; cusolverDnCreate(&d);
    cufftHandle f; cufftCreate(&f); curandGenerator_t r; curandCreateGenerator(&r, CURAND_RNG_PSEUDO_DEFAULT);
    nvrtcProgram p; nvrtcCreateProgram(&p, "", "x.cu", 0, 0, 0);
    nvJitLinkHandle j; nvJitLinkCreate(&j, 0, 0);
    nvmlInit(); cuInit(0); cuptiGetVersion(0); nvtxMarkA("x"); cudaProfilerStart();
  }
  return 0;
}
CU
# NVTX3 is header-only (no libnvToolsExt since CUDA 12), so it isn't linked here.
check "links cublas cublasLt cusparse cusolver cufft curand nvrtc nvJitLink nvml cuda cupti" \
  nvcc -o libs libs.cu -L"$STUBS" -lcublas -lcublasLt -lcusparse -lcusolver -lcufft -lcurand \
       -lnvrtc -lnvJitLink -lnvidia-ml -lcuda -lcupti

echo "== mixed host/device build the way extensions do it (g++ host, nvcc device)"
cat > ext.cpp <<'CPP'
#include <cuda_runtime.h>
int main() { int n = 0; cudaGetDeviceCount(&n); return 0; }
CPP
check "g++ + libcudart links" g++ -I"$CUDA_HOME/include" ext.cpp -L"$CUDA_HOME/lib64" -lcudart -o ext

echo "== install hygiene"
check "no driver packages installed (would shadow the WSL driver)" \
  bash -c '! rpm -qa | grep -Ei "^(nvidia-driver|xorg-x11-drv-nvidia|kmod-nvidia|cuda-drivers)"'

cd /; rm -rf "$W"
echo; echo "passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
