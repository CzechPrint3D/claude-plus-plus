# Claude++ – guide for AI agents

You are an AI agent (Claude Code, Claude Desktop, Codex, Cursor or similar) helping a person install, update or set up
Claude++ on their Mac. Follow these steps in order. Tell the person what you are about to do before each command that
changes something, and report what happened.

Claude++ is a menu bar app that runs several Claude Desktop accounts at the same time: each profile is the original
Claude.app started with its own data folder. It follows the language of macOS (English or Czech); all commands and
their output are in English.

## Rules

- **Never** change, copy, move or re-sign `/Applications/Claude.app`.
- **Never** touch the default profile's data: `~/Library/Application Support/Claude` and `~/.claude`.
- **Never** delete a profile's data. Only the person can do that, in the app (Manage Profiles), after two confirmations.
  `--remove-profile` keeps the data.
- **Never** type, read or ask for passwords or sign-in codes. Signing in to Claude is done by the person in the Claude window.
- **Never** use `sudo`, and do not turn off Gatekeeper or other macOS protections.
- Do not edit `~/Library/Application Support/Claude++/profiles.json` by hand. Use the commands below; they check
  everything the app checks, and a running Claude++ picks up the change by itself.
- If something fails, stop and show the person the exact error. Do not try workarounds that break the rules above.

## 1. Check the Mac

```sh
sw_vers -productVersion
ls -d /Applications/Claude.app ~/Applications/Claude++.app /Applications/Claude++.app 2>/dev/null
```

- macOS must be 14 or newer.
- Claude Desktop must be installed (`/Applications/Claude.app`). If it is missing, ask the person to install it from
  https://claude.ai/download first.
- If `Claude++.app` already exists, this is an update. Versions 1.2.0 and older cannot update themselves; the command
  below updates them and keeps all profiles and settings.

## 2. Install or update

Tell the person: "I will download the latest Claude++ from GitHub, check its SHA-256 against GitHub, install it and
restart it. Claude and its open windows keep running." Then run:

```sh
curl -fsSL https://raw.githubusercontent.com/CzechPrint3D/claude-plus-plus/main/install.sh | sh
```

If you or the person prefer to read the script first:

```sh
curl -fsSL https://raw.githubusercontent.com/CzechPrint3D/claude-plus-plus/main/install.sh -o /tmp/claude-plus-plus-install.sh
```

```sh
sh /tmp/claude-plus-plus-install.sh
```

The script prints each step and ends with `Installed Claude++ <version> to <path>.` (or `... is up to date.`). It
also starts Claude++, unless you pass `--no-launch`.
It installs where Claude++ already is, otherwise into `/Applications`, or `~/Applications` if `/Applications` is not
writable. Options: `--dir <full path of a folder>`, `--no-launch`, `--reinstall`. It refuses to replace anything at the
target that is not Claude++.

Because the script downloads with `curl`, macOS does not show the "cannot verify the developer" dialog; the script
checks the SHA-256 instead. A copy installed by hand from the DMG has to be allowed once in System Settings > Privacy &
Security > Open Anyway.

## 3. Check the result

On a new installation Claude++ shows a short welcome message. Ask the person to read it and click OK; until then the
app can't open profiles for you.

Use the path the installer printed:

```sh
CPP="/Applications/Claude++.app/Contents/MacOS/ClaudePlusPlus"
```

```sh
"$CPP" --list
```

```sh
"$CPP" --diagnose
```

`--list` shows the profiles (`*` is the default profile, the person's existing Claude), which are running, the account
domain of each signed-in profile, and the settings. Add `--json` for machine-readable output. `--help` lists all commands.

`--diagnose` changes nothing. It shows the installed Claude version, a Claude update waiting to be installed, recent
times Claude quit itself for an update, and the data folder of each running Claude instance (paths start with `~`).
Show it to the person rather than pasting it anywhere public: folder names can contain profile names.

`--notification-clicks` (read only) lists notification clicks that opened in a profile without that session and the
profile that has it. The running app forwards them by itself.

An unknown option is an error (exit code 2); a command that fails exits with 1 and prints `Error: ...`.

## 4. Set it up

Ask the person what they want, for example "Which accounts do you want to use side by side, and what should each
profile be called?" Then use the commands. A profile name or id identifies a profile; `default` is the existing Claude.

| Task | Command |
|---|---|
| New profile for another account | `"$CPP" --add-profile "Personal" --color blue` |
| Rename | `"$CPP" --rename "Personal" "Home"` |
| Change color | `"$CPP" --set-color "Home" green` (or `#RRGGBB`) |
| Remove from Claude++ (keeps data) | `"$CPP" --remove-profile "Home"` |
| Same color for all accounts of a domain | `"$CPP" --account-color "Company" orange company.com,company.cz` |
| Remove that rule | `"$CPP" --remove-account-color "Company"` |
| Start Claude++ at login | `"$CPP" --launch-at-login on` |
| Offer new Claude++ versions from GitHub | `"$CPP" --offer-updates on` (default) |
| Language of the app | `"$CPP" --language auto` (like macOS), `en` or `cs` |
| Light or dark windows | `"$CPP" --appearance auto` (like macOS), `light` or `dark` |
| Update Claude++ later | `"$CPP" --update` (or the installer command again) |

Colors: orange, claude, blue, green, purple, pink, yellow, teal, red, brown, gray.

A domain color rule takes precedence over the profile's own color: a profile signed in with a matching account shows
the rule's color, and `--set-color` changes only what it shows without that account. `--list` prints both (`color`
and `effectiveColor` in `--json`).

`--language` and `--appearance` are saved at once; a new language applies when Claude++ starts again (quit it from its
menu and open it, or choose the language in the menu, which restarts it). Claude and its windows keep running.

A new profile gets its own Claude Code settings in `~/.claude-<name>` with links to the shared `CLAUDE.md`, `projects`
and `skills` in `~/.claude`. Add `--shared-code-settings` only if the person wants that profile to use `~/.claude`
directly (then it shares Claude Code's sign-in as well).

## 5. Sign in to a new profile

```sh
"$CPP" --open "Personal"
```

If Claude++ is running, it opens the profile itself. The command waits until the profile runs (up to 30 seconds) and
says so; if it fails, it prints why. A new Claude window opens with the sign-in screen. Tell the person to sign in **with e-mail** in that window (Continue
with email) and type the code from the e-mail there. Google sign-in returns to Claude through a link that macOS gives
to only one running Claude; if they want Google, they use the Claude++ menu > **Sign In to a Profile**,
which can quit the other Claude windows for a moment.

Afterwards `"$CPP" --list` shows the account domain of the profile.

## 6. Tell the person

- The Claude++ icon is in the menu bar (top right). Clicking a profile brings its window to front or starts it.
- When Claude has an update waiting, the menu shows a blue card with **Update…**; use it instead of
  "Relaunch to update", which quits only one profile.
- Claude++ offers its own new versions; nothing is installed without their click.

## Uninstall

Quit Claude++ from its menu (**Quit Claude++**), turn off launch at login first if it was on
(`"$CPP" --launch-at-login off`), and move `Claude++.app` to the Trash. Profiles stay in
`~/Library/Application Support/Claude-<name>` and `~/.claude-<name>`, settings in `~/Library/Application Support/Claude++`.
The default Claude is unchanged. Deleting the profile folders is the person's decision.
