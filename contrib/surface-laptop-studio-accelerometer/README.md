# Slow accelerometer reads on Surface Laptop Studio

Use this optional udev rule on a **first-generation Surface Laptop Studio**
if GNOME Settings freezes when you open **Power** and the checks below show
slow accelerometer reads. It targets the Microsoft `045E:0922` sensor hub.

## Why Power can freeze

Power asks `iio-sensor-proxy` whether an ambient light sensor is present.
In version 3.9 the service polls all three accelerometer axes on the
same thread that handles that request when buffered reads are unavailable.
A stationary laptop may send no accelerometer reports until it moves.
Each raw read can then wait about five seconds and return zero.

The rule sets `in_accel_hysteresis` (the change needed for a new report)
to zero when the device appears. This lets samples arrive while the laptop
is still. The sampling rate and light sensor settings stay unchanged.
More frequent reports while the accelerometer is active may increase
power use.

## Check your device

Use Bash and keep the laptop still. Run this block again if you open a new
terminal or reboot. The device number can change.

```bash
studio_accel() {
    local paths=(/sys/bus/hid/devices/0019:045E:0922.*/HID-SENSOR-200073.*/iio:device*)
    if [[ $(cat /sys/class/dmi/id/sys_vendor) != 'Microsoft Corporation' ||
          $(cat /sys/class/dmi/id/product_name) != 'Surface Laptop Studio' ||
          ${#paths[@]} != 1 || ! -f ${paths[0]}/in_accel_hysteresis ||
          $(cat "${paths[0]}/name") != accel_3d ]]; then
        echo 'Expected one matching Surface Laptop Studio accelerometer.' >&2
        return 1
    fi
    realpath -e "${paths[0]}"
}

if sensor=$(studio_accel); then
    echo "$sensor"
    cat "$sensor/in_accel_hysteresis"
    time cat "$sensor/in_accel_y_raw"
    time cat "$sensor/in_accel_z_raw"
fi
```

**Save the original threshold** (the number printed just after the path)
for removal. It was `0.050000` on the tested laptop. Skip this rule if
the check fails, the threshold is already zero or successive reads are
fast. A zero on one axis can be normal. Look for delays of several seconds.
If the device is busy, close any sensor monitors and retry.

## Install and verify

Review the rule in this directory and keep the hardware matches intact.
Run the following here, in the same terminal. If a rule with this name
already exists, review it first and preserve your local changes.

```bash
rule=81-surface-laptop-studio-accelerometer.rules
if [[ -e /etc/udev/rules.d/$rule || -L /etc/udev/rules.d/$rule ]]; then
    echo "Keeping the existing /etc/udev/rules.d/$rule"
elif sensor=$(studio_accel); then
    sudo install -m 0644 "$rule" /etc/udev/rules.d/ &&
        sudo udevadm control --reload-rules &&
        sudo udevadm trigger --action=add --settle "$sensor"
fi
```

Repeat the device check. Expect `0.000000` and faster successive reads.
The first read may take longer while the sensor wakes up. To exercise the
service, run `monitor-sensor --accel` in a terminal. Open **Settings → Power**
while the laptop is still and check that it responds. Stop the monitor
with Ctrl+C.

## Remove

Removing the file alone leaves the current threshold in place. Run the
device check again, then replace `0.050000` below with your saved value
if it differed. Only remove the rule you installed.

```bash
original=0.050000
if sensor=$(studio_accel); then
    sudo unlink /etc/udev/rules.d/81-surface-laptop-studio-accelerometer.rules &&
        sudo udevadm control --reload-rules &&
        printf '%s\n' "$original" | sudo tee "$sensor/in_accel_hysteresis" &&
        cat "$sensor/in_accel_hysteresis"
fi
```

Check that the last line matches your saved value.

See [linux-surface #2160](https://github.com/linux-surface/linux-surface/issues/2160)
and [CmdrShepardsPie's Surface Pro 9 investigation](https://github.com/linux-surface/linux-surface/issues/2160#issuecomment-6149501374).
On the Laptop Studio tested here, both ambient light thresholds were already zero.
