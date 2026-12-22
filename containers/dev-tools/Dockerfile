# syntax=docker/dockerfile:1
#
# dev-tools: the standard dev tooling as a self-contained layer, independent of
# any particular distro image. The image's ROOT is the content of /home/linuxbrew:
#   /.linuxbrew/          Homebrew + the tools below (bat, fish, helix, neovim, ripgrep, ...)
#   /devtools/init.sh     source it to put the tools on PATH and apply the dotfiles
#   /devtools/dotfiles/   snapshot of this repo (chezmoi source) from build time
#
# Homebrew hard-codes its prefix, so it must end up at /home/linuxbrew. Mount this
# image's root there (podman run --mount type=image,source=dev-tools,target=/home/linuxbrew;
# see dot_local/bin/dev-shell) or copy it in (COPY --from=dev-tools / /home/linuxbrew/;
# see dot_local/bin/dev-layer).
#
# Build from the REPO ROOT (the dotfiles snapshot comes from the build context):
#   podman build -f containers/dev-tools/Dockerfile -t dev-tools .
ARG FEDORA_VERSION=44

FROM registry.fedoraproject.org/fedora:${FEDORA_VERSION} AS build

RUN dnf install -y --setopt=install_weak_deps=False \
        curl file git gcc procps-ng sudo libxcrypt-compat glibc-langpack-en && \
    dnf clean all

# Homebrew's installer refuses to run as root; pre-own its prefix so it needn't sudo.
# uid 1000 so the layer's files line up with a typical first user.
RUN useradd -m -u 1000 -s /bin/bash linuxbrew && \
    echo "linuxbrew ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/linuxbrew && \
    mkdir -p /home/linuxbrew/.linuxbrew && \
    chown -R linuxbrew:linuxbrew /home/linuxbrew

ENV PATH="/home/linuxbrew/.linuxbrew/bin:/home/linuxbrew/.linuxbrew/sbin:$PATH"
ENV HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_ENV_HINTS=1

USER linuxbrew
RUN NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

ARG TOOLS="bat bat-extras chezmoi direnv eza fd fish fisher fzf gh git-delta helix jq just neovim pixi ripgrep starship tig tmux zoxide"
# One layer: install, then drop download caches. (The gc is a leftover; Homebrew's
# .git is removed outright in a later step.)
RUN brew install ${TOOLS} && \
    brew cleanup --prune=all -s && \
    rm -rf "$HOME/.cache" && \
    git -C "$(brew --repo)" gc --prune=now -q

USER root
# Homebrew's own git history is 150 MB and only matters for `brew update`/`brew install`,
# which this read-only tools layer isn't for. brew list / the tools themselves work without it.
RUN rm -rf /home/linuxbrew/.linuxbrew/Homebrew/.git

# Snapshot of this repo as the chezmoi source (from the build context). COPY rather
# than a bind mount: it works the same under podman (SELinux) and buildx.
COPY . /snapshot-src
RUN mkdir -p /home/linuxbrew/devtools/dotfiles && \
    tar -C /snapshot-src --exclude=.git --exclude=containers --exclude=tests --exclude=.github -cf - . \
        | tar -C /home/linuxbrew/devtools/dotfiles -xf - && \
    install -m 0644 /snapshot-src/containers/dev-tools/init.sh /home/linuxbrew/devtools/init.sh && \
    chown -R linuxbrew:linuxbrew /home/linuxbrew/devtools && \
    rm -rf /snapshot-src


FROM scratch AS dev-tools
COPY --from=build /home/linuxbrew/ /
LABEL org.opencontainers.image.description="Dev tooling layer: Homebrew prefix + tools + dotfiles snapshot. Mount its root (or COPY it) at /home/linuxbrew."
