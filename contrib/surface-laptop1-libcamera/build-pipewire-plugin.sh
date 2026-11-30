#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail

if (( $# > 1 )); then
    printf 'Usage: %s [work-directory]\n' "$0" >&2
    exit 2
fi

here=$(cd -- "$(dirname -- "$0")" && pwd)
work=$(realpath -m -- "${1:-${XDG_CACHE_HOME:-$HOME/.cache}/surface-laptop1-libcamera}")
build="$work/build"
source_dir="$work/pipewire-1.0.5"
plugin="$work/spa-plugins/libcamera"
patch="$here/pipewire-1.0.5-gray8.patch"
revision=a2287be601710eea0d073261223ec34b92384c8a

if [[ ! -f "$build/src/libcamera/libcamera.so" ]]; then
    printf 'Build libcamera first in %s\n' "$work" >&2
    exit 1
fi
if [[ ! -e "$source_dir" ]]; then
    git clone --depth=1 --branch 1.0.5 https://github.com/PipeWire/pipewire.git "$source_dir"
fi
if [[ ! -d "$source_dir/.git" || $(git -C "$source_dir" rev-parse HEAD) != "$revision" ]]; then
    printf 'Expected an isolated checkout of PipeWire 1.0.5 at %s\n' "$source_dir" >&2
    exit 1
fi
if ! git -C "$source_dir" apply --reverse --check "$patch" 2>/dev/null; then
    git -C "$source_dir" apply "$patch"
fi

mkdir -p -- "$plugin"
objects=$(mktemp -d "$work/pipewire-objects.XXXXXX")
trap 'rm -rf -- "$objects"' EXIT

# The SPA sources only need the feature-test macro from the generated config.
printf '#define _GNU_SOURCE 1\n' >"$objects/config.h"
src="$source_dir/spa/plugins/libcamera"
common=(-fPIC -O2 "-I$objects" "-I$source_dir/spa/include" -pthread)
camera_cflags=("-I$build/include" "-I$work/libcamera/include")
camera_libs=("-L$build/src/libcamera" "-L$build/src/libcamera/base" -lcamera -lcamera-base -ludev)
cc "${common[@]}" -c "$src/libcamera.c" -o "$objects/libcamera.o"
for name in libcamera-manager libcamera-device libcamera-source; do
    c++ -std=gnu++20 "${common[@]}" "${camera_cflags[@]}" \
        -c "$src/$name.cpp" -o "$objects/$name.o"
done
c++ -shared -o "$objects/libspa-libcamera.so" "$objects/"*.o "${camera_libs[@]}" -pthread \
    "-Wl,-rpath,$build/src/libcamera:$build/src/libcamera/base"
mv -- "$objects/libspa-libcamera.so" "$plugin/"
printf 'Isolated PipeWire plugin: %s\n' "$plugin/libspa-libcamera.so"
