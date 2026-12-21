# ResolutionBar

ResolutionBar is a native macOS menu bar app for changing display resolutions
and saving per-display presets.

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
2. Drag the slider and release it to apply a size, or choose **All Resolutions**
   to see individual modes, including low-resolution variants.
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
