# Headless Fedora dev base images. Two targets:
#   fedora-dev       Fedora toolbox + dev tooling + Homebrew + these dotfiles
#   fedora-dev-cuda  fedora-dev + NVIDIA CUDA toolkit (no driver: under WSL the
#                    driver comes from Windows; on bare metal use the host's)
#
#   podman build --target fedora-dev      -t fedora-dev      containers/fedora-dev
#   podman build --target fedora-dev-cuda -t fedora-dev-cuda containers/fedora-dev
#
# Counterpart of containers/ubuntu-dev-cuda. Same Fedora release as the
# sway-dev image, but without the bootc/ostree layout or any desktop.
ARG FEDORA_VERSION=44
FROM registry.fedoraproject.org/fedora-toolbox:${FEDORA_VERSION} AS fedora-dev

# Dev tooling mirrors the dnf section of the sway-dev recipe. libxcrypt-compat
# is needed by some Homebrew bottles; procps-ng/file/curl by its installer.
RUN --mount=type=cache,target=/var/cache/libdnf5,sharing=locked \
    --mount=type=cache,target=/var/lib/dnf,sharing=locked \
    dnf install -y --setopt=keepcache=1 \
        chezmoi fish zsh git just helix \
        gcc gcc-c++ clang clang-devel cmake make pkgconf-pkg-config openssl-devel \
        curl wget file procps-ng unzip sudo libxcrypt-compat

# Homebrew's installer refuses to run as root, so it (and `brew install`)
# must run as an unprivileged user. Pre-create and own its target prefix
# so the installer doesn't need to shell out to sudo for it.
RUN useradd -m -s /bin/bash linuxbrew && \
    echo "linuxbrew ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/linuxbrew && \
    mkdir -p /home/linuxbrew/.linuxbrew && \
    chown -R linuxbrew:linuxbrew /home/linuxbrew

ENV PATH="/home/linuxbrew/.linuxbrew/bin:/home/linuxbrew/.linuxbrew/sbin:$PATH"
ENV HOMEBREW_NO_AUTO_UPDATE=1
ENV HOMEBREW_NO_ANALYTICS=1

USER linuxbrew
RUN NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

RUN brew install \
    bat bat-extras eza fd fzf jq neovim ripgrep starship zoxide

USER root
RUN curl -fsSL https://pixi.sh/install.sh | bash
RUN GIT_TERMINAL_PROMPT=0 chezmoi init --apply --no-tty --exclude=scripts \
    https://github.com/jesserobertson/dotfiles.git

ENV PATH="/root/.pixi/bin:/root/.local/bin:$PATH"
ENV UV_HTTP_TIMEOUT=300
ENV SHELL=/usr/bin/fish

RUN chsh -s /usr/bin/fish root && \
    mkdir -p /root/.pixi && \
    printf 'detached-environments = "/opt/pixi-envs"\n' > /root/.pixi/config.toml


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
