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
| `fedora-dev-cuda` | `fedora-dev/Dockerfile` (`--target fedora-dev-cuda`) | `fedora-dev` | Adds `cuda-toolkit-13-5` from NVIDIA's Fedora repo |

All run as root with fish as the login shell, with Homebrew in `/home/linuxbrew/.linuxbrew`.

The old `ghcr.io/jesserobertson/cuda-dev` package is no longer updated.
New packages on ghcr default to private: make them public in the package settings, or
`podman login ghcr.io` before pulling.

## Building locally

```fish
podman build --target fedora-dev      -t fedora-dev      containers/fedora-dev   # ~3 GB
podman build --target fedora-dev-cuda -t fedora-dev-cuda containers/fedora-dev   # ~12 GB, 20+ min cold
podman build -t ubuntu-dev-cuda containers/ubuntu-dev-cuda
```

## CUDA notes

- **Toolkit only, never the driver.** Under WSL2 the Windows driver provides `libcuda.so`
  (mounted at `/usr/lib/wsl/lib`, already on `LD_LIBRARY_PATH`). Installing `cuda` or
  `nvidia-driver*` packages in the image would shadow it.
- NVIDIA's Fedora 44 repo carries CUDA 13.x only (13.5 at the time of writing). Pick another
  with the `CUDA_VERSION` build arg, the dnf suffix: `--build-arg CUDA_VERSION=13-4`. For
  older CUDA (12.x), use `ubuntu-dev-cuda`.
- `cuda-toolkit` is the full meta-package and is large. If size matters, install a subset
  (`cuda-nvcc-*`, `cuda-cudart-devel-*`, `libcublas-devel-*`, ...) instead.
- Checked: `nvcc` 13.5 compiles a kernel with the image's gcc 16.2. GPU execution can only
  be tested on a machine with an NVIDIA GPU (e.g. WSL2 on a Windows box).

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
