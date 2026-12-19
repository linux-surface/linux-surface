#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Verify that a GStreamer application can consume the SL1 IR camera."""

import argparse
import statistics
import sys

import gi

gi.require_version("Gst", "1.0")
gi.require_version("GstApp", "1.0")
from gi.repository import GLib, Gst, GstApp  # noqa: E402, F401

WIDTH = 640
HEIGHT = 480


def make_capture(camera_name):
    pipeline = Gst.parse_launch(
        f"libcamerasrc name=camera ! video/x-raw,format=GRAY8,width={WIDTH},height={HEIGHT} "
        "! appsink name=frames sync=false max-buffers=4"
    )
    pipeline.get_by_name("camera").set_property("camera-name", camera_name)
    return pipeline


def read_frame(pipeline):
    sink = pipeline.get_by_name("frames")
    sample = sink.try_pull_sample(3 * Gst.SECOND)
    if sample is None:
        message = pipeline.get_bus().pop_filtered(Gst.MessageType.ERROR)
        if message is not None:
            error, _ = message.parse_error()
            raise RuntimeError(error.message)
        raise RuntimeError("Timed out waiting for a frame")

    caps = sample.get_caps().get_structure(0)
    if (caps.get_string("format"), caps.get_value("width"), caps.get_value("height")) != (
        "GRAY8", WIDTH, HEIGHT
    ):
        raise RuntimeError(f"Unexpected caps: {sample.get_caps().to_string()}")
    buffer = sample.get_buffer()
    if buffer.get_size() != WIDTH * HEIGHT:
        raise RuntimeError(f"Unexpected frame size: {buffer.get_size()} bytes")
    if buffer.pts == Gst.CLOCK_TIME_NONE:
        raise RuntimeError("The frame has no presentation timestamp")
    mapped, info = buffer.map(Gst.MapFlags.READ)
    if not mapped:
        raise RuntimeError("Could not map a grayscale frame")
    try:
        return buffer.pts, sum(info.data) / buffer.get_size()
    finally:
        buffer.unmap(info)


def measure(frames):
    periods = [last[0] - first[0] for first, last in zip(frames, frames[1:])]
    if not all(period > 0 for period in periods):
        raise RuntimeError("Frame timestamps do not increase")
    return Gst.SECOND / statistics.median(periods)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("camera_name", help="the camera ID shown by cam --list")
    parser.add_argument("--frames", type=int, default=30)
    options = parser.parse_args()
    if options.frames < 2:
        parser.error("--frames must be at least 2")

    Gst.init(None)
    pipeline = make_capture(options.camera_name)
    try:
        pipeline.set_state(Gst.State.PLAYING)
        frames = [read_frame(pipeline) for _ in range(options.frames)]
        fps = measure(frames)
        print(f"Received {len(frames)} {WIDTH}x{HEIGHT} GRAY8 frames "
              f"({WIDTH * HEIGHT} bytes each) at {fps:.2f} fps")
    finally:
        pipeline.set_state(Gst.State.NULL)


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, GLib.Error) as error:
        sys.exit(f"Capture failed: {error}")
