# CLAUDE.md

Antigravity Usage is a native macOS 26+ menu bar app that shows the remaining Google Antigravity quota, read through the official Antigravity CLI (Swift 6.2, SwiftPM, SwiftUI with some AppKit, no third-party dependency).

The owner's general conventions live in the parent `CLAUDE.md` (`~/Documents/Personnel/CLAUDE.md`) and apply here. This file only adds what is specific to this repository.

## Read first

1. [README.md](README.md): features, how the CLI is found and run, session auto-start rules, localization, demo mode, project structure.
2. [CONTRIBUTING.md](CONTRIBUTING.md): branch and commit format, local checks, code standards.
3. [.claude/ship/profile.md](.claude/ship/profile.md) (in French): architecture, where shared code lives, test helpers, pitfalls. The checks run by the gate are in [config.json](.claude/ship/config.json).
4. [SECURITY.md](SECURITY.md): security scope and private reporting.
5. [CHANGELOG.md](CHANGELOG.md): release history.

## Current state

- The macOS app is published: latest release `v1.1.1` (2026-12-04).
- A Windows and Linux port (Tauri v2 and Svelte 5, in `desktop/`) is tracked in issues #7 to #20. The app scaffold is in place (#8); its conventions are in [desktop/CLAUDE.md](desktop/CLAUDE.md).
- #7 is a manual check of the CLI on Windows and Linux, done by the owner. Its comments override the defaults written in the other issues: read them before starting any desktop issue.
- Next step: #7, and the Rust port of the quota models and decoder (#9).
- Open points:
  - #7 has no results yet, and session auto-start on desktop (#20) is blocked until it does.
  - The updater signing key and its secrets must be created by the owner before #18.
  - Whether a message really starts Antigravity's 5-hour window is still unconfirmed (see the README).
  - `SECURITY.md` still lists `0.1.x` as the supported release, and the README gives `1.1.0` as the default version of `bundle.sh` (it is `1.1.1`).

## Rules specific to this repository

- `main` is protected: work on a `type/short-description` branch, open a PR, wait for `ship-gate` and `build-and-test` to be green, then squash merge.
- On a working branch, commit, push and open the PR without asking. This overrides the global rule.
- Never commit or push to `main`. Never merge, tag or release without an explicit request (`automerge: oui` from the ship pipeline is one).
- Ask before adding a dependency, unless the issue being worked on lists it.
- Update the documentation in the same change: `README.md` and `CHANGELOG.md` for anything visible, screenshots retaken in demo mode when the UI changes.
- Before opening a PR, commit everything and run `python3 .claude/ship/gate.py`.
- Logic worth testing goes in `Sources/QuotaKit`, the only target with tests. Every bug fix comes with a regression test.
- Every user-facing string goes in `Localization/Localizable.xcstrings`, in English and French. Sync keys from a clean build, as described in the README.
- Publishing a GitHub release triggers `release.yml`, which builds and attaches the DMG and the zip.
- Desktop issues never change the macOS app (`Sources/`, `Package.swift`, `scripts/`, `Assets/`, `Localization/`, `ci.yml`, `release.yml`). Outside `desktop/`, change only the files the issue lists.
- Swift and Rust tests will share the fixtures in `Tests/QuotaKitTests/Fixtures/` and the golden files that #9 adds in `expected/`. Read them in place, never copy them.

## Invariants not to break

- The app never reads or stores tokens or credentials: the CLI handles authentication.
- `QuotaKit` never imports the app or any UI framework.
- Tests never run the real CLI, and screenshots never show a real account (demo mode only).
- Session auto-start is off by default. `SessionAutoStart.shouldStart` is not loosened, and the quota is read again right before the prompt, so it cannot spend paid AI credits.
- The auto-start prompt runs with `--sandbox`, in a fresh empty workspace, and permission prompts are never auto-approved.
- Background refreshes pause from sleep until 30 seconds after a full wake, and stop after a sign-in error until an explicit refresh. Otherwise the CLI opens sign-in pages in the browser.
- A custom CLI path is the only path tried, with no fallback.
- The menu bar follows only the chosen window and never switches to another one.
- The bundle identifier `dev.elwen.antigravity-usage` does not change: it holds users' preferences, and the updater checks it.
- The macOS updater installs the first `.zip` asset of the latest release: never attach another `.zip` to a release.

## Where tasks are tracked

GitHub issues, linked to the Macro project `antigravity-usage`.
