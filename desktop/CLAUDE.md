# desktop/: Windows and Linux app (Tauri v2 + Svelte 5)

The macOS app is the Swift package at the repo root and is the reference behavior. This app ports it to Windows and Linux only. Never modify Sources/, Package.swift, scripts/, Assets/, Localization/ or the macOS workflows.

## Architecture
- `src-tauri/src/core/`: pure Rust port of `Sources/QuotaKit` (models, decoder, CLI locator and runner, alerts). No tauri imports. Fully unit-tested.
- `src-tauri/src/` (outside core): Tauri glue: settings file, refresh loop, tray icon, commands and events.
- `src/lib/ipc.ts` mirrors by hand the JSON of `snapshot.rs` and `settings.rs`: change them together.
- `src/lib/`: TypeScript shared by both pages (i18n, formatting, IPC types).
- `src/panel/`, `src/settings/`: the two windows, Svelte 5 with runes.
- Localized text lives only in TypeScript (`src/lib/i18n.ts`), which reads `../Localization/Localizable.xcstrings` plus `src/lib/desktop-strings.json` for desktop-only strings. Rust sends codes, never user-facing text.

## Parity with macOS
- Behavior and constants come from the Swift sources; cite the Swift file in a comment only when the reason is not obvious.
- Rust tests read the shared fixtures in place: `concat!(env!("CARGO_MANIFEST_DIR"), "/../../Tests/QuotaKitTests/Fixtures/")`. Never copy fixtures.
- Golden files in `Tests/QuotaKitTests/Fixtures/expected/` are checked by both the Swift and the Rust tests.

## Commands
- `npm run tauri dev`: run the app.
- `ANTIGRAVITY_USAGE_DEMO=1 npm run tauri dev`: same with sample data, without the CLI and without writing `settings.json`.
- `npm run check && npm test`: types and front-end tests (in desktop/).
- `cargo fmt --check && cargo clippy --all-targets -- -D warnings && cargo test`: in desktop/src-tauri.

## Rules
- Add no dependency that the issue does not list.
- Every new non-trivial function in core/ gets a test. Port Swift tests 1:1 with the same expected values.
