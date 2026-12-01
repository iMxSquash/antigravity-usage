# Contributing

Contributions, bug reports and feature requests are welcome. Please read the [Code of Conduct](./CODE_OF_CONDUCT.md) before participating.

## Setup

See [Getting started](./README.md#getting-started) in the README for prerequisites, building and running the app bundle.

## Workflow

1. Create a branch from `main` named `type/short-description` in kebab-case (for example `feat/export-history` or `fix/reset-countdown`).
2. Keep pull requests small and focused on one change.
3. Run the local checks before opening a pull request.
4. Open a pull request against `main` and fill in the pull request template.
5. CI must pass before a pull request can be merged. Pull requests are merged with squash and merge.

## Commit messages

Follow [Conventional Commits](https://www.conventionalcommits.org/):

```text
type(scope): description
```

- Imperative mood, lowercase, no final period, 72 characters maximum.
- Scope is optional.
- Allowed types: `feat`, `fix`, `docs`, `style`, `refactor`, `perf`, `test`, `build`, `ci`, `chore`, `revert`.

## Local checks

Run these commands from the repository root before opening a pull request:

```sh
swift build
swift test
./scripts/bundle.sh
```

## Code standards

- **Swift 6 concurrency**: follow the strict concurrency model used across the codebase (`swift-tools-version: 6.2`).
- **Dependencies**: the package has no third-party dependencies. Do not add one without discussing it in an issue first.
- **Tests**: write unit tests with Swift Testing in `Tests/QuotaKitTests`. Every bug fix must come with a regression test.
- **Localization**: all user-facing strings go through `Localization/Localizable.xcstrings` with both English and French translations. Follow the [Languages](./README.md#languages) section of the README to emit and sync keys from a clean build.
- **UI and screenshots**: when a change affects the interface, retake the affected screenshots in demo mode by following [Updating the screenshots](./README.md#updating-the-screenshots).

## Reporting bugs and requesting features

Use the GitHub [issue templates](https://github.com/iMxSquash/antigravity-usage/issues/new/choose) (bug report or feature request).

For security vulnerabilities, see [SECURITY.md](./SECURITY.md) and report privately rather than opening a public issue.
