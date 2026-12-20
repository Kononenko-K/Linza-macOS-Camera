# Linza

**A simple camera app for macOS.** Pick a camera, choose **Photo** or **Video**,
and press **Space**. You can change the resolution and frame rate right above
the preview.

<p align="center">
  <a href="pics/linza.jpg"><img width="900" src="pics/linza.jpg" alt="Linza in Photo mode with the camera, resolution and frame rate menus above the preview"></a>
</p>

## Overview

Linza remembers how you set up each camera. Switch from your Mac’s built-in
camera to a USB webcam and back, and each keeps its own resolution, frame
rate, zoom, orientation and image adjustments.

Photos and videos go to `~/Pictures/Linza/` by default. Click the thumbnail
in the lower left to browse recent captures, or the folder icon to open them
in Finder. Linza processes and saves everything locally.

## Building

Requires **macOS 14 or later** and recent Xcode Command Line Tools. From the
project directory, run:

```sh
./build.sh
open Linza.app
```

The script builds a universal app for Apple silicon and Intel Macs and signs
it locally. You can move `Linza.app` to Applications. There are no third-party
dependencies.

## Usage

1. Click **Allow Camera Access** and confirm the macOS prompt. Use the menu
   at the top left to switch cameras.
2. In **Photo** mode, click the shutter or press **Space**. The timer lets you
   delay a shot by 3, 5 or 10 seconds.
3. In **Video** mode, press **Space** to start and again to stop. Audio is off
   by default. To include sound, choose a microphone before recording.
4. Press **⌘S** to save a still at any time, even while recording a video.

<p align="center">
  <a href="pics/settings.jpg"><img width="900" src="pics/settings.jpg" alt="Linza in Video mode with image adjustments, file formats, microphone and capture folder in the settings panel"></a>
</p>

The sliders button opens **Settings**. Adjust exposure, contrast, saturation,
warmth and sharpness, choose **JPEG** or **PNG** for photos and **H.264** or
**HEVC** for MP4 videos, or change the capture folder.

**What gets saved?** Photos use the camera stream’s resolution, regardless of
window size. Zoom, rotation, mirroring and image adjustments apply to both
photos and videos. Guides appear only in the preview.

### Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| Space | Take a photo, cancel the timer, or start and stop recording |
| ⌘1 / ⌘2 | Switch to Photo / Video |
| ⌘K | Switch to the next camera |
| ⌘S | Save the current frame |
| ⌘L | Freeze or resume the preview |
| ⌘R / ⌘D | Rotate clockwise / flip horizontally |
| ⌘+ / ⌘− / ⌘0 | Zoom in / out / reset |
| ⌘G | Cycle through guides |
| ⌘E / ⌘O | Toggle the gallery / open the capture folder |
| ⌘, | Toggle settings |
| ⌃⌘F | Toggle full screen |

Pinch to zoom or double-click to switch between 1× and 2×. Drag to pan while
zoomed in. Freezing the preview keeps the camera active. To release it, choose
**Camera → Turn Camera Off**.

## Compatibility

Linza uses AVFoundation to discover cameras and their supported formats.
Available frame rates depend on the resolution. Focus, exposure and white
balance locks appear only when the camera supports them.

The build and encoding checks ran on Apple silicon. The [verification tool](Tools/Verify.swift)
checks the modes reported by available cameras and encodes sample frames as
JPEG, PNG and MP4, with and without audio. It does not start a live capture.

```sh
mkdir -p .build
swiftc Sources/{Camera,ImageProcessing,MovieWriter}.swift Tools/Verify.swift -o .build/verify
.build/verify
```

## License

The **software** is licensed under the [MIT License](LICENSE).

The screenshots use sample photos in place of a live camera feed:
[Gipsy the cat](https://unsplash.com/photos/gKXKBY-C-Dk) by Manja Vitolic and
[Toshi the pug](https://unsplash.com/photos/Mv9hjnEUHR4) by charlesdeluvio,
both under the [Unsplash License](https://unsplash.com/license).
