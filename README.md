<div align="center">

<img src="docs/images/app-icon.png" width="128" alt="Antigravity Usage app icon: a blue progress ring around the Antigravity mark on a dark rounded square">

# Antigravity Usage

**Your Google Antigravity quota, one glance away in the macOS menu bar.**

[![CI](https://github.com/iMxSquash/antigravity-usage/actions/workflows/ci.yml/badge.svg)](https://github.com/iMxSquash/antigravity-usage/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![Platform: macOS 26+](https://img.shields.io/badge/platform-macOS%2026%2B-lightgrey.svg)

[Features](#features) · [Getting started](#getting-started) · [Usage](#usage) · [How it works](#how-it-works) · [Development](#development) · [Troubleshooting](#troubleshooting) · [Contributing](#contributing) · [License](#license)

</div>

Antigravity Usage is a native macOS menu bar app that shows how much of your Antigravity quota is left. A ring around the Antigravity mark tracks the most constrained limit, and a panel breaks down the 5-hour session and weekly limits of each quota group, with their reset times and your remaining AI credits. It reads everything through the official Antigravity CLI and never touches your credentials.

<table>
  <tr>
    <td align="center">
      <img src="docs/screenshots/panel-dark.png" width="320" alt="Panel in dark mode: Gemini selected, Session (5 h) at 38% resetting in 2 h 39 min, Weekly at 62% resetting Friday at 04:25, AI credits at 250, then About, Settings and Quit rows">
    </td>
    <td align="center">
      <img src="docs/screenshots/panel-light.png" width="320" alt="The same panel in light mode">
    </td>
  </tr>
  <tr>
    <td align="center">Panel, dark appearance</td>
    <td align="center">Panel, light appearance</td>
  </tr>
</table>

> [!NOTE]
> All screenshots were taken in [demo mode](#demo-mode), with sample data rather than a real account.

## Features

- **Menu bar ring**: the arc is the remaining (or used) share of the most constrained limit, or of the group and window (5-hour session or weekly) you choose. A dashed ring means the limit is reached. An optional tick shows how much of the window's time has elapsed.
- **Panel per quota group**: a Gemini / Claude & GPT switch (the groups reported by the CLI, the selection is remembered), Session (5 h) and Weekly bars with their reset times and a marker for the time elapsed in each window, and remaining AI credits with an Upgrade link when they run out.
- **Honest states**: a limit that does not currently apply reads "Not active" with the reason given by the CLI, and errors offer a retry while keeping the last known data visible.
- **Settings window**: refresh interval, launch at login, menu bar style with live previews, used or remaining percent, optional status colors, custom CLI path.
- **Notifications** (off by default) when remaining quota reaches 25%, 10% or the limit, and when a limit fully resets.
- **Optional session auto-start** (off by default) that starts an idle 5-hour window for you, with strict safety rules (see [Session auto-start](#session-auto-start)).
- **English and French** interface: follow macOS, or pick a language in Settings > General.
- **Native macOS 26 look**: system materials, text styles and semantic colors like the system's menu bar panels (Wi-Fi, Battery), light and dark appearance, the text size setting, and Antigravity's blue only as an accent. Value changes animate subtly, and not at all with Reduce Motion on.

## Getting started

### Stack

- Swift 6.2 and Swift Package Manager, no third-party dependencies.
- SwiftUI (`MenuBarExtra`, `Settings` scene) with AppKit for the About panel and the menu bar image.
- ServiceManagement (launch at login), UserNotifications, OSLog.
- Swift Testing for the unit tests.

### Prerequisites

- macOS 26 or later.
- To build: Xcode 27 or later, with a Swift 6.2 or later toolchain (`swift-tools-version: 6.2`).
- The Antigravity CLI, installed and signed in (run `antigravity` once in a terminal to sign in).

### Install from the DMG

1. Download `AntigravityUsage-x.y.z.dmg` from the [latest release](https://github.com/iMxSquash/antigravity-usage/releases/latest).
2. Open the DMG and drag **Antigravity Usage** to `/Applications`.
3. Open the app once. macOS blocks it because it is not notarized (no Apple Developer ID): close the warning, go to **System Settings > Privacy & Security**, scroll to Security and click **Open Anyway** next to "Antigravity Usage was blocked", then confirm with your password or Touch ID.

   Or remove the quarantine flag from a terminal, then open the app normally:

   ```sh
   xattr -dr com.apple.quarantine "/Applications/Antigravity Usage.app"
   ```

You only need to do this once: in-app updates keep working afterwards.

### Build from source

```sh
git clone https://github.com/iMxSquash/antigravity-usage.git
cd antigravity-usage
swift build                         # debug build
swift test                          # unit tests
./scripts/bundle.sh                 # release build wrapped in build/Antigravity Usage.app
open "build/Antigravity Usage.app"
```

The app lives in the menu bar only, with no Dock icon.

> [!TIP]
> Use the bundle rather than `swift run`: a plain `swift run` has no `.lproj` folders, so it always shows English, and it has no app icon.

### Deployment

Each [GitHub release](https://github.com/iMxSquash/antigravity-usage/releases) carries a `AntigravityUsage-x.y.z.dmg` (manual install) and a `AntigravityUsage-x.y.z.zip` (in-app updates), built by `.github/workflows/release.yml` when the release is published. To build it yourself instead:

1. Run `./scripts/bundle.sh` (set `VERSION=x.y.z` to override the default `1.1.0`). It writes `build/Antigravity Usage.app`, `build/AntigravityUsage-x.y.z.dmg` and `build/AntigravityUsage-x.y.z.zip`.
2. Open the DMG and drag the app to `/Applications` (or copy `build/Antigravity Usage.app` there).
3. Open it, then turn on **Launch at login** in Settings > General if you want it to start with your Mac.

Once installed, the app checks GitHub for a newer release at launch and once a day. When one is out, the panel shows **Update to Version x.y.z**: it downloads the release's zip, checks that it holds this app at that version with an intact signature, replaces the app in place and relaunches it. This needs the app in a folder you can write to, such as `/Applications` when you are an administrator; from a read-only place (the DMG itself, or a quarantined copy macOS runs from a random path) the row opens the release page instead.

> [!NOTE]
> The DMG is not notarized, so macOS blocks a downloaded copy the first time: see [Install from the DMG](#install-from-the-dmg) to open it anyway.

> [!IMPORTANT]
> The bundle has an ad-hoc signature only (no Developer ID). This project is not affiliated with or endorsed by Google: Antigravity and the Antigravity mark (used in the menu bar icon, app icon, `Assets/`, `docs/` images, `Sources/AntigravityUsage/AntigravityMark.swift` and `scripts/make-icon.swift`) are trademarks of Google, are not covered by the MIT license, and must be replaced by anyone distributing a build (see [Acknowledgements and trademarks](#acknowledgements-and-trademarks)).

There are no environment variables to configure: settings live in the app's preferences (`dev.elwen.antigravity-usage`).

## Usage

### Menu bar icon

<p align="center">
  <img src="docs/images/menubar-states.png" width="540" alt="Menu bar item in its monochrome Ring and % style at 62%, at 15%, and at 0% with a dashed ring, shown on a light menu bar and on a dark menu bar">
</p>
<p align="center"><em>Menu bar icon at 62%, at 15% and at a reached limit (dashed ring), on light and dark menu bars.</em></p>

- Styles: Ring and %, Ring, or %.
- Shows the remaining percent by default, or the used percent if you prefer.
- Status colors are optional: blue, amber at 20% or less left, red at the limit. Off by default: the icon is monochrome and adapts to the menu bar like system icons.

### Panel

Click the icon to open the panel. Pick a quota group, read each limit and when it resets, and check your AI credits.

- **Refresh**: the button in the header, or Command-R while the panel is open.
- **Footer rows**: Update to Version x.y.z (only when a newer release is out, see [Deployment](#deployment)), About, Settings (Command-Comma) and Quit (Command-Q).

### Settings

<table>
  <tr>
    <td align="center">
      <img src="docs/screenshots/settings-general.png" width="260" alt="Settings, General tab: language set to English, refresh every 10 minutes, launch at login, session auto-start switches for Gemini Models and Claude and GPT models, and the detected Antigravity CLI path with a custom path field">
    </td>
    <td align="center">
      <img src="docs/screenshots/settings-menu-bar.png" width="260" alt="Settings, Menu Bar tab: live previews of the Ring and %, Ring, and % styles with Ring selected, Show set to Gemini Models, Show used instead of remaining off, Status colors on">
    </td>
    <td align="center">
      <img src="docs/screenshots/settings-notifications.png" width="260" alt="Settings, Notifications tab: Enable notifications off, alerts for 25% left, 10% left, Limit reached and When a limit resets">
    </td>
  </tr>
  <tr>
    <td align="center">General</td>
    <td align="center">Menu Bar</td>
    <td align="center">Notifications</td>
  </tr>
</table>

- **General**: language (System, English or Français), refresh interval (1, 2, 5, 10, 15 or 30 minutes, 5 by default), launch at login, session auto-start per group, and the Antigravity CLI path (detected, or a custom one).
- **Menu Bar**: icon style, which limit to follow (a group or all of them, and the 5-hour session, the weekly limit or the most constrained one), used instead of remaining (text, ring and bars), elapsed time tick on the ring, status colors.
- **Notifications**: off by default. When turned on, macOS asks for permission, then each alert (25% left, 10% left, limit reached, limit resets) can be turned off on its own. Alerts compare two consecutive reports, so launching the app never notifies.

### About

<p align="center">
  <img src="docs/screenshots/about.png" width="320" alt="Standard macOS About panel: app icon, Antigravity Usage, version 0.1.0, and credits linking to Claude Usage Tracker by Hamed Elfayome with the Google trademark note">
</p>

The standard macOS About panel shows the version and the credits.

## How it works

- The app runs the Antigravity CLI in print mode with JSON output, for `/quota` then `/credits` (for example `antigravity -p "/quota" --output-format json`). Each call takes about 2 seconds.
- It refreshes on the interval set in Settings > General. Opening the panel also refreshes when the data is older than 60 seconds.
- The app never reads tokens or credentials: the CLI handles authentication.
- CLI output is logged to a single file, overwritten on each run: `~/Library/Caches/dev.elwen.antigravity-usage/cli.log`.

### How the CLI is found

A menu bar app does not inherit your shell `PATH`, so the app probes known locations in this order:

1. T3-managed installs under `~/.t3/tools/antigravity-acp/<platform>/versions/<hash>/antigravity`, newest completed install first.
2. `~/.local/bin`, `/opt/homebrew/bin`, then `/usr/local/bin`.

If none is found, the panel lists every path it searched.

To use a specific binary, set a custom path in Settings > General. When it is set, it is the only path tried, so a wrong path shows an error instead of silently using another binary. The same override can be set from a terminal:

```sh
defaults write dev.elwen.antigravity-usage cliPathOverride /path/to/antigravity
```

### Session auto-start

Like Claude Usage Tracker's auto-start, the app can start a group's 5-hour session window by itself, so the window is already counting down when you come back. It is off for every group by default (Settings > General), and each start uses a little of that group's quota.

- **When it acts**: only when the data shows an idle window: the 5-hour limit is active, untouched (100% left) and has no reset time, while the weekly limit still has quota. It re-reads the quota right before acting, so it never sends anything once the weekly limit is reached and cannot draw on AI credits.
- **What it sends**: the prompt "Reply with the single word OK. Do not use any tools." with the cheapest model of that group, picked from `antigravity models` among the models the group lists in its own description (for example Gemini 3.8 Flash or GPT-OSS 120B). If no such model is found, auto-start turns itself off for that group.
- **How the CLI runs**: with its terminal sandbox (`--sandbox`), plan mode requested (`--mode plan`, which the CLI may ignore in print mode), a 90-second limit, and a fresh empty folder in the app's caches as workspace. Permission prompts are never auto-approved, but tools the CLI allows by default are not verified to be blocked, hence the disposable workspace. The run appears in the CLI's conversation history.
- **Limits**: at most one attempt per group every 5 hours, even across restarts. After 2 failed attempts in a row it turns itself off, since a failed run may still have spent quota.
- **Self-check**: a started window shows a reset time. If the 5-hour window still shows none after the prompt and on the following refresh, a message does not start Antigravity's window, and auto-start turns itself off for that group with the reason shown in Settings. A successful start is shown in Settings and, when notifications are on, notified.

> [!WARNING]
> Whether a message starts Antigravity's window is not documented, and this cannot be confirmed until a weekly limit resets and a 5-hour window is idle. Changes to the 5-hour window are logged as evidence (see [Troubleshooting](#troubleshooting) for the log command).

### Languages

<p align="center">
  <img src="docs/screenshots/panel-fr.png" width="320" alt="The panel in French: Session (5 h) at 38 % with réinitialisation dans 2 h 39 min, Hebdomadaire at 62 %, Crédits IA at 250, and the À propos, Réglages and Quitter rows">
</p>
<p align="center"><em>The panel in French.</em></p>

The interface is in English (the development language) and French. By default it follows macOS; **Settings > General > Language** picks one for the app only. macOS chooses an app's language at launch, so a change shows a **Restart Now** button that reopens the app in the new language. The choice is stored as the app's own `AppleLanguages` preference, and a language forced at launch with `-AppleLanguages` wins over it. Dates, numbers and countdowns follow the same language. Text that comes from the CLI (group names, window names, the reason a limit is not active) is shown as the CLI sends it.

All strings live in one String Catalog, `Localization/Localizable.xcstrings`. It sits outside the SwiftPM targets on purpose: SwiftPM then creates no resource bundle, and `bundle.sh` compiles the catalog straight into the app with `xcrun xcstringstool compile`, so `Bundle.main` finds it.

To add a language:

1. Open `Localization/Localizable.xcstrings` in Xcode (or edit the JSON) and translate every key, including the plural variations.
2. Run `./scripts/bundle.sh` and check that `Contents/Resources/<code>.lproj` is in the app. `CFBundleLocalizations` and the Language menu are built from the compiled `.lproj` folders, so nothing else needs editing.

New strings in code use SwiftUI literals (`Text("...")`) or `String(localized: "...")`. To add their keys to the catalog, emit them from a clean build, then sync:

```sh
rm -rf /tmp/strings-build /tmp/strings && mkdir -p /tmp/strings
swift build --scratch-path /tmp/strings-build -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc /tmp/strings
xcrun xcstringstool sync Localization/Localizable.xcstrings --stringsdata /tmp/strings/*.stringsdata
```

> [!NOTE]
> The build must be clean (a fresh `--scratch-path`): an incremental build only emits the files it recompiles, and `sync` would mark the other keys as stale.

## Development

### Available scripts

| Command | Role |
| --- | --- |
| `swift build` | Debug build of the library and the app. |
| `swift test` | Runs the unit tests. |
| `./scripts/bundle.sh` | Builds a release binary, wraps it in an ad-hoc signed, menu-bar-only `build/Antigravity Usage.app` and packs it into `build/AntigravityUsage-x.y.z.dmg` and `build/AntigravityUsage-x.y.z.zip`, with `Assets/AppIcon.icns` as its icon and the compiled String Catalog (`en.lproj`, `fr.lproj`). The version defaults to `1.1.0` (override with `VERSION=x.y.z`). |
| `swift scripts/make-icon.swift <folder>` | Renders the dark and light 1024 px icon masters into a folder, from the same geometry as the menu bar ring. |

### Testing

```sh
swift test
```

57 tests (Swift Testing) cover the `QuotaKit` library:

- **CLILocator**: newest completed T3 install first, override used exclusively, fallback directories, every searched path listed when nothing is found.
- **CLIRunner**: print-mode arguments, a sandboxed prompt in plan mode that never skips permissions, sign-in detection, non-zero exits, and timeouts even when the CLI ignores SIGTERM.
- **QuotaDecoder**: live and partial output, disabled buckets, missing values, command failures, malformed JSON, credits, and the most constrained limit.
- **Headline bucket** and **elapsed fraction**: the limit the menu bar follows for a chosen group and window (never another window, even while the chosen one is paused), and the share of a window's time already elapsed.
- **QuotaAlertEvaluator**: threshold crossings, the most severe threshold only, resets versus partial recovery, per-group evaluation.
- **AppRelease**: reading GitHub's latest release, waiting while its zip is not attached yet, rejecting links that are not HTTPS, and comparing versions numerically (0.10.0 is newer than 0.9.0, a non-numeric version never is).
- **SessionAutoStart**, **ModelCatalog** and **Prompt result**: when auto-start may fire, the cheapest model per group, and reading a prompt's token usage.

### Demo mode

Demo mode replaces the quota and credits with sample data (`Sources/AntigravityUsage/DemoData.swift`) and never runs the CLI, so screenshots and demos never show a real account. Nothing is persisted: it only lasts for that launch.

```sh
open "build/Antigravity Usage.app" --args -DemoMode YES
# Force a language for the screenshots
open "build/Antigravity Usage.app" --args -DemoMode YES -AppleLanguages "(en)"
open "build/Antigravity Usage.app" --args -DemoMode YES -AppleLanguages "(fr)"
```

Quit any running instance first, or `open` brings it to the front instead of launching a new one with these arguments.

### Updating the screenshots

1. Launch the app in [demo mode](#demo-mode).
2. Open the panel from the menu bar, or open the Settings tab or About panel to capture.
3. Press Command-Shift-4, then Space, and click the window.
4. Save over the matching file in `docs/screenshots/`: `panel-dark.png`, `panel-light.png`, `panel-fr.png`, `settings-general.png`, `settings-menu-bar.png`, `settings-notifications.png`, `about.png`.
5. For the light and dark panel, switch Appearance in System Settings > Appearance and capture again.

### Regenerating the app icon

The icon is the menu bar ring drawn large: the remaining quota as an arc around the Antigravity mark. `scripts/make-icon.swift` renders the dark and light masters into `Assets/`, and `Assets/AppIcon.icns` (built from the dark master) is copied into the app by `bundle.sh`. To regenerate it:

```sh
swift scripts/make-icon.swift Assets
mkdir -p /tmp/AppIcon.iconset
for s in 16 32 128 256 512; do
  sips -z $s $s Assets/AppIcon-dark-1024.png --out /tmp/AppIcon.iconset/icon_${s}x${s}.png
  sips -z $((s*2)) $((s*2)) Assets/AppIcon-dark-1024.png --out /tmp/AppIcon.iconset/icon_${s}x${s}@2x.png
done
iconutil -c icns /tmp/AppIcon.iconset -o Assets/AppIcon.icns
```

### Project structure

```text
.
├── .github/                            CI workflow, issue and PR templates, Dependabot
├── Package.swift                       SwiftPM manifest: QuotaKit, the app, the tests (macOS 26)
├── Sources/
│   ├── QuotaKit/                       Library: finds and runs the CLI, decodes its output
│   │   ├── CLILocator.swift            Finds the CLI binary (override, T3 installs, bin directories)
│   │   ├── CLIRunner.swift             Runs the CLI in print mode with a timeout and a single log file
│   │   ├── QuotaDecoder.swift          Decodes the /quota, /credits and prompt JSON output
│   │   ├── QuotaModels.swift           Report, group, bucket and credits models
│   │   ├── QuotaAlerts.swift           Finds threshold and reset alerts between two reports
│   │   ├── SessionAutoStart.swift      Auto-start rule and cheapest-model choice
│   │   └── AppRelease.swift            Latest GitHub release and version comparison
│   └── AntigravityUsage/               The SwiftUI menu bar app
│       ├── AntigravityUsageApp.swift   App entry: menu bar extra and Settings scene
│       ├── AppLanguage.swift           Language choice (System, English, Français) and restart
│       ├── QuotaStore.swift            Quota state, polling and refresh
│       ├── AppUpdater.swift            Checks for a newer release and installs it in place
│       ├── DemoData.swift              Sample quota for demo mode
│       ├── AppSettings.swift           Preferences stored in UserDefaults
│       ├── SessionAutoStarter.swift    Runs session auto-start and checks its result
│       ├── QuotaNotifier.swift         Posts user notifications
│       ├── LaunchAtLogin.swift         Login item wrapper
│       ├── MenuBarLabel.swift          Menu bar item
│       ├── QuotaRing.swift             The ring drawing
│       ├── AntigravityMark.swift       The Antigravity mark shape
│       ├── QuotaPanelView.swift        The panel
│       ├── QuotaFormatting.swift       Levels, window names and reset time wording
│       ├── Theme.swift                 Accent and menu bar ring colors
│       ├── WarningLabel.swift          Inline warning used in Settings
│       ├── AboutPanel.swift            Standard About panel with credits
│       └── Settings/                   Settings window: tabs, General, Menu Bar, Notifications, auto-start
├── Tests/QuotaKitTests/                Unit tests for QuotaKit
│   └── Fixtures/                       CLI JSON samples (live quota, partial quota, credits)
├── Localization/                       Localizable.xcstrings: English and French strings
├── scripts/                            bundle.sh and make-icon.swift
├── Assets/                             Icon masters (dark, light) and AppIcon.icns
├── docs/
│   ├── images/                         App icon and menu bar states for this README
│   └── screenshots/                    Panel (dark, light, French), Settings tabs and About panel
├── LICENSE                             MIT license
├── CHANGELOG.md                        Release history
├── CONTRIBUTING.md                     Contribution workflow, conventions and checks
├── CODE_OF_CONDUCT.md                  Contributor Covenant 2.1
└── SECURITY.md                         Vulnerability reporting policy
```

## Troubleshooting

- **"Antigravity CLI not found"**: the panel lists every path searched. Install the CLI in one of them, or set a custom path in Settings > General (see [How the CLI is found](#how-the-cli-is-found)).
- **"Not signed in"**: run `antigravity` once in a terminal to sign in, then refresh.
- **Launch at login does not stick**: macOS may need your approval in System Settings > General > Login Items; Settings > General shows a warning when it does. It works best when the app is in `/Applications`.
- **No notifications**: they are off by default. If Settings > Notifications says they are blocked, allow them for Antigravity Usage in System Settings > Notifications.
- **Reading the logs**: the app logs to the unified log under its subsystem (credits and notification errors, auto-start attempts and outcomes, 5-hour window changes):

  ```sh
  log show --predicate 'subsystem == "dev.elwen.antigravity-usage"' --info --last 1d
  ```

  Raw CLI output of the last run is in `~/Library/Caches/dev.elwen.antigravity-usage/cli.log`.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for the workflow, commit conventions and local checks. All participants are expected to follow the [Code of Conduct](CODE_OF_CONDUCT.md).

- **Bugs and feature requests**: open an issue using the [issue templates](https://github.com/iMxSquash/antigravity-usage/issues/new/choose).
- **Security vulnerabilities**: report them privately following [SECURITY.md](SECURITY.md).

## Acknowledgements and trademarks

Inspired by [Claude Usage Tracker](https://github.com/hamed-elfayome/Claude-Usage-Tracker) by Hamed Elfayome (MIT). No code was reused.

This project is not affiliated with or endorsed by Google. Antigravity and the Antigravity mark (used in the menu bar icon, app icon, `Assets/`, `docs/` images, `Sources/AntigravityUsage/AntigravityMark.swift` and `scripts/make-icon.swift`) are trademarks of Google and are not covered by the MIT license. Anyone distributing a build of this app must replace the mark.

## License

Released under the [MIT License](LICENSE). Google's Antigravity name and mark are excluded from this license and remain trademarks of Google (see [Acknowledgements and trademarks](#acknowledgements-and-trademarks)).
