# ResolutionBar

ResolutionBar is a native macOS menu bar app for changing display resolutions
and saving per-display presets.

<p>
  <img src="screenshots/controls.png" width="320" alt="Resolution slider at 2560 × 1440 with 1080p HiDPI and 4K presets">
  <img src="screenshots/confirmation.png" width="320" alt="Resolution confirmation with Keep and Revert buttons and 24 seconds left before automatic rollback">
</p>

## Install

Download the `.dmg` from the [latest release](https://github.com/estruyf/ResolutionBar/releases/latest)
for macOS 13 or later (Apple silicon or Intel). Quit any running copy, open
the disk image, drag ResolutionBar into Applications, then eject the image.
Launch ResolutionBar from Applications and look for the display icon in the menu bar.

The app is ad-hoc signed, not notarized by Apple. If macOS blocks the first
launch, review the warning and, if you trust the download, use **System Settings
> Privacy & Security > Open Anyway**.

## Build and run

Requires macOS 13 or later and Xcode or the Xcode Command Line Tools.
From the repository root, run:

```sh
sh build.sh
open ResolutionBar.app
```

The script builds and ad-hoc signs the app for your Mac. No additional packages
are required. To install it, move `ResolutionBar.app` to Applications.

## Change a resolution

1. Click the display icon in the menu bar.
2. Drag the slider and release it to apply a size, or choose **Resolutions**.
   Turn on **Show all resolutions** to include low-resolution variants in the
   menu. This preference is saved across launches and applies to all displays.
   The slider keeps one stop per size, and saved presets stay visible.
3. Click **Keep** to confirm or **Revert** to undo. If you do nothing, the app
   attempts to restore the previous mode after 30 seconds.
4. Click the star next to the current resolution to save or remove a preset
   for that display.

## Display support

The resolution shown is the desktop size. A 4K display running at 1920 x 1080
HiDPI uses 3840 x 2160 pixels but provides a 1920 x 1080 workspace.

ResolutionBar uses Core Graphics and, when available, private WindowServer
APIs to find additional modes on some HDMI displays. Those APIs can change
between macOS versions. If a mode is missing, refresh the display list and
compare it with **System Settings > Displays**. The app does not create virtual
displays or custom resolutions.
