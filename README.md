<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="docs/header-phone.png">
    <img src="docs/header.png" width="100%" alt="Claude++: several Claude accounts side by side on your Mac">
  </picture>
</p>

**Claude++ is a free, open-source macOS menu bar app that keeps several [Claude Desktop](https://claude.ai/download) accounts signed in at the
same time**, for example work and personal. Each account runs in the original, unmodified Claude.app with its own data, and you switch between
them from the menu bar.

> **Unofficial.** Not made, endorsed or supported by Anthropic. "Claude" is a trademark of Anthropic PBC. Claude++ contains no Claude code
> and does not modify the app.

[Install](#install) · [Menu](#menu) · [Command line](#command-line) · [FAQ](#faq) · [Security](#security-and-privacy) · [Help](#troubleshooting) · [Agent guide](docs/agent-guide.md)

![The Claude++ menu: a card for a Claude update, for a new Claude++, and for a chat waiting for an answer](docs/menu.png)

## At a glance

| Topic | Facts |
|---|---|
| **What it does** | runs Claude Desktop several times side by side, one *profile* for each account |
| **Needs** | macOS 14 or newer, Apple silicon or Intel, with [Claude Desktop](https://claude.ai/download) installed. macOS only |
| **Install** | [one command](#install), [an AI agent](#install), or a DMG from [Releases](https://github.com/CzechPrint3D/claude-plus-plus/releases/latest) |
| **Price and license** | free, [MIT](LICENSE), no account, no telemetry |
| **Languages** | English and Czech |
| **For AI agents** | [docs/agent-guide.md](docs/agent-guide.md) to install it and set it up for a person, [AGENTS.md](AGENTS.md) to work on the code |

## Why

Claude Desktop is signed in to one account at a time. To use another one you sign out, sign in again, and lose sight of the first. macOS also
treats every copy of Claude as the same app, so when you run two of them by hand, updates get stuck and notifications open in the
wrong window.

Claude++ gives each account a profile with its own window, sign-in, chats and settings, and takes care of the parts that go wrong when Claude
runs more than once: updates, notification clicks, sign-in, and never opening the same data twice.

## Quick start

1. **Install** Claude++ in Terminal:

   ```sh
   curl -fsSL https://raw.githubusercontent.com/CzechPrint3D/claude-plus-plus/main/install.sh | sh
   ```

2. **Add an account:** click the Claude++ icon in the menu bar (top right) > **Manage Profiles…** > **Add Profile**, and choose a name and a color.
3. **Sign in** with e-mail in the new Claude window, and type the code from the e-mail into that window.

The Claude you already have becomes the *default* profile. Nothing about it changes, and you stay signed in.
When Claude++ starts for the first time, it shows a short welcome message; click OK.

## What it can do

- **Switch in one click.** Click a profile, or press ⌘1–⌘9 with the menu open, to bring its window to front, even a closed or hidden one, or to
  start it. The menu bar icon takes the color and name of the profile in front (only the color when the menu bar is full).
- **See what is going on.** A colored card in the menu and a badge in the menu bar show a waiting Claude update and its progress, a new Claude++,
  a sign-in to finish, an error, or a Claude Code chat that waits for your answer in a profile you are not looking at. One click opens that chat.
- **See what is left of your limits.** A ring around each profile's icon shows what is left of its weekly limit, from the last value Claude itself
  saved. The 5-hour limit can be added.
- **Update Claude with all profiles.** Claude installs an update only after *all* its windows have quit, but its own "Relaunch to update" quits
  only one. Claude++ quits every profile like ⌘Q, waits for the installation and starts the same profiles again. A window shows each step. After an
  automatic overnight update it starts again the profiles that were quit for it, and lists what is new.
- **Get notifications in the right profile.** macOS hands a click on a Claude notification to any running copy. Claude++ opens the Code or Cowork
  session in the profile that has it, and keeps that window in front.
- **Work with Claude Code.** Each profile has its own Claude Code sign-in and settings, while `CLAUDE.md`, projects (with their memory) and skills
  are shared from `~/.claude`, so every account knows your instructions and projects.
- **Tell accounts apart by color.** Pick a color for each profile, or give all accounts of an e-mail domain (your company) the same one.
- **Set it up from Terminal or with an AI agent.** Almost everything has a [command](#command-line); only signing in and
  deleting data are left to you.
- **Update itself.** It checks GitHub once a day, shows the release notes, and installs a new version only when you click **Update**.

<img src="docs/preview.png" width="560" alt="The Manage Profiles window with three profiles: Work, Personal and Client">

## Install

You need macOS 14 or newer and [Claude Desktop](https://claude.ai/download).

**One command** installs Claude++, or updates any older version:

```sh
curl -fsSL https://raw.githubusercontent.com/CzechPrint3D/claude-plus-plus/main/install.sh | sh
```

The [script](install.sh) downloads the latest release, checks its SHA-256 against GitHub, checks the app inside, replaces Claude++ and starts it.
Claude and its windows keep running, and your profiles and settings are kept.

**With an AI agent** (Claude Code, Claude Desktop, Codex, Cursor…), ask it:

> Install Claude++ on this Mac, or update it, and help me set it up. Follow
> https://github.com/CzechPrint3D/claude-plus-plus/blob/main/docs/agent-guide.md

The [agent guide](docs/agent-guide.md) tells it every step and what it must never touch.

**By hand:** download `Claude++-<version>.dmg` from [Releases](https://github.com/CzechPrint3D/claude-plus-plus/releases/latest), open it and drag
Claude++ to Applications (quit an older Claude++ first and choose Replace). On the first launch macOS says it cannot verify the app, because it is
ad-hoc signed and not notarized: click Done, then **System Settings > Privacy & Security > Open Anyway** next to "Claude++". Needed once.

**Update:** when a new version is out, Claude++ shows a purple card in its menu. Click **Update**. With version 1.4.1 or older on macOS 27.3
clicking an update does nothing; use the one command above.

**Uninstall:** turn off **Settings › Open at Login** in the menu, quit Claude++ and move `Claude++.app` to the Trash. Your default Claude is unchanged. The data of the other profiles
stays in `~/Library/Application Support/Claude-<name>` and `~/.claude-<name>`, the settings of Claude++ in `~/Library/Application Support/Claude++`,
until you delete them. To delete a profile with its data, do it in **Manage Profiles…** before you uninstall.

## How it works

A profile is Claude.app started with a data folder of its own. Claude++ starts it, finds it again, and brings it to front; the rest is Claude.

| Profile | How Claude is started | App data | Claude Code settings |
|---|---|---|---|
| default | without parameters | `~/Library/Application Support/Claude` | `~/.claude` |
| "Personal" | `--user-data-dir`, `CLAUDE_CONFIG_DIR` | `~/Library/Application Support/Claude-Personal` | `~/.claude-personal`, with links to `CLAUDE.md`, `projects` and `skills` in `~/.claude` |

## Menu

At the top is a colored card when something needs attention: a Claude update (and its progress), a new Claude++, a chat waiting for your
answer, a sign-in to finish, a limit that is running out or an error. With more than one, the others are rows under the card. The menu bar
icon gets a small badge in the same color:

| Color | Meaning |
|---|---|
| blue | Claude has an update, or is being updated |
| purple | a new version of Claude++ |
| orange | a chat waits for your answer, or a sign-in is not finished |
| red | an error, or a limit with 10% or less left |
| green | Claude has just been updated |

| Item | What it does |
|---|---|
| profiles | bring the profile's window to front, or start it; ⌘1–⌘9. Under the name: its state and what is left of the weekly limit. The ring around the icon shows the same: full means the whole limit is left; green above 40% left, orange from 40% down, red at 15% and less, gray when the value is over an hour old, dotted when Claude has not saved any value yet |
| Sign In to a Profile › | tips, and optionally quit the other instances for Google sign-in |
| Manage Profiles… | add, rename, color, remove profiles (⌘,). Removing a profile keeps its data, or moves it to the Trash after a second confirmation |
| Settings › Open at Login | start Claude++ when you log in |
| Settings › Limits in the Menu | Weekly Limit, Weekly and 5-Hour Limit, Off |
| Settings › Language, Appearance | Automatic (System), English, Čeština; Automatic (System), Light, Dark |
| Settings › Check for Claude++ Updates, Offer New Versions from GitHub | check now; turn the daily check on or off |
| Claude++ X.Y.Z (gray) | the installed version |
| Quit Claude++ | quit (Claude keeps running) |

## Command line

The app's executable also takes commands, for you or for an AI agent. A running Claude++ picks up the changes by itself.

```sh
/Applications/Claude++.app/Contents/MacOS/ClaudePlusPlus --help
```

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
| `--diagnose`, `--claude-changelog [YYYY-MM-DD]`, `--check-self-update` | checks, read only |
| `--notification-clicks [LOGFILE]` | notification clicks that reached a profile without that session, and the profile that has it, read only |

They apply the same checks as the app. A failed command prints `Error: …` and ends with exit code 1, an unknown option with 2. A profile's data can
be deleted only in the app, after two confirmations.

## Configuration

The profiles are in `~/Library/Application Support/Claude++/profiles.json`. Use **Manage Profiles…** or the commands to change them; the file is here
for reference, and you can edit it by hand if you need to. AI agents should use the commands.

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

- **Sign in with e-mail.** Google sign-in returns to Claude through a `claude://` link, and macOS delivers it to only one running copy.
  For Google, use **Sign In to a Profile** in the menu: it can quit the other profiles for the moment and start them again afterwards.
- **Notifications.** For Code and Cowork sessions Claude++ opens the session in the right profile, and when you next switch to the profile that
  got the click, it opens again the session that profile showed before. Clicks on other notifications are not forwarded.
- **Limits** are the last value Claude saved in the profile. After an hour the ring turns gray and the menu shows the age. Claude always saves them
  when it starts. It keeps saving them, about every 15 minutes, only if you right-clicked Claude's own menu bar icon in that profile within the last
  24 hours. Claude does not save when a limit resets, so Claude++ can't show it.
- **Waiting chats** are recognized for Claude Code sessions, not for ordinary chats.
- **The Dock and ⌘Tab** show the Claude icon for every profile. A different icon would need a modified Claude.app, which would break its
  signature, its keychain access and updates.
- **The sessions sidebar** is separate for each profile and account.
- **Tested** with Claude Desktop 18 and 19 on macOS 27, on Apple silicon. Reports from other setups are welcome, especially Intel Macs.

## FAQ

**How do I use two Claude accounts at the same time on a Mac?** Install Claude++, add a profile in **Manage Profiles…** and sign in to your second
account in the Claude window that opens. Both accounts stay signed in side by side.

**Is it allowed?** Anthropic's [Consumer Terms](https://www.anthropic.com/legal/consumer-terms) set no limit on how many accounts you may have, but
you may not share an account with anyone else. Claude++ is meant for your own accounts, for example work and personal. A company account may have
rules of its own.

**Does it change Claude.app?** No. It starts the original app and contains no Claude code. Claude keeps updating itself.

**Are the accounts kept apart?** Each profile has its own data folder, sign-in, chats, settings and MCP servers. Shared on purpose are three things of
Claude Code in `~/.claude`: `CLAUDE.md`, `skills`, and `projects`, which holds project memory and the transcripts of Claude Code sessions. To keep
a profile fully separate, delete those links in its `~/.claude-<name>` folder; the originals stay.

**Does it work with Claude Code?** Yes, in Claude Desktop. Each profile gets its own Claude Code settings (`CLAUDE_CONFIG_DIR`).

**What happens when I quit Claude++?** Claude and its profiles keep running. You only lose the menu until you start it again.

**Does it see my chats or passwords?** It never uses, keeps or sends what a chat says, a password or a sign-in code. What it looks up in Claude's local
files, and why, is listed in [Security and privacy](#security-and-privacy).

**Is there a version for Windows or Linux?** No, Claude++ is for macOS only.

**What does it cost?** Nothing. It is open source under the MIT license.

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
  `~/.claude/projects` and `~/.claude/skills` through the shared links. To keep a profile fully separate, delete the links
  `CLAUDE.md`, `projects` and `skills` in its `~/.claude-<name>` folder (the data in `~/.claude` stays).
- **Reading the account:** only with a color rule, in the Manage Profiles window and for `--list`, it looks up the e-mail domain in Claude's
  `.claude.json` or local database, read-only. Only the domain is kept, in memory; the full address is not kept, stored or logged.
- **Reading limits and waiting chats:** what is left of a limit comes from `plan-usage-history.json`, which Claude keeps in each profile's
  data folder (only the percentages and the time are kept). Whether a chat works or waits comes from Claude's log `~/Library/Logs/Claude/main.log` and its
  older parts (`main1.log`…), which Claude++ reads when it starts and then as they grow: it keeps the chat's id and the time in memory, never what the chat says. Nothing of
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
| The chat is "not available" after clicking a notification | The click reached another profile, see *Notifications* in [Good to know](#good-to-know). |
| A profile does not start after an update | Open it from the menu. Please report it in the [issues](https://github.com/CzechPrint3D/claude-plus-plus/issues). |
| A profile does not quit during an update of Claude | Claude is probably asking in its window whether to interrupt running work: answer it there. If it is stuck, click **Force Quit** next to the profile. Up to Claude++ 1.5.2 this also happened when something started from a Claude chat kept running after Claude quit: update Claude++. |
| Clicking an update of Claude++ or **Show Progress** does nothing | Versions 1.4.1 and older on macOS 27.3. Run the one command from [Install](#install). |
| Claude++ 1.2.0 or older | It can't update itself. Run the one command from [Install](#install); it keeps everything. |

Something else? `ClaudePlusPlus --diagnose` prints what Claude++ sees and changes nothing. Attach it to an
[issue](https://github.com/CzechPrint3D/claude-plus-plus/issues), without the profile names you don't want to share.

## Development

Swift, no third-party dependencies. `./build.sh` builds the app, installs it to `~/Applications` and starts it. How to build, what each file does and
the rules that keep people's data safe are in [CONTRIBUTING.md](CONTRIBUTING.md), a short version for AI agents in [AGENTS.md](AGENTS.md).

## License

Made by [Czech Print 3D](https://www.czechprint3d.cz/?lang=en). [MIT](LICENSE). Changes: [CHANGELOG.md](CHANGELOG.md).
