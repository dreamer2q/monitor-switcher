# monitor-switcher

[中文文档](./README.zh-CN.md)

A **pure-Swift single-binary macOS menu bar app + CLI** (`MonitorSwitcher.app`) for switching a shared external monitor between **Apple Silicon macOS** and an external device (PS5, Nintendo Switch, Xbox, Windows/Linux PC, etc.).

- **No shell scripts or separate `bin/` tool required**: `MonitorSwitcher.app` runs all switching, display resolution, config parsing, and diagnostics natively in-process.
- **Dual-mode single binary**: launch with no arguments (or double-click `MonitorSwitcher.app`) for the menu bar app; pass subcommands (`toggle`, `external`, `mac`, `status`, `detect`, `doctor`, `init`) to use it from Terminal, Raycast, Stream Deck, or Shortcuts.
- **Live menu bar sync**: switches triggered via CLI notify the running menu bar app over `DistributedNotificationCenter` so the menu bar icon updates immediately.

Instead of only changing the monitor's HDMI/DP input, `monitor-switcher` orchestrates all three steps of a clean switch using battle-tested macOS utilities:

1. **DDC/CI Input Switch** via [`m1ddc`](https://github.com/waydabber/m1ddc)
2. **Display Mirroring & Layout Restoration** via [`displayplacer`](https://github.com/jakehilborn/displayplacer)
3. **Audio Output Switching** *(optional)* via [`switchaudio-osx`](https://github.com/deweller/switchaudio-osx)

### Why?

On a dual-monitor Mac setup, switching your main monitor's input to a game console or second PC leaves macOS believing that display is still active — open windows and your cursor get stranded on the screen now showing your console.

- **Switching to External**: switches audio away from the shared monitor, **mirrors** the shared display onto your secondary Mac display (collapsing all windows cleanly onto the remaining screen), then sends the DDC/CI input switch.
- **Switching back to Mac**: sends the DDC/CI switch back to macOS, waits for link negotiation, restores your exact dual-monitor extended layout (resolution, refresh rate, HiDPI scaling, origin) with retries, and restores your Mac audio output once it reappears.

---

## Scope & Compatibility

Please check the support matrix before installing:

| Dimension | Supported | Notes / Limitations |
| --- | --- | --- |
| **Mac Hardware** | Apple Silicon (`arm64`: M1 / M2 / M3 / M4) | **Intel Macs are not supported** (`m1ddc` uses Apple Silicon `IOAVService`). |
| **macOS Version** | macOS 14.0 (Sonoma) or later | Built with Swift 6 + native AppKit (`LSMinimumSystemVersion = 14.0`). |
| **Display Protocol** | External monitors with **DDC/CI** & VCP `0x60` (Input Source) | Must have DDC/CI enabled in the monitor OSD. Some TVs, OLED monitors, and DisplayLink hubs block DDC input switching. |
| **Built-in HDMI on M1** | M2 / M3 / M4 HDMI, or USB-C/DP on M1–M4 | **M1 Mac mini's built-in HDMI port** has known `m1ddc` limitations; use USB-C/DP on M1. |
| **Monitor Topology** | Dual-monitor (primary + secondary) **and** Single-monitor | Leave `SECONDARY_DISPLAY_NAME` empty for single-monitor setups (skips mirroring). |
| **External Devices** | Any HDMI/DP/USB-C source | PS5, Xbox, Nintendo Switch, Windows/Linux PC, Apple TV, etc. |
| **USB KVM** | Not in scope | Switches video input, macOS display layout, and macOS audio only — not USB keyboard/mouse routing. |

---

## Prerequisites

Install the underlying display/audio tools via Homebrew:

```zsh
brew install m1ddc displayplacer
# Optional, for automatic audio output switching:
brew install switchaudio-osx
```

Building from source requires Xcode or Xcode Command Line Tools (`xcode-select --install`, Swift 6+).

---

## Quick Start

### 1. Clone and Install

```zsh
git clone https://github.com/dreamer2q/monitor-switcher.git
cd monitor-switcher
make install
```

This builds the SwiftPM release binary and installs:
- Standalone app bundle: `/Applications/MonitorSwitcher.app`
- Convenience CLI symlink: `/opt/homebrew/bin/monitor-switcher -> /Applications/MonitorSwitcher.app/Contents/MacOS/MonitorSwitcher`

*(Want only the `.app` with no CLI symlink? Run `make install-app`. Custom symlink prefix? `make install PREFIX=/usr/local`.)*

### 2. Initialize & Detect Your Hardware

```zsh
monitor-switcher init
monitor-switcher detect
```

`detect` prints:
- Connected displays and UUIDs (`m1ddc display list`)
- Each display's current DDC input code (VCP `0x60`)
- Your current `displayplacer` layout command
- Available audio output device names (`SwitchAudioSource`)

*(You can also launch `/Applications/MonitorSwitcher.app` directly and click **Open Config…** in the menu bar to generate and open the config file.)*

### 3. Configure `~/.config/monitor-switcher/config`

Edit `~/.config/monitor-switcher/config` using the values from `detect` (see [`config.example`](./config.example) for full annotations).

Minimal **dual-monitor** example (e.g., Mac + PS5):

```ini
PRIMARY_DISPLAY_NAME="PG27UQR"
SECONDARY_DISPLAY_NAME="U27U2G6R4B"

EXTERNAL_INPUT="17"   # HDMI-1 (PS5)
MAC_INPUT="18"        # HDMI-2 (Mac)

EXTERNAL_MIRROR="true"
EXTERNAL_MIRROR_MODE="res:1920x1080 hz:60 color_depth:8 scaling:on origin:(0,0) degree:0"

MAC_PRIMARY_MODE="res:1920x1080 hz:144 color_depth:8 enabled:true scaling:on origin:(0,0) degree:0"
MAC_SECONDARY_MODE="res:1920x1080 hz:60 color_depth:8 enabled:true scaling:on origin:(1920,0) degree:0"

EXTERNAL_AUDIO="Mac mini Speakers"
MAC_AUDIO="PG27UQR"

EXTERNAL_LABEL="PS5 Mode (HDMI-1)"
MAC_LABEL="Mac Dual-4K (144Hz)"
```

Minimal **single-monitor** example:

```ini
PRIMARY_DISPLAY_NAME="PG27UQR"
SECONDARY_DISPLAY_NAME=""

EXTERNAL_INPUT="17"
MAC_INPUT="18"
```

### 4. Verify Before Switching

```zsh
monitor-switcher doctor
monitor-switcher --dry-run external
monitor-switcher --dry-run mac
```

Once everything looks right, launch `/Applications/MonitorSwitcher.app` or run `monitor-switcher toggle`.

---

## CLI Usage

The exact same binary inside `MonitorSwitcher.app` serves both modes:

```text
monitor-switcher                      Launch the macOS menu bar app
monitor-switcher [options] <command>  Run a CLI command

Commands:
  toggle              Toggle between External and Mac inputs
  external            Switch shared monitor to external input (aliases: ext, ps5, console)
  mac                 Switch shared monitor back to Mac (alias: host)
  status              Show current active mode and DDC input code
  detect              List connected displays, DDC inputs, layout, and audio devices
  doctor              Verify environment, tools, config, and display resolution
  init                Create a starter config at ~/.config/monitor-switcher/config
  menubar             Explicitly launch the macOS menu bar app (aliases: app, gui)
  version             Print version
  help                Show help

Options:
  -c, --config PATH   Use a custom config file (or set MONITOR_SWITCHER_CONFIG)
  -n, --dry-run       Print planned actions without changing displays or audio
      --json          Output machine-readable JSON (with `status`)
      --force         Overwrite existing config file (with `init`)
```

Example JSON status (useful for Raycast, SketchyBar, Stream Deck, or Hammerspoon):

```zsh
$ monitor-switcher status --json
{"display":"PG27UQR","input":"18","mode":"mac","uuid":"..."}
```

---

## Menu Bar App (`MonitorSwitcher.app`)

- **Left-click**: Open menu (switch directly to External / Mac, Toggle Input, Refresh Status, Open Config…, Launch at Login, Quit).
- **Right-click** or **Option-click**: Instant toggle without opening the menu.
- **Custom Labels & Icons**: Reads `EXTERNAL_LABEL`, `MAC_LABEL`, `EXTERNAL_ICON`, and `MAC_ICON` (any macOS SF Symbol name) from `~/.config/monitor-switcher/config`.
- **Launch at Login**: Toggles a user LaunchAgent at `~/Library/LaunchAgents/com.monitorswitcher.app.plist`.

---

## Common DDC/CI Input Source Codes (VCP `0x60`)

Most monitors following the VESA MCCS standard use these values:

| Input | Decimal Code |
| --- | --- |
| DisplayPort-1 | `15` |
| DisplayPort-2 | `16` |
| HDMI-1 | `17` |
| HDMI-2 | `18` |
| USB-C / Alt-Mode | `27` *(varies by vendor)* |

> **Tip:** Some monitors (especially LG, Samsung, or USB-C hubs) use vendor-specific codes. Switch your monitor manually to the Mac input and run `monitor-switcher detect` to see the exact value returned by `m1ddc display <uuid> get input`.

---

## Architecture & Development

```text
Sources/
  MonitorSwitcherCore/   # Pure Swift library: Config, Service, CommandRunner, CLI
  MonitorSwitcher/       # Dual-mode entrypoint (main.swift) + AppKit menu bar UI
Tests/
  MonitorSwitcherCoreTests/  # Swift XCTest suite with mocked CommandRunning
Resources/
  Info.plist             # App bundle metadata (LSUIElement = true)
scripts/
  build-app.sh           # SwiftPM release build + .app bundle & ad-hoc codesign
  verify-bundle.sh       # Bundle structure, codesign, CLI smoke test & hygiene checks
```

Commands:

```zsh
make build   # Build MonitorSwitcher.app into ./build/
make test    # Run `swift test` + bundle & end-to-end smoke checks
make clean   # Clean SwiftPM artifacts and ./build/
```

All tests use mocked tool runners and never modify your live displays or audio.

---

## Troubleshooting

- **`m1ddc display list` is empty or `get input` returns nothing**:
  Enable **DDC/CI** in your monitor's on-screen menu, avoid DisplayLink docks/passive adapters, and note the M1 Mac mini built-in HDMI limitation.
- **Switching back to Mac occasionally leaves the wrong refresh rate or origin**:
  Increase `RECONNECT_DELAY` (e.g. `1.8` or `2.5`) or `LAYOUT_RETRIES` in your config so `displayplacer` waits longer for HDMI/DP link negotiation.
- **Audio does not switch back to monitor speakers/headphones**:
  Run `SwitchAudioSource -a -t output` while on Mac mode and confirm `MAC_AUDIO` matches the exact line, or increase `AUDIO_WAIT_ATTEMPTS`.
- **Homebrew tools installed in a non-standard path**:
  Set `M1DDC_BIN`, `DISPLAYPLACER_BIN`, or `SWITCHAUDIO_BIN` in `~/.config/monitor-switcher/config`.

---

## License

[MIT](./LICENSE)
