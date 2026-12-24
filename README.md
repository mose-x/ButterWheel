# ButterWheel

A lightweight, single-file macOS scroll-wheel enhancer: buttery-smooth scrolling, independent mouse-direction reversal, and a menu-bar companion — with **zero dependencies**.

[中文文档](README.ZH_CN.md) · English

[![CI](https://github.com/mose-x/ButterWheel/actions/workflows/ci.yml/badge.svg)](https://github.com/mose-x/ButterWheel/actions/workflows/ci.yml) [![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

<p align="center">
  <img src="docs/app-icon.png" width="128" alt="ButterWheel app icon" />
</p>

## Why ButterWheel

- **Single file, zero dependencies.** One `main.swift`, native Swift/AppKit. No Electron, no runtime, no helper daemon — the whole binary is ~180 KB per architecture (~360 KB universal).
- **Universal binary.** One download runs on both Apple Silicon and Intel Macs.
- **Your trackpad stays untouched.** Only *discrete* mouse-wheel events are smoothed/reversed. Continuous trackpad events pass through natively, so trackpad feel is never altered.
- **Accessibility permission that survives updates.** The ad-hoc signature is bound to a fixed code-signing identifier (`com.mose.butterwheel`), so rebuilding or updating the binary does **not** make macOS ask for Accessibility permission again.
- **Buttery easing.** Discrete notches are turned into an exponential ease-out pixel animation at ~120 fps, with five presets from crisp to ultra-soft, plus CLI tuning.
- **Independent mouse reversal.** Get "natural" mouse-wheel direction without flipping the trackpad.
- **Plays well with your workflow.** Modifier-key passthrough (zoom etc.), Fn/Ctrl horizontal scroll, and a per-app exclusion list.
- **Quiet by design.** Menu-bar only (no Dock icon), single-instance, launch-at-login.
- **Reproducible packaging.** Local build and clean-checkout (git/CI) build produce identical, validly-signed artifacts.
- **MIT licensed.**

## Features

| Feature | Detail |
|---|---|
| Smooth scrolling | Exponential ease-out, ~120 fps; 5 presets: 极致 30px/30ms · 跟手 45/45 · 标准 60/90 · 软绵 70/160 · 极绵 85/260 |
| Mouse reversal | Independent of trackpad; on by default (`--no-invert` to disable) |
| Modifier passthrough | Shift/⌘/⌥/⌃ + wheel passes through natively (toggle) |
| Fn/Ctrl horizontal | Fn or Ctrl + vertical wheel → horizontal scroll (toggle) |
| Excluded apps | Per-app native passthrough, managed from the menu |
| Launch at login | User-level LaunchAgent, seamless hand-over |
| Menu bar | Start / Stop / Restart, presets, toggles, exclusions, quit |
| CLI overrides | `--step <px>` `--tau <ms>` `--no-invert` |
| Logging | `~/Library/Logs/butterwheel.log` |

## Screenshots

Menu-bar glyph (template, adapts to light/dark):

<img src="docs/menubar-preview.png" width="300" alt="menu bar glyph on light and dark" />

## Requirements

- macOS 13.0 or later, **Apple Silicon and Intel** (one universal binary runs on both).
- **Accessibility** permission (the scroll event tap needs it).
- To build: Xcode Command Line Tools (`swiftc`); `python3` + `iconutil` for icon generation.

## Install

### From a release
Download `ButterWheel-<ver>-macos-universal.dmg` (or `.zip`), drag **ButterWheel.app** to **Applications**.
Because the build is ad-hoc signed, if macOS refuses to open it:
```bash
xattr -dr com.apple.quarantine /Applications/ButterWheel.app
```

### From source
```bash
./build.sh                 # -> ./butterwheel and ./ButterWheel.app
# optional CLI install:
sudo cp butterwheel /usr/local/bin/ && butterwheel &
```

### Grant Accessibility
System Settings → Privacy & Security → **Accessibility** → add/enable **ButterWheel**.
The app retries every 3 s and takes effect automatically once granted.

## Usage

Click the menu-bar drop icon:
- **Start / Stop / Restart** the scroll engine.
- **Smoothness** — pick one of the five presets.
- **Launch at Login**, **Modifier Passthrough**, **Fn/Ctrl Horizontal Scroll** — toggles.
- **Excluded Apps** — add the current app, or remove an entry.

CLI overrides (apply on top of saved settings):
```bash
butterwheel --step 60 --tau 90      # pixels per notch, easing time constant (ms)
butterwheel --no-invert             # keep classic mouse direction
```

## Packaging

Two paths, one source of truth for signing:

- **Local** — `./build.sh [arm64|x86_64|universal]` (default `universal`): compiles, generates the icon if missing, signs with a stable identity, and assembles `ButterWheel.app`.
- **Git / release** — `./package.sh [version] [arch]` (default `universal`): exports only the files git would track (respecting `.gitignore`) into a clean directory, rebuilds there (equivalent to a fresh clone / CI), verifies signatures, and emits `dist/ButterWheel-<ver>-macos-<arch>.dmg` + `.zip`.

Signing notes:
- The bare binary is signed in an isolated staging dir so codesign treats it as a plain Mach-O (no accidental bundle resource seal).
- The `.app` is signed inner-executable-first, then the whole bundle, after the icon is in place.
- App icon is generated at build time from `gen_butter_v2.py` (procedural, no binary asset committed); the menu-bar glyph is embedded in `main.swift`.

### Continuous Integration (GitHub Actions)

- **`ci.yml`** — on push / PR to `main`: shell syntax check, then `package.sh` (clean-checkout universal build + signature verification), uploading the artifacts.
- **`build.yml`** — on tag `v*` (or manual `workflow_dispatch`): builds the universal artifact, computes SHA-256, and on a tag publishes a GitHub Release with the DMG, zip and `sha256sums.txt`.

Both call the same `package.sh` used locally, so CI and local builds stay identical.

### Commit hooks (code-hooks)

ButterWheel adopts [code-hooks](https://github.com/mose-x/code-hooks):
- **Local hooks** — `core.hooksPath` points at a code-hooks checkout. `pre-commit` enforces the commit identity and runs the Swift gate (`swiftc -typecheck`) on staged `.swift` files; `commit-msg` enforces conventional messages; `pre-push` runs the test stage. Bootstrap with `setup-code-hooks.sh`.
- **CI backstop** — the `commit-lint` job reuses code-hooks' reusable workflow on PRs, so `--no-verify` cannot bypass identity/message rules.

## Project structure

```
main.swift                 # the entire app (settings, scroll engine, event tap, menu bar)
gen_butter_v2.py           # procedural app-icon + menu-bar-glyph generator
build.sh                   # local packaging
package.sh                 # git/release packaging (DMG + zip)
packaging/Info.plist       # app bundle metadata
codesign-requirement.txt   # designated requirement (stable identity)
.github/workflows/         # CI + release pipelines
docs/                      # app icon & menu-bar preview
```

## License

[MIT](LICENSE) © 2026 ButterWheel -> Mose-X
