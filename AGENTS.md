# AGENTS.md

Instructions for AI agents. Pick the part that matches the task.

## Installing, updating or setting up Claude++ for a person

Follow [docs/agent-guide.md](docs/agent-guide.md). It has every command, the expected output, the errors, and what you must never touch. You don't
need to clone this repository for it.

## Working on this repository

Claude++ is a macOS menu bar app in Swift (AppKit and SwiftUI, macOS 14+, no third-party dependencies). It runs several Claude Desktop accounts side by
side: each profile is the original Claude.app started with `--user-data-dir` and `CLAUDE_CONFIG_DIR` of its own.

| Task | Command |
|---|---|
| Once after cloning | `git config core.hooksPath tools/hooks` (blocks secrets and personal data in commits) |
| Check that the code compiles (quick, Apple silicon only; `--dist` builds Intel too) | `xcrun swiftc -typecheck -swift-version 5 -target arm64-apple-macos14.0 -parse-as-library -module-name ClaudePlusPlus Sources/App/*.swift` |
| Build the release DMG in `./dist` | `./build.sh --dist` |
| Build, install to `~/Applications`, restart Claude++ | `./build.sh` (replaces the person's installed Claude++: ask first) |
| Draw the menu and windows as pictures | `<app>/Contents/MacOS/ClaudePlusPlus --render-update-preview <new folder for the pictures>` |

Where things are: what each file does, how to check a change and the conventions are in [CONTRIBUTING.md](CONTRIBUTING.md). The behavior people rely on
is in [README.md](README.md), the changes in [CHANGELOG.md](CHANGELOG.md).

Rules, without exceptions:

1. Never change, copy, move or re-sign Claude.app.
2. Never change or delete `~/Library/Application Support/Claude` or `~/.claude`. In tests, don't delete folders recursively when they can hold links to them.
3. Never start a second Claude on a data folder that is in use. When a running Claude can't be identified, start nothing.
4. Never read, print, log or commit account addresses, chat contents, sign-in data or names of real profiles.
5. Send nothing about the person or their Mac anywhere.
6. Texts in the app are English in the code, with a Czech line in `Resources/cs.lproj/Localizable.strings` for each. Everything else in this repository
   is in English only.
7. Commit or push only when the person asks. Issues and pull requests on GitHub only with their consent.
8. A change people can see also updates `README.md`, `docs/agent-guide.md` and `CHANGELOG.md`.

The repository has no automated test suite yet. Say what you checked and how, and what you could not check.
