# Dev container images

Built by `.github/workflows/build-dev-images.yml` and pushed to
`ghcr.io/jesserobertson/<name>` on changes to `containers/**` or the dotfiles.

The design: **small immutable bases, with the tooling layered on when you want it.** Most of what
you reach for (fish, helix, neovim, ripgrep, the dotfiles) is distro-independent, so it lives in one
`dev-tools` image instead of being baked into every base. Rust work mostly doesn't need a container
at all (it's just a binary); these images are for the GPU/deep-learning toolchain, WSL and CI.

| Image | Dockerfile | Size | Notes |
|-------|-----------|------|-------|
| `dev-tools` | `dev-tools/Dockerfile` (build from the repo root) | ~0.85 GB | `FROM scratch`. Its root is the content of `/home/linuxbrew`: `.linuxbrew/` (Homebrew + tools), `devtools/init.sh`, `devtools/dotfiles/` (snapshot of this repo). |
| `fedora-dev` | `fedora-dev/Dockerfile` (`--target fedora-dev`) | ~1 GB | Plain `fedora:44` + gcc/clang/cmake/git etc. No fish, no editors, no dotfiles. |
| `fedora-dev-cuda` | `fedora-dev/Dockerfile` (`--target fedora-dev-cuda`) | ~5 GB | `fedora-dev` + a slim CUDA 13.5 dev toolkit (see below). |
| `ubuntu-dev-cuda` | `ubuntu-dev-cuda/Dockerfile` | | `nvidia/cuda:<ver>-devel-ubuntu24.04`, tooling baked in the old way. Renamed from `cuda-dev` in Dec 2026. |

The old `ghcr.io/jesserobertson/cuda-dev` package is no longer updated. New packages on ghcr
default to private: make them public in the package settings, or `podman login ghcr.io` first.

## Layering the tools

Homebrew hard-codes its prefix, so the layer has to end up at `/home/linuxbrew`. Two ways to get it there,
both wrapped by scripts that chezmoi installs to `~/.local/bin` (not on Windows):

**`dev-shell`: mount at run time** (the base stays untouched and small):

```fish
dev-shell                    # fedora-dev + tools (read-only mount), $PWD at /work, drops into fish
dev-shell --gpu              # fedora-dev-cuda, GPU passed through
dev-shell -i ubuntu:24.04    # any glibc base
dev-shell --tools host       # bind-mount this machine's /home/linuxbrew instead of the image
dev-shell --tools none       # no tools
dev-shell -n                 # print the podman command instead of running it
dev-shell -- cargo build     # run a command in the tools environment
```

It's `podman run --mount type=image,source=dev-tools,target=/home/linuxbrew ...`, so the tools
are read-only and shared. On first use `init.sh` puts the tools on `PATH` and copies the dotfiles
snapshot to `~/.local/share/chezmoi` and applies it (no network, no `run_` scripts; set
`DEVTOOLS_NO_DOTFILES=1` to skip). Files written to `/work` stay yours under rootless podman.

**`dev-layer`: bake it in** (one self-contained image, e.g. to import into WSL or share):

```fish
dev-layer fedora-dev-cuda               # -> localhost/fedora-dev-cuda-tools:latest
dev-layer ubuntu:24.04 -t my/ubuntu-dev
dev-layer fedora-dev -n                 # print the Containerfile
```

That's `COPY --from=dev-tools / /home/linuxbrew/` plus a profile hook, nothing more. Needs only glibc
(Homebrew's bottles target an old glibc), so it works on Ubuntu and Fedora alike.

Limits: the mounted layer is read-only and has Homebrew's git history stripped (saves 150 MB), so
`brew install`/`brew update` inside won't work. Add a tool to the
`TOOLS` list in `dev-tools/Dockerfile` and rebuild, or bake with `dev-layer` and install in the derived
image. Files in the layer are owned by uid 1000 (read-only for everyone else). `--gpu` passthrough and
`type=image` on Docker are untested here; `--mount type=image` needs Docker 28+ or podman 4+.

## Building locally

```fish
podman build -f containers/dev-tools/Dockerfile -t dev-tools .                   # from the repo root; ~15 min cold
podman build --target fedora-dev      -t fedora-dev      containers/fedora-dev   # ~1 GB
podman build --target fedora-dev-cuda -t fedora-dev-cuda containers/fedora-dev   # ~5 GB, ~20 min cold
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
  hooks, and `cuobjdump`/`nvdisasm`/`compute-sanitizer`. That is ~4.3 GB of CUDA on top of the ~1 GB
  base (image ~5.3 GB; the full toolkit would make it roughly 10 GB). Left out: Nsight Systems/Compute (~2.7 GB),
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

WSL imports a rootfs tarball, so bake the tools in first (`dev-layer` needs a Linux shell with
podman, e.g. an existing WSL distro; it isn't installed on Windows itself), then export and import
(PowerShell for the last steps):

```sh
# in any Linux/WSL shell with podman and the dotfiles applied
dev-layer fedora-dev-cuda -t localhost/fedora-dev-cuda-tools        # fedora-dev-cuda + dev-tools
podman create --name tmp localhost/fedora-dev-cuda-tools
podman export tmp -o fedora-dev-cuda.tar && podman rm tmp
```
```powershell
wsl --import fedora-dev-cuda C:\WSL\fedora-dev-cuda .\fedora-dev-cuda.tar
wsl -d fedora-dev-cuda
```

Inside, `. /home/linuxbrew/devtools/init.sh` (a login shell does it via `/etc/profile.d`) puts the tools on
`PATH` and applies the dotfiles on first use. Prefer to keep the distro small? Import plain
`fedora-dev-cuda` and mount the tools from a container instead (`dev-shell --gpu`).

Untested so far: I could build the images and compile CUDA code, but not run `wsl --import`
or see the GPU from inside it. Things to check when first trying it: `nvidia-smi` works
(it comes from the Windows driver, mounted under `/usr/lib/wsl/lib`), and whether you want an
`/etc/wsl.conf` to enable systemd or set a non-root default user.
