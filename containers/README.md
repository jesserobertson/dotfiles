# Dev container images

Built by `.github/workflows/build-dev-images.yml` and pushed to
`ghcr.io/jesserobertson/<name>` on changes to `containers/**` or the dotfiles they
apply (`dot_config/**`, `dot_bashrc.tmpl`, `dot_gitconfig.tmpl`). Each image runs
`chezmoi init --apply --exclude=scripts` from this repo's `main`, so it has the dotfiles but not the
heavyweight `run_` install scripts.

| Image | Dockerfile | Base | Notes |
|-------|-----------|------|-------|
| `ubuntu-dev-cuda` | `ubuntu-dev-cuda/Dockerfile` | `nvidia/cuda:<ver>-devel-ubuntu24.04` | Renamed from `cuda-dev` in Dec 2026 |
| `fedora-dev` | `fedora-dev/Dockerfile` (`--target fedora-dev`) | `fedora-toolbox:44` | Headless; same dev tooling as the [sway-dev](https://github.com/jesserobertson/sway-dev) image, without the desktop or bootc layout |
| `fedora-dev-cuda` | `fedora-dev/Dockerfile` (`--target fedora-dev-cuda`) | `fedora-dev` | Adds a deep-learning-development subset of CUDA 13.5 from NVIDIA's Fedora repo (7.6 GB image) |

All run as root with fish as the login shell, with Homebrew in `/home/linuxbrew/.linuxbrew`.

The old `ghcr.io/jesserobertson/cuda-dev` package is no longer updated.
New packages on ghcr default to private: make them public in the package settings, or
`podman login ghcr.io` before pulling.

## Building locally

```fish
podman build --target fedora-dev      -t fedora-dev      containers/fedora-dev   # ~3 GB
podman build --target fedora-dev-cuda -t fedora-dev-cuda containers/fedora-dev   # ~7.6 GB, ~20 min cold
podman build -t ubuntu-dev-cuda containers/ubuntu-dev-cuda
```

## CUDA notes

- **Toolkit only, never the driver.** Under WSL2 the Windows driver provides `libcuda.so`
  (mounted at `/usr/lib/wsl/lib`, already on `LD_LIBRARY_PATH`). Installing `cuda` or
  `nvidia-driver*` packages in the image would shadow it.
- NVIDIA's Fedora 44 repo carries CUDA 13.x only (13.5 at the time of writing). Pick another
  with the `CUDA_VERSION` build arg, the dnf suffix: `--build-arg CUDA_VERSION=13-4`. For
  older CUDA (12.x), use `ubuntu-dev-cuda`.
- **Slim by default.** `fedora-dev-cuda` installs a deep-learning *development* subset rather than the
  `cuda-toolkit` meta-package: `nvcc`, runtime/driver/NVRTC/NVML/profiler-API headers, the
  cuBLAS/cuSPARSE/cuSOLVER/cuFFT/cuRAND/nvJitLink dev packages, CUPTI and NVTX for profiling
  hooks, and `cuobjdump`/`nvdisasm`/`compute-sanitizer`. That is ~4.3 GB of CUDA on top of the 3.3 GB
  base (image 7.6 GB; the full toolkit makes it 12.5 GB). Left out: Nsight Systems/Compute (~2.7 GB),
  NPP (~1.5 GB), GPUDirect Storage, `cuda-gdb`. Need them? Either
  `--build-arg CUDA_PACKAGES=cuda-toolkit` for everything, or `dnf install nsight-systems-13-5` in a
  running container.
- **cuDNN and NCCL aren't in NVIDIA's Fedora repo.** PyTorch and JAX wheels bundle their own, which
  is what you want for training anyway. Building something against system cuDNN/NCCL needs them added.
- Two checks live next to the Dockerfile; neither needs a GPU, since nothing runs on a device:
  - `check-cuda.sh` (seconds, run in CI): `nvcc` builds for sm_80/90/120, cub/thrust/libcu++/FP8/bf16
    headers compile, every library DL stacks link against links, `g++` + cudart links, and no driver
    package is installed.
  - `check-torch-ext.sh` (~11 min, downloads PyTorch; run it by hand after changing the package list):
    builds and imports a PyTorch CUDA extension with the image's `nvcc`.
  Both passed on the slim image. `nvcc` 13.5 works with the image's gcc 16.2, and PyTorch's `cu130`
  index currently resolves to a CUDA 13.2 build, which builds fine against `nvcc` 13.5 (minor mismatch).
- GPU execution itself can only be tested on a machine with an NVIDIA GPU (e.g. WSL2 on a Windows box).

## Using them in WSL2

Export the image to a tarball and import it as a distro (PowerShell):

```powershell
podman pull ghcr.io/jesserobertson/fedora-dev-cuda:latest
podman create --name tmp ghcr.io/jesserobertson/fedora-dev-cuda:latest
podman export tmp -o fedora-dev-cuda.tar
podman rm tmp
wsl --import fedora-dev-cuda C:\WSL\fedora-dev-cuda .\fedora-dev-cuda.tar
wsl -d fedora-dev-cuda
```

Untested so far: I could build the images and compile CUDA code, but not run `wsl --import`
or see the GPU from inside it. Things to check when first trying it: `nvidia-smi` works
(it comes from the Windows driver, mounted under `/usr/lib/wsl/lib`), and whether you want an
`/etc/wsl.conf` to enable systemd or set a non-root default user.
