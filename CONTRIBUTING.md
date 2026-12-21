# Contributing

Bug reports and tests on other setups are the most useful help, above all from Intel Macs, macOS 14 and 15, and after Claude Desktop updates.

## Report a bug

Open an [issue](https://github.com/CzechPrint3D/claude-plus-plus/issues) and say what you did, what happened, and your versions of macOS, Claude Desktop and Claude++.
This prints the installed Claude version, a waiting Claude update and the data folder of every running Claude instance:

```sh
/Applications/Claude++.app/Contents/MacOS/ClaudePlusPlus --diagnose
```

If you built Claude++ yourself, it is in `~/Applications` instead. Read the output before you paste it and remove profile names you do not
want to share. Report security problems privately, see [SECURITY.md](SECURITY.md).

## Develop

You need macOS 14 or newer, Xcode or the Command Line Tools (`xcode-select --install`), and Claude Desktop installed. There are no third-party
dependencies.

```sh
git config core.hooksPath tools/hooks   # once: keeps secrets and personal data out of commits
```

```sh
./build.sh              # build (Apple silicon + Intel), install to ~/Applications and launch
./build.sh --no-launch  # the same without launching
./build.sh --dist       # release DMG in ./dist
```

`./build.sh` replaces the Claude++ in `~/Applications` and restarts it; Claude and its profiles keep running. If you also have Claude++ in
`/Applications` (where the installer puts it), keep only one of them.

The code and its comments are in English. The English texts in the code are the keys of the translations in `Resources/<language>.lproj`, so a new
or changed text needs a new line in `Resources/cs.lproj/Localizable.strings`. The icons are drawn by the code itself, nothing is taken from Claude.app.
Issues and pull requests in English, please.

### Check a change

- `ClaudePlusPlus --render-update-preview <folder>` and `--render-ui-preview <folder>` (any new folder for the pictures) draw the menu cards and the windows as pictures, light and dark.
- `ClaudePlusPlus --diagnose` prints the running Claude instances and a waiting Claude update, and changes nothing.
- Windows and the menu also have to be tried in the running app: a picture can look right while the window has no size on screen (1.4.1 on macOS 27.3).

### What each file does

| File | What it does |
|---|---|
| `Sources/App/App.swift` | entry point, settings window, `claudeplusplus://` URL |
| `Sources/App/ClaudeControl.swift` | finding instances (process arguments via `sysctl KERN_PROCARGS2`, folder identity), activating, launching |
| `Sources/App/ProfileStore.swift` | profiles, configuration, instance state, account colors, sign-in flow |
| `Sources/App/UpdateFlow.swift`, `UpdateProgress.swift` | waiting Claude updates (ShipIt), "Update Claude" and its progress window |
| `Sources/App/ClaudeChangelog.swift` | what's new in Claude, from the changelog on claude.com |
| `Sources/App/NotificationClicks.swift` | notification clicks that reached the wrong profile |
| `Sources/App/SelfUpdate.swift` | new versions of Claude++ from GitHub: check, verify, install |
| `Sources/App/CLI.swift`, `AppSettings.swift` | commands; language and appearance |
| `Sources/App/Model.swift` | data model, configuration checks, paths, palette |
| `Sources/App/AccountDetector.swift` | account domain from `.claude.json` or Claude's IndexedDB (read-only) |
| `Sources/App/Icons.swift` | icons for the app, the profiles and the menu bar |
| `Sources/App/StatusMenu.swift`, `MenuEvents.swift` | menu bar icon and menu; the cards, badges and limit rings |
| `Sources/App/UsageLimits.swift`, `ChatActivity.swift` | what is left of the limits; chats that work or wait |
| `Sources/App/ManageView.swift`, `Flows.swift` | profile window, dialogs |
| `Sources/App/UpdatePreview.swift` | pictures of the update windows and the menu for checking the look |

### Rules that keep people's data safe

- Never change, copy or re-sign Claude.app, only start it with a data folder of its own.
- Never change, move or delete the data of the default profile (`~/Library/Application Support/Claude`, `~/.claude`).
- Never start a second Claude on a data folder that is already in use. If a running Claude cannot be identified, start nothing.
- Delete a profile's data only to the Trash, after two confirmations.
- Read only the domain of an account; never store or log the full address, or what a chat says.
- Send nothing about the person or their Mac. The only requests are those listed in the [README](README.md#security-and-privacy).
- Names of profiles and paths are private in the system log (`privacy: .private`).
