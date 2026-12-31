#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail

if (( $# < 1 || $# > 2 )); then
    printf 'Usage: %s camera-id [work-directory]\n' "$0" >&2
    exit 2
fi

camera=$1
work=$(realpath -m -- "${2:-${XDG_CACHE_HOME:-$HOME/.cache}/surface-laptop1-libcamera}")
plugins="$work/spa-plugins"
if [[ ! -f "$plugins/libcamera/libspa-libcamera.so" ]]; then
    printf 'Build the isolated PipeWire plugin first in %s\n' "$work" >&2
    exit 1
fi

runtime=$(mktemp -d "${TMPDIR:-/tmp}/sl1-pw.XXXXXX")
daemon=
manager=
cleanup() {
    if [[ -n "$manager" ]]; then
        kill "$manager" 2>/dev/null || true
        wait "$manager" 2>/dev/null || true
    fi
    if [[ -n "$daemon" ]]; then
        kill "$daemon" 2>/dev/null || true
        wait "$daemon" 2>/dev/null || true
    fi
    rm -rf -- "$runtime"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

export PIPEWIRE_RUNTIME_DIR="$runtime" PIPEWIRE_REMOTE=pipewire-0
export SPA_PLUGIN_DIR="$plugins:${SPA_PLUGIN_DIR:-/usr/lib/x86_64-linux-gnu/spa-0.2}"
export XDG_STATE_HOME="$runtime/state"
# Omit the Bluetooth component to avoid claiming devices from the desktop session.
sed '/^[[:space:]]*{ name = bluetooth.lua, type = config\/lua }/d' \
    /usr/share/wireplumber/wireplumber.conf >"$runtime/wireplumber.conf"
pipewire >"$work/pipewire-preview.log" 2>&1 &
daemon=$!
for ((attempt = 0; attempt < 30; attempt++)); do
    [[ ! -S "$runtime/pipewire-0" ]] || break
    sleep 0.1
done
if [[ ! -S "$runtime/pipewire-0" ]]; then
    printf 'PipeWire failed to start. See %s/pipewire-preview.log\n' "$work" >&2
    exit 1
fi
dbus-run-session -- wireplumber -c "$runtime/wireplumber.conf" >"$work/wireplumber-preview.log" 2>&1 &
manager=$!

# WirePlumber's generated names may depend on the device. Match the libcamera ID first.
select_node='
import json, sys
for node in json.load(sys.stdin):
    props = node.get("info", {}).get("props") or {}
    if (props.get("media.class") == "Video/Source"
            and props.get("api.libcamera.path") == sys.argv[1]):
        print(props["node.name"])
        break
'
node=
for ((attempt = 0; attempt < 20; attempt++)); do
    node=$(timeout 2 pw-dump 2>/dev/null | /usr/bin/python3 -c "$select_node" "$camera" 2>/dev/null) || node=
    [[ -z "$node" ]] || break
    sleep 0.2
done
if [[ -z "$node" ]]; then
    printf 'PipeWire did not publish %s. See %s/wireplumber-preview.log\n' "$camera" "$work" >&2
    exit 1
fi

printf 'Previewing PipeWire node %s\n' "$node"
gst-launch-1.0 -e pipewiresrc target-object="$node" always-copy=true \
    ! 'video/x-raw,format=GRAY8,width=640,height=480' ! videoconvert ! autovideosink
