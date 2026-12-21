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
- **See what is going on.** A colored card in the menu and a badge in the menu bar show a waiting Claude update, a new Claude++, or a Claude
  Code chat that waits for your answer in a profile you are not looking at.
- **What is left of your limits.** A ring around each profile's icon shows what is left of its weekly limit, from the last value Claude
  itself saved.
- **Color by account.** Optionally, profiles signed in with an account from a given e-mail domain always get one color (for example all
  company accounts orange). Only the domain is read, never the full address.
- **Shared memory for Claude Code.** `CLAUDE.md`, project memory (`projects`) and `skills` are linked from `~/.claude`, so every profile
  sees the same instructions and projects while keeping its own sign-in.
- **Claude updates with several profiles.** Claude installs an update only after *all* its instances have quit, but "Relaunch to update" and
  the automatic overnight update quit only one. Claude++ shows a blue card with **Update…** when an update is
  waiting: it quits every profile like ⌘Q, waits for the install and starts again the profiles that were running, each with its own data.
  A window shows each step, how long it takes and what Claude++ is waiting for, and offers to force quit a profile that does not quit.
  After an automatic update it restarts the profiles that were quit for it.
- **What's new in Claude.** After an update Claude++ lists the Claude Desktop entries of the official
  [changelog](https://claude.com/changelog?surface=desktop) since your previous update (Anthropic publishes no notes per version).
- **Notification clicks reach the right profile.** macOS hands a click on a Claude notification to any running instance, so a profile
  could open a session it does not have ("not available"). Claude++ notices it in Claude's log within a second and opens the session in
  the profile that has it. When macOS delivers the click to the right profile but then brings another Claude window to front, Claude++
  brings the right one back.
- **Updates itself.** Claude++ checks GitHub once a day and offers a new version with its release notes. It installs it only when you
  click **Update**, verifies it and restarts itself; the Claude windows keep running.
- **Set up by an AI agent or from the command line.** `ClaudePlusPlus --add-profile`, `--list` and other commands, see below.
- **Manage profiles:** add, rename, color, remove. A removed profile's data goes to the Trash only after two confirmations.

**English and Czech.** Claude++ follows the language of macOS; pick another one in the menu (**Settings › Language**). Its windows follow the
light or dark mode of macOS, or the one you pick (**Appearance**).

## Install

You need macOS 14 or newer and [Claude Desktop](https://claude.ai/download). Apple silicon and Intel.

**One command** (installs, or updates any older version, including 1.2.0 and older that cannot update themselves):

```sh
curl -fsSL https://raw.githubusercontent.com/CzechPrint3D/claude-plus-plus/main/install.sh | sh
```

The [script](install.sh) downloads the latest release, checks its SHA-256 against GitHub, checks the app inside, replaces Claude++ (only
Claude++, Claude keeps running) and starts it. Profiles and settings are kept.

**With an AI agent** (Claude Code, Claude Desktop, Codex, Cursor…): ask it

> Install Claude++ on this Mac, or update it, and help me set it up. Follow
> https://github.com/CzechPrint3D/claude-plus-plus/blob/main/docs/agent-guide.md

The [agent guide](docs/agent-guide.md) tells it every step and what it must never touch.

**By hand:** download `Claude++-<version>.dmg` from [Releases](https://github.com/CzechPrint3D/claude-plus-plus/releases), open it and
drag Claude++ to Applications (quit an older Claude++ first and choose Replace). On first launch macOS says it cannot verify the app,
because it is ad-hoc signed and not notarized: click Done, then **System Settings > Privacy & Security > Open Anyway** next to
"Claude++". Needed once.

The Claude++ icon appears in the menu bar. From then on Claude++ offers its own updates.

**Add an account:** menu bar icon > **Manage Profiles…** > **Add Profile**, choose a name and a color. The
profile opens in its own Claude window. Sign in there with e-mail and type the code from the e-mail into that window.

**Launch at login:** **Settings › Open at Login** in the menu.

## Command line

The app's executable also takes commands, for you or an AI agent (`/Applications/Claude++.app/Contents/MacOS/ClaudePlusPlus`):

| Command | What it does |
|---|---|
| `--list [--json]` | profiles, running state, account domain, settings |
| `--add-profile NAME [--color C] [--shared-code-settings]` | new profile (with its own Claude Code settings unless told otherwise) |
| `--rename PROFILE NEW_NAME`, `--set-color PROFILE C` | rename, recolor (`#RRGGBB` or orange, claude, blue, green, purple, pink, yellow, teal, red, brown, gray) |
| `--remove-profile PROFILE` | remove it from Claude++, keeping its data |
| `--open PROFILE` | bring to front or start, for example to sign in |
| `--account-color LABEL C DOMAIN[,DOMAIN]`, `--remove-account-color LABEL` | color by e-mail domain |
| `--launch-at-login on\|off\|status`, `--offer-updates on\|off\|status` | settings |
| `--language auto\|en\|cs\|status`, `--appearance auto\|light\|dark\|status` | language and appearance of the app |
| `--update [--no-launch]` | install the latest Claude++ from GitHub now (verified) |
| `--diagnose`, `--claude-changelog [YYYY-MM-DD]`, `--check-self-update` | checks |
| `--notification-clicks [LOGFILE]` | notification clicks that reached a profile without that session, and the profile that has it |

They apply the same checks as the app, and a running Claude++ picks up the changes by itself. A profile's data can be deleted only in the
app, after two confirmations.

## Menu

![The menu with a card for a Claude update, a new Claude++ and a chat waiting for an answer](docs/menu.png)

At the top is a colored card when something needs attention: a Claude update (and its progress), a new Claude++, a chat waiting for your
answer, a sign-in to finish, a limit that is running out or an error. With more than one, the others are rows under the card. The menu bar
icon gets a small badge in the same color.

| Item | What it does |
|---|---|
| profiles | bring the profile's window to front, or start it; ⌘1–⌘9. Under the name: its state and what is left of the weekly limit, also as a ring around the icon (green, orange from 40%, red from 15%; gray when the value is over 5 hours old, dotted when there is none) |
| Sign In to a Profile › | tips, and optionally quit the other instances for Google sign-in |
| Manage Profiles… | add, rename, color, remove profiles (⌘,) |
| Settings › Open at Login | start Claude++ when you log in |
| Settings › Limits in the Menu | Weekly Limit, Weekly and 5-Hour Limit, Off |
| Settings › Language, Appearance | Automatic (System), English, Čeština; Automatic (System), Light, Dark |
| Settings › Check for Claude++ Updates, Offer New Versions from GitHub | check now; turn the daily check on or off |
| Claude++ X.Y.Z (gray) | the installed version |
| Quit Claude++ | quit (Claude keeps running) |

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
  rules. A running Claude++ reloads the file when it changes.
- The whole file is checked when it is loaded. An invalid file is never overwritten, and changes are refused until it is fixed.

`claudeplusplus://open?id=<profile id>` brings a profile to front or starts it, for example from Shortcuts. Nothing else can be triggered from
outside.

## Good to know

- **Sign in with e-mail.** Google sign-in returns to Claude through a `claude://` link, and macOS delivers it to only one running instance.
  For Google, use **Sign In to a Profile**: it can quit the other instances for the moment and start them again afterwards.
- **Notifications.** Clicks on Claude notifications also reach only one instance. For Code and Cowork sessions Claude++ then opens the
  session in the right profile, and when you next switch to the profile that got the click, it opens again the session that profile
  showed before. Clicks on other notifications are not forwarded.
- **Dock and ⌘Tab** show the Claude icon for every instance. A different icon would need a modified Claude.app, which would break its
  signature, its keychain access and updates.
- **The sessions sidebar** is separate for each profile and account.
- **Tested** with Claude Desktop 18 and 19 on macOS 27, on Apple silicon. Reports from other setups are welcome, especially Intel Macs.

## Security and privacy

- **Network: three read-only requests, nothing about you.** Once a day Claude++ asks GitHub's public API for the latest release of this
  repository (`api.github.com`, turn it off in the menu or with `--offer-updates off`). It downloads a new version from GitHub only when you
  click **Update** or **Install and Restart**. When Claude is updated, or when you click **What's New**, it reads the public changelog page on
  `claude.com`. Requests carry `User-Agent: Claude++/<version>` and nothing about you, your accounts, your Mac or your use of Claude. There is no
  telemetry.
- **Updates of Claude++ are verified:** the DMG must match the SHA-256 GitHub publishes for it, and the app inside must have the right bundle
  id, version and an intact signature, or nothing is replaced. The same holds for `install.sh`. This proves that you get the file published in
  this repository. It can't prove more than that: the trust is in the repository, whose releases can't be changed once they are published.
- **It never starts a second Claude on the same data.** Claude does not block that, and it could damage the data. Claude++ reads the
  arguments of running Claude processes, and from their environment only `CLAUDE_CONFIG_DIR`, and compares folders by their identity (device and inode), so a symbolic link or a different
  letter case cannot fool it. If any Claude process cannot be read, it starts nothing.
- **The default profile's data is only read**: Claude++ never changes, moves or deletes `~/Library/Application Support/Claude` or
  `~/.claude`, and never changes, copies or re-signs Claude.app. By design, though, Claude Code in another profile writes to
  `~/.claude/projects` and `~/.claude/skills` through the shared links. To keep a profile fully separate, delete those two links in its
  `~/.claude-<name>` folder (the data in `~/.claude` stays).
- **Reading the account:** only with a color rule, in the Manage Profiles window and for `--list`, it looks up the e-mail domain in Claude's
  `.claude.json` or local database, read-only. Only the domain is kept, in memory; the full address is not kept, stored or logged.
- **Reading limits and waiting chats:** what is left of a limit comes from `plan-usage-history.json`, which Claude keeps in each profile's
  data folder (only the percentages and the time are kept). Whether a chat works or waits comes from Claude's log `~/Library/Logs/Claude/main.log`, which
  Claude++ reads when it starts and then as it grows: it keeps the chat's id and the time in memory, never what the chat says. Nothing of
  this is saved or sent.
- **Deleting:** a profile's own folders go to the Trash, only after two confirmations, and only the folders the dialog showed.
- **Environment:** at start Claude++ removes inherited `CLAUDE*` and `ANTHROPIC*` variables, so profiles do not get the account or session
  of the program that started Claude++ (for example a Claude Code session).
- **Files from other programs** (Claude's update state and log) are read only as regular files of limited size; links, pipes and paths
  outside Claude's update folder are ignored. To know which profile a chat belongs to, it reads the names and dates of the files in each
  running profile's `claude-code-sessions` folder, never their contents. To forward a notification click or open a waiting chat it sends only the link
  `claude://code/continue?session=local_<id>` (checked to be a session id) to that one Claude process. To keep the right profile in
  front it runs `log stream` limited to the `usernoted` line naming the Claude process that got a notification click (only on an
  administrator account; otherwise it skips this).
- **What it stores:** `profiles.json`, while a sign-in is being finished the list of profiles to start again, and its settings. In the system
  log, names of profiles and paths are marked private.
- **Signed ad hoc with the hardened runtime**, so other programs cannot load code into Claude++ and use its permission to ask Claude to show
  a window or open a chat. The app is not notarized, so macOS asks you to allow it once. You can build it yourself from this repository
  instead.

Found a security problem? See [SECURITY.md](SECURITY.md).

## Troubleshooting

| Problem | Solution |
|---|---|
| A profile shows the wrong account, or one account appears twice | Usually a profile quit for a Claude update and another one is in front. Use **Update…** in the Claude++ menu instead of "Relaunch to update". |
| "A running Claude instance can't be identified, so to be safe, profile … won't be opened" | A Claude process is just starting or quitting. Try again in a few seconds. |
| The chat is "not available" after clicking a notification | The click reached another profile, see *Notifications* above. |
| A profile does not start after an update | Open it from the menu. Please report it in the [issues](https://github.com/CzechPrint3D/claude-plus-plus/issues). |
| A profile does not quit during "Update Claude" | Claude accepted the quit but keeps running (often waiting for its Cowork virtual machine). Answer it if it asks something, otherwise click **Force Quit** next to the profile. |
| Claude++ 1.2.0 or older | Run the one-command install above; it updates and keeps everything. |

## Build

macOS 14+ and Xcode or the Command Line Tools (`xcode-select --install`). No third-party dependencies.

```sh
./build.sh              # build (Apple silicon + Intel), install to ~/Applications and launch
./build.sh --no-launch  # the same without launching
./build.sh --dist       # release DMG in ./dist
```

The icons are drawn by the code itself (`Icons.swift`), nothing is taken from Claude.app. `ClaudePlusPlus --diagnose` prints the
running instances and a waiting Claude update. Translations are in `Resources/<language>.lproj`; the English texts in the code
are the keys.

```sh
git config core.hooksPath tools/hooks
```

The hook in `tools/hooks` keeps secrets and personal data out of commits.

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

Bug reports and tests on other setups are welcome in the [issues](https://github.com/CzechPrint3D/claude-plus-plus/issues).
See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

Made by [Czech Print 3D](https://www.czechprint3d.cz). [MIT](LICENSE). Changes: [CHANGELOG.md](CHANGELOG.md).
