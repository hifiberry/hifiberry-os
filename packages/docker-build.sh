#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

DEBIAN_RELEASE="${DEBIAN_RELEASE:-trixie}"
case "$DEBIAN_RELEASE" in
    ''|*[!a-z0-9-]*)
        echo "ERROR: Invalid DEBIAN_RELEASE '$DEBIAN_RELEASE'"
        exit 1
        ;;
esac

if [ -z "${CONTAINER_TOOL:-}" ]; then
    if command -v docker >/dev/null 2>&1; then
        CONTAINER_TOOL=docker
    elif command -v podman >/dev/null 2>&1; then
        CONTAINER_TOOL=podman
    else
        echo "ERROR: Neither docker nor podman found (set CONTAINER_TOOL to override)"
        exit 1
    fi
fi
if ! command -v "$CONTAINER_TOOL" >/dev/null 2>&1; then
    echo "ERROR: Container tool '$CONTAINER_TOOL' not found"
    exit 1
fi

IMAGE_NAME="hifiberryos-builder-${DEBIAN_RELEASE}"
CONTAINER_NAME="hifiberryos-build-${DEBIAN_RELEASE}"
CHROOT_VOLUME="hifiberryos-sbuild-cache"

usage() {
    echo "Usage: $0 [OPTIONS] <package|all> [package2 ...]"
    echo
    echo "Build HiFiBerryOS packages in a ${CONTAINER_TOOL} container."
    echo
    echo "Environment:"
    echo "  DEBIAN_RELEASE    Debian release to build for (default: trixie)"
    echo "  CONTAINER_TOOL    Container tool to use (default: auto-detect docker/podman)"
    echo
    echo "Options:"
    echo "  --clean       Clean and rebuild (remove existing .deb files first)"
    echo "  --rebuild-image  Force rebuild of the container image"
    echo "  --shell       Open a shell in the build container"
    echo "  --stop        Stop and remove the build container"
    echo
    echo "Examples:"
    echo "  $0 eeprom                Build a single package"
    echo "  $0 eeprom mpd webui      Build multiple packages"
    echo "  $0 all                   Build all packages"
    echo "  $0 --clean all           Clean and rebuild all packages"
    echo "  $0 --shell               Open a shell in the container"
    echo "  DEBIAN_RELEASE=testing $0 --clean squeezelite"
    exit 1
}

# Parse options
CLEAN_MODE=false
REBUILD_IMAGE=false
SHELL_MODE=false
STOP_MODE=false
PACKAGES=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        --clean)
            CLEAN_MODE=true
            shift
            ;;
        --rebuild-image)
            REBUILD_IMAGE=true
            shift
            ;;
        --shell)
            SHELL_MODE=true
            shift
            ;;
        --stop)
            STOP_MODE=true
            shift
            ;;
        -h|--help)
            usage
            ;;
        *)
            PACKAGES+=("$1")
            shift
            ;;
    esac
done

# --- Stop mode ---
if [ "$STOP_MODE" = true ]; then
    echo "Stopping build container..."
    "$CONTAINER_TOOL" rm -f "$CONTAINER_NAME" 2>/dev/null || true
    echo "Done."
    exit 0
fi

# --- Ensure container image exists ---
ensure_image() {
    if [ "$REBUILD_IMAGE" = true ] || ! "$CONTAINER_TOOL" image inspect "$IMAGE_NAME" &>/dev/null; then
        echo "Building container image '$IMAGE_NAME' for Debian $DEBIAN_RELEASE..."
        "$CONTAINER_TOOL" build --build-arg "DEBIAN_RELEASE=$DEBIAN_RELEASE" -t "$IMAGE_NAME" "$SCRIPT_DIR"
        "$CONTAINER_TOOL" rm -f "$CONTAINER_NAME" 2>/dev/null || true
    fi
}

# --- Ensure container is running ---
ensure_container() {
    local -a USERNS_ARGS=()
    local VOLUME_MOUNT="$CHROOT_VOLUME:/home/builder/.cache/sbuild"
    local NEEDS_RECREATE=false
    local USE_USERNS=false
    if [ "$(basename "$CONTAINER_TOOL")" = "podman" ] && [ "$(id -u)" -ne 0 ]; then
        # Rootless podman maps container root to the host user; keep the image's
        # builder user mapped to the host user so it owns the mounted repo.
        USERNS_ARGS=(--userns=keep-id --label hifiberryos.userns=keep-id)
        VOLUME_MOUNT="${VOLUME_MOUNT}:U"
        USE_USERNS=true
    fi

    if "$CONTAINER_TOOL" inspect "$CONTAINER_NAME" &>/dev/null; then
        if [ "$USE_USERNS" = true ] &&
           [ "$("$CONTAINER_TOOL" inspect -f '{{index .Config.Labels "hifiberryos.userns"}}' "$CONTAINER_NAME")" != "keep-id" ]; then
            NEEDS_RECREATE=true
        fi
    fi
    if [ "$NEEDS_RECREATE" = true ]; then
        "$CONTAINER_TOOL" rm -f "$CONTAINER_NAME" >/dev/null
    fi

    if "$CONTAINER_TOOL" inspect "$CONTAINER_NAME" &>/dev/null; then
        # Container exists — make sure it's running
        if [ "$("$CONTAINER_TOOL" inspect -f '{{.State.Running}}' "$CONTAINER_NAME")" != "true" ]; then
            "$CONTAINER_TOOL" start "$CONTAINER_NAME" >/dev/null
        fi
    else
        # Create persistent container with project mounted and sbuild cache volume
        "$CONTAINER_TOOL" run -d \
            --name "$CONTAINER_NAME" \
            ${USERNS_ARGS[@]+"${USERNS_ARGS[@]}"} \
            --privileged \
            -v "$PROJECT_DIR:/work" \
            -v "$VOLUME_MOUNT" \
            "$IMAGE_NAME" \
            sleep infinity >/dev/null
    fi
}

