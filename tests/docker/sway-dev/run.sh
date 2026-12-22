#!/bin/bash
# Runs INSIDE ghcr.io/jesserobertson/sway-dev (the image behind my daily-driver
# Fedora Sway Atomic install): bootstrap the dotfiles, then run the bats tests.
#
# The container runs as root, but Homebrew refuses to run as root, so this
# creates an unprivileged user and does the real work as that user.
#
# Expects the dotfiles checkout mounted at /dotfiles-source (read-only is fine).
# Optional: mount a persistent dir at /home/linuxbrew/.linuxbrew to cache Homebrew.
#   CI_UID  uid for the unprivileged user (match the host runner's uid so a
#           bind-mounted cache stays writable). Default 1001.
set -euo pipefail

CI_UID="${CI_UID:-1001}"

useradd -m -u "$CI_UID" -s /bin/bash ci
echo "ci ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/ci

# Pre-own Homebrew's prefix so its installer needn't sudo for it. On an atomic
# image /home is a symlink to /var/home; the path below resolves through it.
mkdir -p /home/linuxbrew/.linuxbrew
chown ci:ci /home/linuxbrew
if [ "$(stat -c %u /home/linuxbrew/.linuxbrew)" != "$CI_UID" ]; then
    chown -R ci:ci /home/linuxbrew/.linuxbrew
fi

# The image's /var is empty. Homebrew's Linux sandbox needs a writable /var/tmp
# for post-install steps; without it e.g. ca-certificates' post_install fails
# silently, brewed git/curl end up with no CA bundle and the next `brew update`
# dies with "SSL certificate problem". A real install has /var/tmp already.
install -d -m 1777 /var/tmp

# packages/brewfile.tmpl treats /.dockerenv as "this is a container" (skips
# heavy packages and GUI apps); podman doesn't create it, so mimic Docker.
touch /.dockerenv

# bats (not packaged in the image; same install as the Ubuntu job). On an atomic
# image /usr/local is a symlink to /var/usrlocal, which doesn't exist in a
# container, so create the target first.
mkdir -p "$(readlink -f /usr/local)"
git clone --depth 1 https://github.com/bats-core/bats-core.git /tmp/bats-core
/tmp/bats-core/install.sh /usr/local
git clone --depth 1 https://github.com/bats-core/bats-support.git /usr/local/lib/bats-support
git clone --depth 1 https://github.com/bats-core/bats-assert.git /usr/local/lib/bats-assert

cd /
exec runuser -u ci -- env \
    HOME=/home/ci \
    CI=true GITHUB_ACTIONS=true HOMEBREW_SKIP_HEAVY=true \
    DOTFILES_SOURCE=/dotfiles-source \
    BOOTSTRAP_TIMEOUT="${BOOTSTRAP_TIMEOUT:-900}" \
    bash -c '
        set -euo pipefail
        bash /dotfiles-source/tests/docker/ubuntu/test-bootstrap.sh
        eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"
        cd /dotfiles-source
        bats tests/bats/install.bats tests/bats/shell-env.bats tests/bats/fish.bats tests/bats/dev-shell.bats
    '
