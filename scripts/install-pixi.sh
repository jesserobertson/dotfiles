#!/usr/bin/env bash
set -euo pipefail

# On a first apply this runs before the shell has picked up env.sh, so PIXI_HOME can be
# unset and pixi would fall back to its own default. Same default as .chezmoi.toml.tmpl.
export PIXI_HOME="${PIXI_HOME:-$HOME/.local/share/pixi}"

if ! command -v pixi &>/dev/null; then
    echo "Error: pixi is not installed. Run 'make prereqs' first, then install pixi via brew: brew install pixi" >&2
    exit 1
fi

# Python development environment
pixi global install --environment python python uv ruff mypy

# HTTP utilities (library env, no exposed binaries)
pixi global install --environment requests \
  requests