# --- Run command in container ---
run_in_container() {
    # Use -it only when stdin is a terminal (interactive use)
    local -a TTY_FLAGS=()
    if [ -t 0 ]; then
        TTY_FLAGS=(-it)
    fi
    "$CONTAINER_TOOL" exec ${TTY_FLAGS[@]+"${TTY_FLAGS[@]}"} "$CONTAINER_NAME" "$@"
}

# --- Run package cross-build hook in the main container ---
run_cross_build() {
    local pkg="$1"
    run_in_container bash -c '
        set -e
        export CC=aarch64-linux-gnu-gcc
        export CXX=aarch64-linux-gnu-g++
        export DEB_BUILD_OPTIONS=nostrip
        export DIST="$2"
        CROSS_BIN=$(mktemp -d)
        trap "rm -rf \"$CROSS_BIN\"" EXIT
        ln -s /usr/bin/aarch64-linux-gnu-strip "$CROSS_BIN/strip"
        export PATH="$CROSS_BIN:$PATH"
        cd "/work/packages/$1"
        bash ./cross-build.sh
    ' _ "$pkg" "$DEBIAN_RELEASE"
}

# --- Shell mode ---
if [ "$SHELL_MODE" = true ]; then
    ensure_image
    ensure_container
    run_in_container bash
    exit 0
fi

# Need at least one package
if [ ${#PACKAGES[@]} -eq 0 ]; then
    usage
fi

# --- Resolve "all" to list of packages ---
if [ "${PACKAGES[0]}" = "all" ]; then
    PACKAGES=()
    for dir in "$SCRIPT_DIR"/*/; do
        if [ -f "$dir/build.sh" ]; then
            PACKAGES+=("$(basename "$dir")")
        fi
    done
    echo "Building all packages: ${PACKAGES[*]}"
fi

# --- Validate packages exist ---
for pkg in "${PACKAGES[@]}"; do
    if [ ! -f "$SCRIPT_DIR/$pkg/build.sh" ]; then
        echo "ERROR: No build.sh found for package '$pkg'"
        exit 1
    fi
done

ensure_image
ensure_container

# --- Only set up sbuild if at least one package is not a cross-build package ---
NEEDS_SBUILD=false
for pkg in "${PACKAGES[@]}"; do
    if [ ! -f "$SCRIPT_DIR/$pkg/cross-build.sh" ]; then
        NEEDS_SBUILD=true
    fi
done

if [ "$NEEDS_SBUILD" = true ]; then
    # --- Create the sbuild chroot if it doesn't exist yet ---
    run_in_container bash -c '
        DIST="$1"
        CHROOT="/home/builder/.cache/sbuild/${DIST}-arm64-hifiberry.tar.zst"
        if [ ! -f "$CHROOT" ]; then
            echo "Creating sbuild chroot for $DIST (one-time setup)..."
            /work/scripts/create-chroot --arch arm64 --dist "$DIST"
        else
            echo "sbuild chroot already cached."
        fi
    ' _ "$DEBIAN_RELEASE"

    # --- Generate the sbuild cross-compile wrapper for the selected release ---
    run_in_container bash -c '
        /work/scripts/enable-cross-compile --arch arm64 --dist "$1"
    ' _ "$DEBIAN_RELEASE"
fi

# --- Build each package ---
FAILED=()
SUCCEEDED=()

for pkg in "${PACKAGES[@]}"; do
    echo
    echo "========================================"
    echo "  Building: $pkg"
    echo "========================================"
    echo

    if [ "$CLEAN_MODE" = true ]; then
        # Run clean.sh if it exists
        run_in_container bash -c '
            cd "/work/packages/$1"
            if [ -f clean.sh ]; then
                bash ./clean.sh
            fi
            rm -f ./*.deb 2>/dev/null || true
        ' _ "$pkg" || true
    else
        # Skip if .deb files already exist
        if ls "$SCRIPT_DIR/$pkg/"*.deb 1>/dev/null 2>&1; then
            echo "Package '$pkg' already has .deb files. Skipping (use --clean to force rebuild)."
            SUCCEEDED+=("$pkg (cached)")
            continue
        fi
    fi

    if [ -f "$SCRIPT_DIR/$pkg/cross-build.sh" ]; then
        if run_cross_build "$pkg"; then
            SUCCEEDED+=("$pkg")
        else
            echo "FAILED: $pkg"
            FAILED+=("$pkg")
        fi
    else
        if run_in_container bash -c '
            cd "/work/packages/$1"
            export DIST="$2"
            bash ./build.sh
        ' _ "$pkg" "$DEBIAN_RELEASE"; then
            SUCCEEDED+=("$pkg")
        else
            echo "FAILED: $pkg"
            FAILED+=("$pkg")
        fi
    fi
done

# --- Summary ---
echo
echo "========================================"
echo "  Build Summary"
echo "========================================"
if [ ${#SUCCEEDED[@]} -gt 0 ]; then
    echo "  Succeeded: ${SUCCEEDED[*]}"
fi
if [ ${#FAILED[@]} -gt 0 ]; then
    echo "  FAILED:    ${FAILED[*]}"
    exit 1
fi
echo "  All builds completed successfully."
