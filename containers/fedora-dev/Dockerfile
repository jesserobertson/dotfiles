# Headless Fedora dev base images. Two targets:
#   fedora-dev       plain Fedora + compilers/build tools, no personal tooling
#   fedora-dev-cuda  fedora-dev + a slim NVIDIA CUDA dev toolkit (no driver: under
#                    WSL the driver comes from Windows; on bare metal the host's)
#
# The shells, editors and dotfiles are NOT baked in: they live in the separate
# dev-tools layer (containers/dev-tools), mounted or copied in when wanted:
#   dev-shell   run the image with the tools mounted (dot_local/bin/dev-shell)
#   dev-layer   bake the tools into a derived image (dot_local/bin/dev-layer)
#
#   podman build --target fedora-dev      -t fedora-dev      containers/fedora-dev
#   podman build --target fedora-dev-cuda -t fedora-dev-cuda containers/fedora-dev
#
# Counterpart of containers/ubuntu-dev-cuda. Same Fedora release as the
# sway-dev image, but without the bootc/ostree layout or any desktop.
ARG FEDORA_VERSION=44
FROM registry.fedoraproject.org/fedora:${FEDORA_VERSION} AS fedora-dev

# Deliberately no clang-devel: it drags in llvm-static/llvm-devel (~570 MB). The
# compiler and libclang (clang-libs, for bindgen) are enough; add clang-devel
# only if something links libclang statically. libxcrypt-compat: some Homebrew
# bottles in the tools layer need it.
RUN --mount=type=cache,target=/var/cache/libdnf5,sharing=locked \
    --mount=type=cache,target=/var/lib/dnf,sharing=locked \
    dnf install -y --setopt=keepcache=1 --setopt=install_weak_deps=False \
        git gcc gcc-c++ clang cmake make pkgconf-pkg-config openssl-devel \
        curl wget file procps-ng unzip tar xz which findutils sudo \
        libxcrypt-compat glibc-langpack-en

ENV UV_HTTP_TIMEOUT=300


FROM fedora-dev AS fedora-dev-cuda

# NVIDIA's Fedora repo currently carries CUDA 13.x only. CUDA_VERSION is the dnf
# suffix (13-5 = cuda-toolkit-13-5). Never install the driver packages (cuda,
# nvidia-driver*) here: they would shadow the WSL driver.
#
# CUDA_PACKAGES is a deep-learning development set (~4 GB instead of the ~9 GB
# cuda-toolkit meta-package; image 7.6 GB vs 12.5 GB): the compiler, headers and math-library dev packages
# needed to build custom kernels and PyTorch/JAX extensions, plus CUPTI/NVTX for
# profiling hooks. Left out: Nsight Systems/Compute, NPP, GPUDirect Storage,
# cuda-gdb. cuDNN and NCCL aren't in NVIDIA's Fedora repo; PyTorch/JAX wheels
# bring their own. For everything: --build-arg CUDA_PACKAGES=cuda-toolkit
ARG CUDA_VERSION=13-5
ARG FEDORA_VERSION=44
ARG CUDA_PACKAGES="cuda-nvcc cuda-cudart-devel cuda-driver-devel cuda-nvrtc-devel \
    cuda-nvml-devel cuda-profiler-api cuda-cupti cuda-nvtx cuda-cuobjdump cuda-nvdisasm \
    cuda-sanitizer libcublas-devel libcusparse-devel libcusolver-devel libcufft-devel \
    libcurand-devel libnvjitlink-devel"
RUN dnf config-manager addrepo \
        --from-repofile=https://developer.download.nvidia.com/compute/cuda/repos/fedora${FEDORA_VERSION}/x86_64/cuda-fedora${FEDORA_VERSION}.repo && \
    dnf install -y $(for p in ${CUDA_PACKAGES}; do printf '%s-%s ' "$p" "${CUDA_VERSION}"; done) && \
    dnf clean all

# /usr/lib/wsl/lib holds libcuda.so when running under WSL2. CUDA_HOME is what
# PyTorch's cpp_extension, flash-attn, etc. look for.
ENV CUDA_HOME=/usr/local/cuda
ENV PATH="/usr/local/cuda/bin:$PATH"
ENV LD_LIBRARY_PATH="/usr/local/cuda/lib64:/usr/lib/wsl/lib"
