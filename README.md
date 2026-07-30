# mwm

The first experiment is an Accessibility API latency probe. It reads the
focused window, moves it to the left half of its current monitor, and restores
its original frame.

```sh
swift build -c release
.build/release/mwm-demo inspect
.build/release/mwm-demo probe
.build/release/mwm-demo left
.build/release/mwm-demo tile
.build/release/mwm-demo drag
.build/release/mwm-demo resize 1200 800
```

On first use, macOS should request Accessibility permission. Enable the listed
executable or terminal in **System Settings > Privacy & Security >
Accessibility**, then run the command again.

`probe` waits three seconds before selecting its target, so you can switch to a
window in another application. It prints the time spent in the AX position and
size setters as well as the frame the target application actually accepted.

`left` snaps the focused window to the usable left half of its current monitor.
`resize` changes its size in points without moving its top-left corner.
`tile` arranges the normal, visible windows on the focused monitor in equal
columns. Minimized, fullscreen, hidden, and non-resizable windows are skipped.

`drag` stays running and provides Linux-style floating-window gestures. Only
the physical left Option key activates them; right Option keeps its normal
behavior.

- Left Option+left-drag anywhere in a window moves it.
- Left Option+right-drag anywhere in a window resizes it from the nearest
  corner.

Press Control-C to stop drag mode. macOS may request Input Monitoring in
addition to Accessibility permission; rerun the command after granting it.
