# Surface Pro 7+ Type Cover suspend/resume stalls

Two userspace tweaks for the Surface Pro 7 / 7+ Type Cover (`045e:09c0`) when
the folio is closed and the machine enters `s2idle`.

## Symptoms

- Closing the lid starts suspend, but the machine spends ~10 s in suspend entry
  before actually sleeping. `dmesg` shows:

  ```
  PM: suspend entry (s2idle)
  printk: Suspending console(s) (use no_console_suspend to debug)
  [ 10.2 s later ]
  hid-multitouch 0003:045E:09C0.000A: usb_submit_urb(ctrl) failed: -1
  usbhid 3-9:1.0: suspend error -5
  ```

- On wake, the screen stays black for ~30 s after the wake event. `dmesg`
  shows USB reset/descriptor timeouts for the Type Cover before it finally
  disconnects and re-enumerates:

  ```
  usb 3-9: reset full-speed USB device number 12 using xhci_hcd
  xhci_hcd 0000:00:14.0: Event dma ... not part of TD ...
  usb 3-9: device descriptor read/64, error -110
  usb 3-9: USB disconnect, device number 12
  PM: suspend exit
  [ then the cover appears as a new USB device ]
  ```

- The Type Cover disappears briefly on every resume while it re-enumerates.
  Tools that switch UI on Type Cover presence should debounce before treating
  that as a real detach.

## Why

When the lid is closed, the folded Type Cover stops answering HID control
requests:

1. `hid-multitouch`'s suspend callback queues latency-mode `SET_REPORT`
   requests. `usbhid` waits for the control URB until its 10 s timeout, then
   logs `suspend error -5`, delaying suspend entry.
2. USB persistence (`CONFIG_USB_DEFAULT_PERSIST`) makes USB core try
   reset-resume on the now-unresponsive cover. xHCI reset and descriptor reads
   time out for ~30 s before the device is disconnected and re-enumerated.

Neither stall is the kernel failing to wake — the power button wake IRQ works
immediately; userspace and the display just stay frozen until the USB timeouts
finish.

## Files

| File | Goes to |
|---|---|
| `93-surface-typecover-persist.rules` | `/etc/udev/rules.d/` |
| `surface-typecover-suspend` | `/usr/lib/systemd/system-sleep/` (executable) |

### `93-surface-typecover-persist.rules`

Sets `power/persist=0` for the `045e:09c0` Type Cover. With persistence off,
USB core drops the unresponsive device instead of attempting reset-resume; the
cover re-enumerates normally once the lid opens.

### `surface-typecover-suspend`

A `systemd-sleep` hook:

- On `pre`, if the ACPI lid reports closed, it unbinds `hid-multitouch` from
  `0003:045E:09C0.*`. That leaves `usbhid` with no pending HID control request,
  so suspend entry is immediate.
- On `post`, it waits briefly for the freshly enumerated cover to bind
  `hid-multitouch` automatically. If the cover stayed on the same USB device
  instead, the hook binds it back.

## Install

```bash
sudo install -m 0644 93-surface-typecover-persist.rules /etc/udev/rules.d/
sudo udevadm control --reload-rules
# Apply to an already attached cover now; future attaches get it from udev.
for d in /sys/bus/usb/devices/*; do
  [ "$(cat "$d/idVendor" 2>/dev/null)" = 045e ] &&
  [ "$(cat "$d/idProduct" 2>/dev/null)" = 09c0 ] &&
  echo 0 | sudo tee "$d/power/persist" >/dev/null
done

sudo install -m 0755 surface-typecover-suspend /usr/lib/systemd/system-sleep/
```

To undo, remove both installed files (and reload udev rules).

## Verify

Close the lid, wait a few seconds, open it, and check:

```bash
journalctl -b -k | grep -E 'PM: suspend|usbhid|usb 3-9'
```

Suspend entry should no longer print `usbhid ... suspend error -5`, and resume
should not show `reset full-speed USB device` / `device descriptor read/64`.
The Type Cover should still be present after resume.

## Notes

- The 10 s suspend-entry stall and ~30 s resume stall are independent; both
  tweaks are needed to get an immediate close/open cycle.
- The hook matches the `045e:09c0` Type Cover (Surface Pro 7/7+). Check
  `/sys/bus/hid/devices/` if using a different model.
- Lid-open **wake** is separate: `surface_gpe` also lacks the Surface Pro 7+
  DMI entry for lid GPE `0x4B` (linux-surface/surface-gpe#8). Without that,
  the machine still waits for the power button even though the stalls above
  are gone.
