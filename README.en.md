# LoadLight

A macOS menu bar indicator for CPU/GPU load. 🟢 Green when idle, 🔴 red breathing under high load.

[中文](README.md) | English

## Features

- Real-time CPU and GPU usage monitoring
- Real-time download-speed monitoring (tooltip, menu and History chart; download speed does not affect the light)
- Real-time memory usage, swap usage and memory-pressure monitoring (memory data does not affect the light)
- When Activity Monitor's memory pressure is yellow or red, the Memory row is tinted with the corresponding color
- CPU > 75% or GPU > 75% triggers the red breathing animation
- Automatically returns to green when load drops (confirmed by 3 consecutive samples to avoid flicker)
- Plays a sound once when the light drops back after staying red for ≥60 seconds
- Click the menu bar icon to see detailed readings
- History… window shows the last 5 minutes of CPU/GPU/download-speed curves
- The app icon is the red light itself
- macOS 13+

## Installation

```bash
git clone https://github.com/aqiqiaoqiao/loadlight.git
cd loadlight
./build.sh --run
```

Or build manually:

```bash
swift build -c release
./build.sh          # reuses the built product and rebuilds dist/LoadLight.app (with icon)
open dist/LoadLight.app
```

> You must launch the app with `open dist/LoadLight.app`; do not run `Contents/MacOS/LoadLight` directly, or the menu bar icon will not appear (see [DEBUG.md](DEBUG.md) for details).

After launch, a green dot appears on the right side of the menu bar.

## Usage

- **Solid green**: system idle
- **Breathing red**: CPU or GPU above 75%
- **Click the icon**: opens a menu showing exact CPU/GPU/memory (including swap)/download-speed readings and the current state; the Memory row is tinted yellow or red under elevated memory pressure
- **History…**: opens the load-chart window — green for CPU, red for GPU, blue for download speed (with its own right-hand axis), covering the last 5 minutes horizontally; the dashed line marks the 75% threshold. The window is resizable and refreshes every second

Hovering over the icon shows a tooltip with live CPU/GPU percentages and download speed (e.g. `Idle — CPU 12%  GPU 5%  ↓ 1.2 MB/s`). Menu readings refresh every second.

Note: green → red switches instantly, while red → green requires 3 consecutive samples (about 3 seconds) to avoid flicker from load spikes.

History data lives only in memory, accumulates from app launch, keeps at most 5 minutes, and is cleared on quit.

## Technical Details

- Swift 5.9 + AppKit, no third-party dependencies
- CPU sampling: `host_statistics()` for kernel ticks
- GPU sampling: IOKit `IOAccelerator` service, reading `Device Utilization %`
- Memory sampling: `host_statistics64(HOST_VM_INFO64)`; used = App Memory + wired + compressed (`internal − purgeable` plus wired and compressor pages, matching Activity Monitor's "Memory Used"); inactive/speculative file cache is not counted
- Swap sampling: `sysctl(vm.swapusage)` for used and total capacity
- Memory pressure: `sysctl(kern.memorystatus_vm_pressure_level)`, the same kernel pressure signal Activity Monitor uses; Normal has no tint, Warning is yellow and Critical is red (it does not affect the menu-bar light)
- Icon: 24×24 NSImage with radial gradient + ring glow; breathing animation at 30fps
- Debounce: green → red responds immediately; red → green requires 3 consecutive samples (1 per second) to confirm
- Thresholds: 75% for both CPU and GPU; the menu copy is generated from code constants, so it cannot drift from the docs
- Network sampling: `sysctl(NET_RT_IFLIST2)` reads received bytes on physical interfaces (`en*` / `pdp_ip*`), diffed once per second; `utun` is excluded to avoid double-counting VPN traffic; handles 32-bit counter wraparound and discards abnormal jumps
- History chart: one raw reading per second (CPU/GPU/download speed), rolling 5-minute window (about 300 points, written on the main thread); the window redraws on a 1-second timer and breaks the line where the sampling gap exceeds 10 seconds (e.g. sleep/wake)
- Chart axes: CPU/GPU use the left axis (0–100%); download speed uses the right axis with automatically rounded ticks (1/2/5×10ⁿ, minimum 1 KB/s)
- App icon: `Scripts/generate_icon.swift` renders the red light and generates `Resources/AppIcon.icns`, which `build.sh` copies into the bundle

## Quitting

Click the menu bar icon → Quit, or run `pkill LoadLight`.

## License

[MIT](LICENSE)
