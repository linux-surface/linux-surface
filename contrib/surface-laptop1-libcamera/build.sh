#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail

if (( $# > 1 )); then
    printf 'Usage: %s [work-directory]\n' "$0" >&2
    exit 2
fi

here=$(cd -- "$(dirname -- "$0")" && pwd)
work=$(realpath -m -- "${1:-${XDG_CACHE_HOME:-$HOME/.cache}/surface-laptop1-libcamera}")
source_dir="$work/libcamera"
build_dir="$work/build"
revision=7ae183f58d7c2ee8643f002560d3a616e2a77726


if [[ ! -e "$source_dir" ]]; then
    mkdir -p -- "$source_dir"
    git -C "$source_dir" init --quiet
    git -C "$source_dir" remote add origin https://gitlab.freedesktop.org/camera/libcamera.git
fi
if [[ ! -d "$source_dir/.git" ]]; then
    printf 'Expected a dedicated libcamera checkout at %s\n' "$source_dir" >&2
    exit 1
fi
if ! git -C "$source_dir" rev-parse --verify --quiet HEAD >/dev/null; then
    git -C "$source_dir" fetch --depth=1 origin "$revision"
    git -C "$source_dir" checkout --detach "$revision"
fi
if [[ $(git -C "$source_dir" rev-parse HEAD) != "$revision" ]]; then
    printf 'Expected libcamera at %s. Choose a fresh work directory.\n' "$revision" >&2
    exit 1
fi
for patch in "$here/libcamera-ipu3-monochrome.patch" "$here/libcamera-ov9734-compatibility.patch"; do
    if ! git -C "$source_dir" apply --reverse --check "$patch" 2>/dev/null; then
        git -C "$source_dir" apply "$patch"
    fi
done

setup=()
if [[ -f "$build_dir/meson-private/coredata.dat" ]]; then
    setup+=(--reconfigure)
fi
meson setup "${setup[@]}" "$build_dir" "$source_dir" \
    -Dpipelines=ipu3 -Dipas=ipu3 -Dcam=enabled -Dgstreamer=enabled \
    -Ddocumentation=disabled -Dqcam=disabled -Dpycamera=disabled \
    -Dlc-compliance=disabled -Dv4l2=disabled -Dtest=false -Dwerror=true
ninja -C "$build_dir" -j "${JOBS:-2}"
printf '\nBuild directory: %s\n' "$build_dir"
