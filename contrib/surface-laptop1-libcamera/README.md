# Surface Laptop 1 infrared camera through libcamera

This contribution exposes the Surface Laptop 1 OV7251 infrared camera to Ubuntu 24.04 desktop applications. The patched libcamera IPU3 pipeline offers 640×480 grayscale as `R8` or neutral-chroma `NV12` for clients such as Firefox. PipeWire and WirePlumber publish the camera in the regular desktop session and start capture when an application uses it.

## Install the desktop integration

Use the original Surface Laptop (first generation), Ubuntu 24.04 on x86-64, the Ubuntu PipeWire 1.0 and WirePlumber 0.4 packages, and a kernel that already exposes the OV7251 and the CIO2 packed monochrome format (`ip3y`). The strobe-capable OV7251 backport is optional for ambient-light video. The RGB sensor still needs its matching kernel driver.

Install the dependencies:

```sh
sudo apt install git g++ meson ninja-build pkg-config libyaml-dev \
  python3-yaml python3-ply python3-jinja2 libevent-dev libudev-dev \
  libssl-dev openssl libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev \
  gstreamer1.0-tools gstreamer1.0-plugins-base gstreamer1.0-plugins-good \
  python3-gi gir1.2-gstreamer-1.0 gir1.2-gst-plugins-base-1.0 v4l-utils \
  pipewire pipewire-bin wireplumber xdg-desktop-portal lsb-release psmisc
```

Run the installer as your desktop user. It downloads the pinned sources, builds them locally and enables the camera for your login session. Close calls and camera applications first. Restarting the session's PipeWire services can briefly interrupt audio.

```sh
./desktop-camera.sh install
```

In an app that supports the PipeWire camera portal, grant camera access and select **Surface Laptop 1 Infrared Camera**. If your Firefox version has PipeWire cameras disabled, set `media.webrtc.camera.allow-pipewire` to `true` in `about:config` and restart Firefox. Other browsers and applications that only use V4L2 are outside the tested workflow. In low light, ambient-light infrared video may look dark.

The installation is per-user. It uses `~/.local/share/surface-laptop1-libcamera` (or your XDG data directory) for local builds and retains the distribution libraries and login configuration. To remove the desktop integration, run:

```sh
./desktop-camera.sh uninstall
```

The uninstaller leaves the build directory available for future installs. You can delete the build directory after uninstalling.

## Run a standalone check

From this directory, build the pinned libcamera revision in a writable directory and list the cameras:

```sh
contrib_dir="$PWD"
work="$HOME/.cache/surface-laptop1-libcamera"
./build.sh "$work"
meson devenv -C "$work/build" cam --list
```

Copy the OV7251 camera ID from `cam --list`. The tested Surface Laptop 1 exposed it as `\_SB_.PCI0.I2C2.CAM3`. Run the application-level check or open a preview:

```sh
camera='\_SB_.PCI0.I2C2.CAM3'
meson devenv -C "$work/build" /usr/bin/python3 "$contrib_dir/verify.py" "$camera"
meson devenv -C "$work/build" gst-launch-1.0 libcamerasrc camera-name="$camera" \
  ! 'video/x-raw,format=GRAY8,width=640,height=480' ! videoconvert ! autovideosink
```

`verify.py` checks the negotiated format, frame size, readable buffers and timestamps. It reports the measured rate and keeps frames in memory. Stop the preview with `Ctrl+C`.

## Optional PipeWire preview on Ubuntu 24.04

The Ubuntu 24.04 PipeWire plugin is rebuilt for the pinned libcamera ABI. The patch adds the grayscale mapping and updates compatibility with the pinned libcamera headers and buffers.

With the libcamera build above already in place, install the runtime tools and build the optional plugin:

```sh
sudo apt install pipewire pipewire-bin wireplumber dbus-daemon gstreamer1.0-pipewire gstreamer1.0-x
./build-pipewire-plugin.sh "$work"
./preview-pipewire.sh "$camera" "$work"
```

The preview starts a private PipeWire and WirePlumber session, selects the camera by its libcamera ID and opens a GStreamer video window. Stop with `Ctrl+C`. It leaves the desktop's existing PipeWire services and plugins installed as they were. It does not change camera-portal permissions or register the camera with applications connected to the desktop's main PipeWire session.

## Tested behavior and limits

- On one Surface Laptop 1 with Ubuntu 24.04.5 LTS and Linux Surface `7.3.4-2-surface`, a GStreamer `appsink` received 900 consecutive 640×480 `GRAY8` buffers of 307,200 bytes each at about 30 fps. The longest interval between frames was 33.58 ms. Five subsequent reopen cycles also passed.
- With a [strobe-capable OV7251 backport](https://github.com/antoine79/surface-ir-camera/blob/d21b84370ebbc0019bcf7f35ebda439039721489/kernel/backport/ov7251.c), manually enabling the sensor's strobe during a separate run produced alternating bright and dark frames. Both phases reach the application at a combined 30 fps. The test restored `strobe_output_enable` to `0`. The libcamera patch does not enable the emitter, automatically control exposure or select illuminated frames.
- Tested with the revised [Howdy IPU3 recorder](https://github.com/boltgolt/howdy/pull/1178) outside the login stack. In both startup orders, the first process continued capturing while the second yielded. The camera could be opened again after release. If the IPU3 is already reserved at discovery, start a new camera application instance after the other client exits.
- The optional PipeWire path was tested with 1.0.5 and WirePlumber 0.4.17 in a private session. The camera was visible as a PipeWire source, a graphical preview opened, and a GStreamer client read 90 640×480 `GRAY8` frames at about 30 fps. An isolated GNOME camera portal also delivered 30 `GRAY8` frames to a test client using the portal-provided PipeWire connection.
- Installed in the default GNOME session on `7.3.3-1-surface`. Firefox 132.0.1 with the PipeWire camera preference enabled opened the named infrared camera in three separate runs and delivered 640×480 frames through the native NV12 source. The IR camera suspended after the browser closed and the Howdy PR reader could reopen it. A fresh install from an empty directory, repeated browser capture, and removal were verified with the final package.
- A separate RGB regression test used Linux Surface `7.3.3-1-surface` with the existing OV9734 and IPU bridge overrides. Both builds used the same existing OV9734 helper, test-pattern initialization and ImgU viewfinder fixes. With and without the monochrome patch, the OV9734 produced 120 consecutive 1280×704 NV12 frames at about 15 fps. With the patch, three RGB/IR capture cycles passed, and a single libcamera process switched between NV12 and R8 and back twice. Sampled frames from both sensors contained non-uniform luminance. This recipe provides the IR path and expects existing OV9734 support for RGB.

[linux-surface #2405](https://github.com/linux-surface/linux-surface/pull/2405) discusses a direct PipeWire source. Here, an application can consume the camera directly through the patched libcamera, as demonstrated with GStreamer.

## Patch sources

The build includes the original OV9734 sensor helper by GuyliandeJong and the existing test-pattern initialization and ImgU viewfinder size fixes used in the RGB comparison. The monochrome libcamera and PipeWire patches target their pinned source versions.
