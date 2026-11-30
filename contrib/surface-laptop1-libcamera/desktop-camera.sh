#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail

if (( $# < 1 || $# > 2 )) || [[ $1 != install && $1 != uninstall ]]; then
    printf 'Usage: %s install|uninstall [work-directory]\n' "$0" >&2
    exit 2
fi
if (( EUID == 0 )); then
    printf 'Run this as the logged-in desktop user.\n' >&2
    exit 1
fi

action=$1
here=$(cd -- "$(dirname -- "$0")" && pwd)
work=$(realpath -m -- "${2:-${XDG_DATA_HOME:-$HOME/.local/share}/surface-laptop1-libcamera}")
config_home=${XDG_CONFIG_HOME:-$HOME/.config}
pipewire_dropin="$config_home/systemd/user/pipewire.service.d/85-surface-laptop1-camera.conf"
wireplumber_dropin="$config_home/systemd/user/wireplumber.service.d/85-surface-laptop1-camera.conf"
wireplumber_rule="$config_home/wireplumber/main.lua.d/85-surface-laptop1-camera.lua"
owner='Managed by surface-laptop1-libcamera'
camera='\_SB_.PCI0.I2C2.CAM3'
files=("$pipewire_dropin" "$wireplumber_dropin" "$wireplumber_rule")

for file in "${files[@]}"; do
    if [[ -L "$file" || ( -e "$file" && $(head -n 1 "$file") != *"$owner" ) ]]; then
        printf 'Existing configuration belongs to another installation: %s\n' "$file" >&2
        exit 1
    fi
done
restart_session() {
    systemctl --user daemon-reload
    systemctl --user restart pipewire.service wireplumber.service
}

if [[ "$action" == uninstall ]]; then
    if [[ ! -e "$pipewire_dropin" && ! -e "$wireplumber_dropin" && ! -e "$wireplumber_rule" ]]; then
        printf 'Camera integration is already removed.\n'
        exit 0
    fi
    rm -f -- "${files[@]}"
    restart_session
    printf 'Removed camera integration. Build files are under %s.\n' "$work"
    exit 0
fi

# This build targets Ubuntu 24.04's PipeWire 1.0 and WirePlumber 0.4 ABI.
if [[ $(uname -m) != x86_64 || $(cat /sys/class/dmi/id/product_name) != 'Surface Laptop' ||
      $(lsb_release -rs) != 24.04 ]] ||
    ! dpkg-query -W -f='${Version}\n' pipewire | grep -q '^1\.0\.' ||
    ! dpkg-query -W -f='${Version}\n' wireplumber | grep -q '^0\.4\.'; then
    printf 'This installer supports Surface Laptop 1 on Ubuntu 24.04 with its standard PipeWire and WirePlumber.\n' >&2
    exit 1
fi
if [[ ! "$work" =~ ^/[a-zA-Z0-9_./-]+$ ]]; then
    printf 'Choose a work directory without spaces or special characters.\n' >&2
    exit 1
fi

systemctl --user is-active --quiet pipewire.service
systemctl --user is-active --quiet wireplumber.service
"$here/build.sh" "$work"
"$here/build-pipewire-plugin.sh" "$work"
# The camera monitor itself keeps the media nodes open after installation.
pipewire_pid=$(systemctl --user show -p MainPID --value pipewire.service)
wireplumber_pid=$(systemctl --user show -p MainPID --value wireplumber.service)
read -r -a holders <<< "$(fuser /dev/media* 2>/dev/null || true)"
for pid in "${holders[@]}"; do
    if [[ "$pid" != "$pipewire_pid" && "$pid" != "$wireplumber_pid" ]]; then
        printf 'Close any application using the camera before installing.\n' >&2
        exit 1
    fi
done
listing=$("$work/build/src/apps/cam/cam" --list 2>"$work/camera-probe.log")
if [[ "$listing" != *"($camera)"* ]]; then
    printf 'Could not find an available OV7251. Close camera applications and check %s/camera-probe.log.\n' "$work" >&2
    exit 1
fi

backup=$(mktemp -d)
for i in "${!files[@]}"; do
    if [[ -f "${files[i]}" ]]; then
        cp -- "${files[i]}" "$backup/$i"
    fi
done
install_succeeded=false
cleanup() {
    local status=$?
    trap - EXIT
    if [[ "$install_succeeded" == false ]]; then
        for i in "${!files[@]}"; do
            if [[ -f "$backup/$i" ]]; then
                cp -- "$backup/$i" "${files[i]}" || status=1
            else
                rm -f -- "${files[i]}" || status=1
            fi
        done
        restart_session || status=1
    fi
    rm -rf -- "$backup"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

install -d -- "$(dirname -- "$pipewire_dropin")" "$(dirname -- "$wireplumber_dropin")" "$(dirname -- "$wireplumber_rule")"
for file in "$pipewire_dropin" "$wireplumber_dropin"; do
    printf '# %s\n[Service]\nEnvironment="SPA_PLUGIN_DIR=%s/spa-plugins:/usr/lib/x86_64-linux-gnu/spa-0.2"\n' "$owner" "$work" >"$file"
done

cat >"$wireplumber_rule" <<'LUA'
-- Managed by surface-laptop1-libcamera
table.insert(libcamera_monitor.rules, {
  matches = { { { "node.name", "equals", "libcamera_input.__SB_.PCI0.I2C2.CAM3" } } },
  apply_properties = {
    ["node.description"] = "Surface Laptop 1 Infrared Camera",
    ["node.nick"] = "Surface Laptop 1 Infrared Camera",
    ["priority.session"] = 600,
    ["session.suspend-timeout-seconds"] = 1,
  },
})
LUA
restart_session
for ((attempt = 0; attempt < 25; attempt++)); do
    if timeout 2 pw-dump 2>/dev/null | /usr/bin/python3 -c '
import json, sys
try:
    nodes = json.load(sys.stdin)
except json.JSONDecodeError:
    sys.exit(1)
sys.exit(not any(
    (node.get("info", {}).get("props") or {}).get("node.description")
    == "Surface Laptop 1 Infrared Camera" for node in nodes
))
'; then
        install_succeeded=true
        printf 'Installed Surface Laptop 1 Infrared Camera in the current desktop session.\n'
        exit 0
    fi
    sleep 0.2
done

printf 'WirePlumber did not publish the infrared camera. See journalctl --user -u wireplumber.\n' >&2
exit 1
