# Security Policy

## Supported versions

The `main` branch and the latest `0.1.x` release tag receive security updates. Older releases are not supported.

| Version | Supported |
| --- | --- |
| `main` | Yes |
| Latest `0.1.x` tag | Yes |
| Older tags | No |

## Scope

Antigravity Usage never reads or stores tokens or credentials: the Antigravity CLI handles authentication. The app runs the local CLI binary and writes the latest CLI output to `~/Library/Caches/dev.elwen.antigravity-usage/cli.log`. When enabled, session auto-start runs a prompt through the CLI in a sandboxed disposable workspace. Issues involving CLI invocation, the custom CLI path override or that log file are in scope.

## Reporting a vulnerability

Please do **not** open a public GitHub issue for security vulnerabilities.

Report it privately via [GitHub Security Advisories](https://github.com/iMxSquash/antigravity-usage/security/advisories/new) ("Security" tab > "Report a vulnerability"), or by email to contact@elwen.dev.

Please include:

- A description of the vulnerability and its potential impact.
- Steps to reproduce (configuration, commands or relevant log output).
- Any suggested fix, if you have one.

## Response process

- Acknowledgement within 7 days.
- Fix and release as soon as possible depending on severity.
- Coordinated disclosure: please do not publish details before a fix is available. Credit is given in the release notes if you wish.
