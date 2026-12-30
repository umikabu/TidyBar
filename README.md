<div align="center">
  <img src="website/assets/app-icon.png" alt="TidyBar icon" width="160" />
  <h1>TidyBar</h1>
  <p><strong>A tidy menu bar for macOS 27, one click from everything.</strong><br />Free, open source, no data collected. By <a href="https://github.com/umikabu"><strong>umikabu</strong></a>.</p>
  <p>
    <a href="https://umikabu.github.io/TidyBar/"><strong>Website</strong></a> ·
    <a href="https://github.com/umikabu/TidyBar/releases/latest"><strong>Download</strong></a> ·
    <a href="CHANGELOG.md"><strong>Changelog</strong></a> ·
    <a href="SECURITY.md"><strong>Security</strong></a>
  </p>
  <img src="website/assets/screenshots/layout-dark.png" alt="Layout settings: visible, hidden and always hidden icons" width="600" />
</div>

## What it does

- Hides the menu bar icons you pick and shows them in a panel when you click the TidyBar icon.
- Opens a hidden icon's menu directly from the panel, from search, or with a shortcut.
- Keeps several profiles and switches between them by rule: time, battery, external display or a running app.
- Styles the menu bar with a color, gradient, border, shadow or shape, and adds spacers between icons.

## Install

Needs macOS 27 on a Mac with Apple silicon.

1. With [Homebrew](https://brew.sh): `brew install --cask umikabu/tap/tidybar`. Or download the disk image from [Releases](https://github.com/umikabu/TidyBar/releases/latest) and drag TidyBar to Applications.
2. Open it. TidyBar isn't notarized by Apple yet, so macOS blocks the first launch: allow it under **System Settings › Privacy & Security › Open Anyway**.
3. Follow the setup. It asks for two permissions, explained in [SECURITY.md](SECURITY.md).

Until releases are signed with a Developer ID, macOS may ask for the permissions again after an update.

## How it works

macOS 27 draws the whole menu bar in one window, so an app can no longer move other apps' icons around. TidyBar flips the per-app switches macOS keeps for **System Settings › Menu Bar** instead.

- It records each switch before turning it off, turns them all back on when it quits, and repairs them at the next launch after a crash.
- It leaves switches you turned off yourself alone.
- macOS applies a switch only to what it has recorded for an app. When a tool run from the app, such as a script from its terminal, has shown an icon, the app itself is missing there; TidyBar puts it back.
- If macOS changes the format of the list, TidyBar writes nothing.
- Hold ⌥ while opening TidyBar to keep every icon visible.

Hiding is per app: an app's icons hide together. The clock, Wi‑Fi and other Apple icons are managed in System Settings.

## Build

```bash
swift test
./scripts/install.sh
```

`install.sh` builds, signs with your own certificate if you have one, installs to `/Applications` and opens the app. `scripts/package-release.sh` makes the disk image.

- `Sources/TidyCore`: the list format, the hiding engine, settings and rules. No interface, covered by tests.
- `Sources/TidyBar`: the menu bar icon, panel, search and settings.
- `TidyBar --snapshots <folder>`, in a build made with `TIDYBAR_TOOLS=1`, takes screenshots of its real windows with example settings.

The text in the source is Turkish; `Resources/en.lproj` holds the English, and `scripts/check-strings.py` checks that nothing is missing.

## License

[MIT](LICENSE) © 2026 [umikabu](https://github.com/umikabu). See also [THIRD_PARTY.md](THIRD_PARTY.md).
