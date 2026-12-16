# Claude++

Use several [Claude Desktop](https://claude.ai/download) accounts at the same time on macOS, for example work and personal, without
signing out. A small menu bar app that starts and switches between Claude profiles.

> **Unofficial.** Not made, endorsed or supported by Anthropic. "Claude" is a trademark of Anthropic PBC. Claude++ contains no Claude code
> and does not modify the app: every profile is the original, unmodified Claude.app.

![The profile window](docs/preview.png)

## What it can do

- **Profiles side by side.** Each profile is Claude.app started with its own data folder (`--user-data-dir`) and its own Claude Code
  configuration (`CLAUDE_CONFIG_DIR`), so each one has its own sign-in, chats, settings, plugins and MCP servers. The default profile is
  your existing Claude, started without parameters; Claude++ never changes its data.
- **Switch from the menu bar.** Click a profile (or press ⌘1–⌘9) to bring its window to front, even a closed or hidden one, or to start it.
  The menu bar icon takes the color and name of the profile in front.
- **Color by account.** Optionally, profiles signed in with an account from a given e-mail domain always get one color (for example all
  company accounts orange). Only the domain is read, never the full address.
- **Shared memory for Claude Code.** `CLAUDE.md`, project memory (`projects`) and `skills` are linked from `~/.claude`, so every profile
  sees the same instructions and projects while keeping its own sign-in.
- **Claude updates with several profiles.** Claude installs an update only after *all* its instances have quit, but "Relaunch to update" and
  the automatic overnight update quit only one. Claude++ shows **Aktualizovat Clauda** (Update Claude) in the menu when an update is
  waiting: it quits every profile like ⌘Q, waits for the install and starts again the profiles that were running, each with its own data.
  After an automatic update it restarts the profiles that were quit for it.
- **Manage profiles:** add, rename, color, remove. A removed profile's data goes to the Trash only after two confirmations.

The app's interface is in Czech. The main menu items are translated in this README.

## Install

You need macOS 14 or newer and [Claude Desktop](https://claude.ai/download). Apple silicon and Intel.

1. Download `Claude++-<version>.dmg` from [Releases](https://github.com/CzechPrint3D/claude-plus-plus/releases), open it and drag Claude++ to
   Applications. If you have an older version, quit it first (menu bar icon > **Ukončit Claude++**) and choose Replace. Profiles and
   settings are kept.
2. Open Claude++. On first launch macOS says it cannot verify the app, because it is ad-hoc signed and not notarized. Click Done.
3. Open **System Settings > Privacy & Security**, scroll down and click **Open Anyway** next to "Claude++". Needed once.
   In Terminal the same is `xattr -dr com.apple.quarantine /Applications/Claude++.app`.
4. The Claude++ icon appears in the menu bar.

**Add an account:** menu bar icon > **Správa profilů…** (Manage profiles) > **Přidat profil** (Add profile), choose a name and a color. The
profile opens in its own Claude window. Sign in there with e-mail and type the code from the e-mail into that window.

**Launch at login:** **Spouštět po přihlášení do macOS** in the menu.

## Menu

| Item | What it does |
|---|---|
| profile names | bring the profile's window to front, or start it; ⌘1–⌘9 |
| Aktualizovat Clauda na … – restartovat profily… | Update Claude: quit all profiles, install the waiting update, start them again |
| Přihlásit profil | Sign in a profile: tips, and optionally quit the other instances for Google sign-in |
| Dokončit přihlášení | Finish sign-in: start again the instances quit for it |
| Správa profilů… | Manage profiles (⌘,) |
| Spouštět po přihlášení do macOS | Launch at login |
| Ukončit Claude++ | Quit |

## Configuration

`~/Library/Application Support/Claude++/profiles.json`:

```json
{
  "accountColors": [{ "label": "Company", "domains": ["company.com"], "color": "#FA6831" }],
  "profiles": [
    { "id": "default", "name": "Work", "color": "#D97757" },
    { "id": "…", "name": "Personal", "color": "#3B82F6", "dataFolder": "Claude-Personal", "codeConfigFolder": ".claude-personal" }
  ],
  "version": 1
}
```

- `dataFolder`: one folder starting with `Claude-` in `~/Library/Application Support`. The default profile (`"id": "default"`) has none.
- `codeConfigFolder` (optional): one folder starting with `.claude-` in your home folder, passed to Claude as `CLAUDE_CONFIG_DIR`.
- `accountColors` (optional): a profile signed in with an account from one of the domains always has that color. A new installation has no
  rules. After editing the file choose **Správa profilů > Další > Znovu načíst konfiguraci** (reload).
- The whole file is checked when it is loaded. An invalid file is never overwritten, and changes are refused until it is fixed.

`claudeplusplus://open?id=<profile id>` brings a profile to front or starts it, for example from Shortcuts. Nothing else can be triggered from
outside.

## Good to know

- **Sign in with e-mail.** Google sign-in returns to Claude through a `claude://` link, and macOS delivers it to only one running instance.
  For Google, use **Přihlásit profil**: it can quit the other instances for the moment and start them again afterwards.
- **Notifications.** Clicks on Claude notifications also reach only one instance, so another profile may say the chat is not available. Turn
  notifications off in the profile you use less.
- **Dock and ⌘Tab** show the Claude icon for every instance. A different icon would need a modified Claude.app, which would break its
  signature, its keychain access and updates.
- **The sessions sidebar** is separate for each profile and account.
- **Tested** with Claude Desktop 18 and 19 on macOS 27, on Apple silicon. Reports from other setups are welcome, especially Intel Macs.

## Security and privacy

- **Claude++ sends nothing anywhere.** It has no telemetry and opens no network connection.
- **It never starts a second Claude on the same data.** Claude does not block that, and it could damage the data. Claude++ reads the
  arguments of running Claude processes and compares folders by their identity (device and inode), so a symbolic link or a different
  letter case cannot fool it. If any Claude process cannot be read, it starts nothing.
- **The default profile's data is only read**: Claude++ never changes, moves or deletes `~/Library/Application Support/Claude` or
  `~/.claude`, and never changes, copies or re-signs Claude.app. By design, though, Claude Code in another profile writes to
  `~/.claude/projects` and `~/.claude/skills` through the shared links. To keep a profile fully separate, delete those two links in its
  `~/.claude-<name>` folder (the data in `~/.claude` stays).
- **Reading the account:** to color profiles it reads the e-mail domain from Claude's `.claude.json` or local database, read-only. Only the
  domain is kept in memory; the full address is not stored or logged.
- **Deleting:** a profile's own folders go to the Trash, only after two confirmations, and only the folders the dialog showed.
- **Environment:** at start Claude++ removes inherited `CLAUDE*` and `ANTHROPIC*` variables, so profiles do not get the account or session
  of the program that started Claude++ (for example a Claude Code session).
- **Files from other programs** (Claude's update state and log) are read only as regular files of limited size; links, pipes and paths
  outside Claude's update folder are ignored.
- **Signed ad hoc with the hardened runtime**, so other programs cannot load code into Claude++ and use its permission to send Claude the
  "reopen window" event. The app is not notarized, so macOS asks you to allow it once. You can build it yourself from this repository
  instead.

Found a security problem? See [SECURITY.md](SECURITY.md).

## Troubleshooting

| Problem | Solution |
|---|---|
| A profile shows the wrong account, or one account appears twice | Usually a profile quit for a Claude update and another one is in front. Use **Aktualizovat Clauda** in the menu instead of "Relaunch to update". |
| "Some Claude instance cannot be recognized, nothing is started" | A Claude process is just quitting. Try again in a few seconds. |
| The chat is "not available" after clicking a notification | The click reached another profile, see *Notifications* above. |
| A profile does not start after an update | Open it from the menu. Please report it in the [issues](https://github.com/CzechPrint3D/claude-plus-plus/issues). |

## Build

macOS 14+ and Xcode or the Command Line Tools (`xcode-select --install`). No third-party dependencies.

```sh
./build.sh              # build (Apple silicon + Intel), install to ~/Applications and launch
./build.sh --no-launch  # the same without launching
./build.sh --dist       # DMG and zips in ../Pro kolegy/
```

The build draws the app icon from your installed Claude.app, so Claude Desktop must be installed. `ClaudePlusPlus --diagnose` prints the
running instances and a waiting Claude update. Comments in the source are in Czech.

```sh
git config core.hooksPath tools/hooks
```

The hook in `tools/hooks` keeps secrets and personal data out of commits.

| File | What it does |
|---|---|
| `Sources/App/App.swift` | entry point, menu bar (SwiftUI `MenuBarExtra`), settings window, `claudeplusplus://` URL |
| `Sources/App/ClaudeControl.swift` | finding instances (process arguments via `sysctl KERN_PROCARGS2`, folder identity), activating, launching |
| `Sources/App/ProfileStore.swift` | profiles, configuration, instance state, account colors, sign-in flow |
| `Sources/App/UpdateFlow.swift` | waiting Claude updates (ShipIt) and "Update Claude" |
| `Sources/App/Model.swift` | data model, configuration checks, paths, palette |
| `Sources/App/AccountDetector.swift` | account domain from `.claude.json` or Claude's IndexedDB (read-only) |
| `Sources/App/Icons.swift` | icons for the app, the profiles and the menu bar |
| `Sources/App/MenuContent.swift`, `ManageView.swift`, `Flows.swift` | menu, profile window, dialogs |

Bug reports and tests on other setups are welcome in the [issues](https://github.com/CzechPrint3D/claude-plus-plus/issues).
See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

Made by [Czech Print 3D](https://www.czechprint3d.cz). [MIT](LICENSE). Changes: [CHANGELOG.md](CHANGELOG.md).
