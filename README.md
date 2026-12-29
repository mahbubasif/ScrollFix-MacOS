# ScrollFix

A tiny macOS menu-bar app that stops a cheap mouse wheel from randomly jumping the wrong way, and
makes it scroll smoothly.

## The problem

Worn or low-quality scroll encoders (and 2.4 GHz dongles) occasionally emit a single tick in the
opposite direction. Smooth-scroll tools like [Mos](https://mos.caldis.me) then animate that tick
into a visible jump.

## How it works

1. **Filter.** ScrollFix remembers which way you are scrolling and holds back any tick that goes the
   other way. If the wheel then carries on as before, the held tick was a glitch and is dropped. If
   more ticks agree with it, you really did reverse, and the held ticks are played back.
2. **Smooth.** Each good tick becomes a short pixel-by-pixel glide, in step with the display.

Because one app does both, a glitch never reaches the animation. **You don't need Mos.** If Mos is
running, ScrollFix pauses its own smoothing so the two don't fight, and only filters.

Trackpads and Magic Mouse are not affected. Only notched-wheel events are filtered.

## Requirements

- macOS 13 or later
- Apple Silicon or Intel
- Xcode Command Line Tools (`xcode-select --install`), only to build from source

## Install

1. Download `ScrollFix-x.y.zip` from the
   [latest release](https://github.com/mahbubasif/ScrollFix-MacOS/releases/latest) and unzip it.
2. Move **ScrollFix** to your **Applications** folder.
3. Open it. macOS blocks it the first time, because the app isn't notarized by Apple. Go to
   **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
4. Grant the Accessibility permission, as described below.

### Build from source

```sh
git clone https://github.com/mahbubasif/ScrollFix-MacOS.git
cd ScrollFix-MacOS
./build.sh --install   # builds, copies to /Applications, and launches
```

To build without installing, run `./build.sh`. The app is created at `build/ScrollFix.app`.

### Grant Accessibility permission

On first launch, allow ScrollFix in
**System Settings → Privacy & Security → Accessibility**.

> **Note:** The app is ad-hoc signed, so macOS drops the permission whenever you update or rebuild.
> Afterwards, remove ScrollFix from the Accessibility list and add it again.

## Usage

Click the ScrollFix icon in the menu bar.

| Menu item | Description |
| --- | --- |
| **Glitches blocked** | Number of ticks dropped this session. |
| **Quit Mos and Smooth Here** | Shown while Mos is running. |
| **Filter Strength** | How many ticks it takes to reverse direction (see below). |
| **Smooth Scrolling** | Turn the glide on or off everywhere. |
| **Smooth in _App_** | Turn the glide off for the app in front, e.g. a game. |
| **Scroll Distance** | How far one notch moves: 50, 90 or 140 px. |
| **Glide** | How long the page takes to settle: Crisp, Medium or Floaty. |
| **Copy Scroll Log** | Copy the last few hundred wheel ticks, to see what the wheel really sends. |
| **Launch at Login** | Start ScrollFix automatically when you log in. |

Holding ⌘, ⌃, ⌥ or ⇧ while scrolling skips the glide, so zooming and sideways scrolling work as usual.

### Filter strength

The number of ticks in a row it takes to reverse direction:

| Level | While scrolling | After a pause | Counts as a pause |
| --- | --- | --- | --- |
| Light | 2 | 1 | 150 ms |
| **Normal** (default) | 2 | 2 | 250 ms |
| Strong | 3 | 2 | 400 ms |
| Maximum | 4 | 3 | 650 ms |

From Normal up, a single notch backwards does nothing until a second one follows. That is what
catches glitches during slow reading. If glitches still slip through, go stronger. If reversing
feels sluggish, go lighter.

## Uninstall

Quit ScrollFix from the menu bar, then delete `/Applications/ScrollFix.app` and remove it from the
Accessibility list in System Settings.

## Project layout

```
Sources/Engine.swift # the glitch filter and the glide
Sources/main.swift   # event tap, menu bar, settings
Tests/main.swift     # tests for Engine.swift
build.sh             # builds (and optionally installs) the .app bundle
test.sh              # runs the tests, no permissions needed
release.sh           # packages a universal zip for a GitHub release into ./dist
```

## License

[MIT](LICENSE)
