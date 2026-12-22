#!/usr/bin/env bats
# dev-shell / dev-layer: check the commands they would run (--dry-run), no container engine needed.

SHELL_BIN="${BATS_TEST_DIRNAME}/../../dot_local/bin/executable_dev-shell"
LAYER_BIN="${BATS_TEST_DIRNAME}/../../dot_local/bin/executable_dev-layer"

setup() {
    export DEVBOX_ENGINE=podman DEVBOX_REGISTRY=reg.example/me
    unset DEVBOX_TOOLS_IMAGE DEVTOOLS_NO_DOTFILES
}

@test "dev-shell: default mounts the tools image into fedora-dev" {
    run bash "$SHELL_BIN" --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"reg.example/me/fedora-dev:latest"* ]]
    # printf %q escapes the commas in the --mount value, so check the pieces
    [[ "$output" == *"type=image"* ]]
    [[ "$output" == *"source=reg.example/me/dev-tools:latest"* ]]
    [[ "$output" == *"target=/home/linuxbrew"* ]]
    [[ "$output" == *":/work"* ]]
    [[ "$output" == *"init.sh"* ]]
}

@test "dev-shell: --gpu picks the CUDA image" {
    # No /dev/dxg or CDI spec on a CI box, so GPU passthrough errors; only the image choice matters here.
    run bash "$SHELL_BIN" --gpu --engine docker --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"fedora-dev-cuda:latest"* ]]
    [[ "$output" == *"--gpus all"* || "$output" == *"/dev/dxg"* || "$output" == *"nvidia.com/gpu=all"* ]]
}

@test "dev-shell: --tools none omits the tools mount and init" {
    run bash "$SHELL_BIN" --tools none --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" != *"type=image"* ]]
    [[ "$output" != *"init.sh"* ]]
}

@test "dev-shell: --tools host bind-mounts the host prefix read-only" {
    d="$(mktemp -d)"
    DEVBOX_HOST_TOOLS_DIR="$d" run bash "$SHELL_BIN" --tools host --dry-run
    rm -rf "$d"
    [ "$status" -eq 0 ]
    [[ "$output" == *":/home/linuxbrew:ro"* ]]
    [[ "$output" != *"type=image"* ]]
}

@test "dev-shell: a command after -- runs under the tools environment" {
    run bash "$SHELL_BIN" --dry-run -- cargo build --release
    [ "$status" -eq 0 ]
    [[ "$output" == *"cargo"* && "$output" == *"build"* && "$output" == *"--release"* ]]
    [[ "$output" == *"init.sh"* ]]
}

@test "dev-shell: --image overrides the base" {
    run bash "$SHELL_BIN" -i ubuntu:24.04 --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"ubuntu:24.04"* ]]
    [[ "$output" != *"fedora-dev"* ]]
}

@test "dev-shell: rejects unknown options and bad --tools" {
    run bash "$SHELL_BIN" --bogus
    [ "$status" -ne 0 ]
    run bash "$SHELL_BIN" --tools wat --dry-run
    [ "$status" -ne 0 ]
}

@test "dev-layer: Containerfile copies the tools layer onto the base" {
    run bash "$LAYER_BIN" fedora-dev-cuda --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"FROM reg.example/me/dev-tools:latest AS tools"* ]]
    [[ "$output" == *"FROM reg.example/me/fedora-dev-cuda:latest"* ]]
    [[ "$output" == *"COPY --from=tools / /home/linuxbrew/"* ]]
    [[ "$output" == *"/etc/profile.d/devtools.sh"* ]]
}

@test "dev-layer: requires a base image" {
    run bash "$LAYER_BIN" --dry-run
    [ "$status" -ne 0 ]
}
