# ScrollFix

A tiny macOS menu-bar app that stops a cheap mouse wheel from randomly jumping the wrong way.

## The problem

Worn or low-quality scroll encoders (and 2.4 GHz dongles) occasionally emit a single tick in the
opposite direction. Smooth-scroll tools like [Mos](https://mos.caldis.me) then animate that tick
into a visible jump.

## How it works

ScrollFix sits at the HID level, **before** Mos, and drops opposite-direction ticks that arrive
in the middle of a scroll. Real direction changes still work: pause briefly, or keep scrolling
the new way for a few ticks.

Trackpads and Magic Mouse are not affected. Only notched-wheel events are filtered.

## Requirements

- macOS 13 or later
- Xcode Command Line Tools (`xcode-select --install`) to build from source

## Install

```sh
git clone <repo-url>
cd ScrollFix-Mac
./build.sh --install   # builds, copies to /Applications, and launches
```

To build without installing, run `./build.sh`. The app is created at `build/ScrollFix.app`.

### Grant Accessibility permission

On first launch, allow ScrollFix in
**System Settings → Privacy & Security → Accessibility**.

> **Note:** The app is ad-hoc signed, so macOS drops the permission whenever you rebuild.
> After rebuilding, remove ScrollFix from the Accessibility list and add it again.

## Usage

Click the ScrollFix icon in the menu bar.

| Menu item | Description |
| --- | --- |
| **Filter Strength** | Choose how aggressively opposite ticks are dropped (see below). |
| **Glitches blocked** | Number of ticks dropped this session. |
| **Launch at Login** | Start ScrollFix automatically when you log in. |

### Filter strength

An opposite tick is treated as a glitch if it arrives within the **window** of the last good tick,
unless you keep scrolling the new way for the **confirm** number of ticks.

| Level | Window | Ticks to confirm a reversal |
| --- | --- | --- |
| Light | 150 ms | 2 |
| **Normal** (default) | 250 ms | 3 |
| Strong | 400 ms | 4 |
| Maximum | 650 ms | 6 |

If glitches still slip through, go stronger. If reversing direction feels sluggish, go lighter.

## Uninstall

Quit ScrollFix from the menu bar, then delete `/Applications/ScrollFix.app` and remove it from the
Accessibility list in System Settings.

## Project layout

```
Sources/main.swift   # the whole app
build.sh             # builds (and optionally installs) the .app bundle
```

## License

No license has been chosen yet. Add a `LICENSE` file (e.g. MIT) before publishing.
