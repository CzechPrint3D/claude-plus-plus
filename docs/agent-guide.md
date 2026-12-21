# Claude++: guide for AI agents

You are an AI agent (Claude Code, Claude Desktop, Codex, Cursor or similar) helping a person install, update, set up, check or remove Claude++ on
their Mac. Follow the steps in order. Before each command that changes something, tell the person what it does; afterwards, report what happened.

**What Claude++ is:** a free macOS menu bar app that runs several Claude Desktop accounts at the same time. Each account is a *profile*: the original
Claude.app started with its own data folder. The Claude the person already has is the profile `default`.

| Fact | Value |
|---|---|
| Needs | macOS 14 or newer, Apple silicon or Intel, Claude Desktop installed. No Windows or Linux version |
| Install or update | `curl -fsSL https://raw.githubusercontent.com/CzechPrint3D/claude-plus-plus/main/install.sh \| sh` |
| Program for commands | `<folder>/Claude++.app/Contents/MacOS/ClaudePlusPlus` |
| Output | always English; `--list --json` is machine-readable |
| Exit codes | 0 done, 1 failed (`Error: …`), 2 unknown option |
| Settings file | `~/Library/Application Support/Claude++/profiles.json` (change it only with commands) |
| Admin rights | never needed |

| The person wants | Go to |
|---|---|
| Install Claude++, or update it | steps 1 to 3, then ask whether to set up profiles |
| Another account next to the first one | steps 1 to 6 |
| Change names, colors or settings | step 4 |
| Know what is wrong | [If something goes wrong](#if-something-goes-wrong) |
| Remove Claude++ | [Uninstall](#uninstall) |

## Rules

- **Never** change, copy, move or re-sign `/Applications/Claude.app`.
- **Never** touch the default profile's data: `~/Library/Application Support/Claude` and `~/.claude`.
- **Never** delete a profile's data. Only the person can do that, in the app (Manage Profiles), after two confirmations.
  `--remove-profile` keeps the data.
- **Never** type, read or ask for passwords or sign-in codes. The person signs in, in the Claude window.
- **Never** use `sudo`, and do not turn off Gatekeeper or other macOS protections.
- Do not edit `profiles.json` by hand. The commands check everything the app checks, and a running Claude++ picks up the change by itself.
- If something fails, stop and show the person the exact error. Do not try workarounds that break the rules above.
- If you run inside Claude Desktop yourself: updating **Claude** restarts it and ends your session, so leave that to the person. Installing or updating
  **Claude++** does not touch it.

## 1. Check the Mac

```sh
sw_vers -productVersion
```

```sh
ls -d /Applications/Claude.app ~/Applications/Claude++.app /Applications/Claude++.app 2>/dev/null
```

- macOS older than 14: stop, Claude++ can't run there.
- No `/Applications/Claude.app`: ask the person to install Claude Desktop from https://claude.ai/download first.
- `Claude++.app` already exists: this is an update. All profiles and settings are kept.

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

| Output | Meaning |
|---|---|
| `Installed Claude++ <version> to <path>.` | done; use this path in step 3 |
| `… is up to date. Nothing to do …` | the latest version was already there |
| `Error: …` (exit code 1) | nothing was replaced; show it to the person |

It installs where Claude++ already is, otherwise into `/Applications`, or `~/Applications` if `/Applications` is not writable, and starts Claude++.
Options: `--dir <full path of a folder>`, `--no-launch`, `--reinstall`; with a pipe, write `| sh -s -- --no-launch`. It refuses to replace anything at
the target that is not Claude++.

Because the script downloads with `curl`, macOS does not show the "cannot verify the developer" dialog; the script checks the SHA-256 instead. A copy
installed by hand from the DMG has to be allowed once in System Settings > Privacy & Security > Open Anyway.

## 3. Check the result

On a new installation Claude++ shows a short welcome message. Ask the person to read it and click OK; until then the app can't open profiles for you.

Use the path the installer printed:

```sh
CPP="/Applications/Claude++.app/Contents/MacOS/ClaudePlusPlus"
```

Many agents start a new shell for each command, which forgets the variable. Then write the whole path instead of `"$CPP"`, in quotes.

```sh
"$CPP" --list
```

It shows the profiles (`*` is the default one), which of them run, the account domain of each signed-in profile, and the settings. For your own use
take `"$CPP" --list --json`:

```json
{
  "accountColors": [{ "label": "Company", "domains": ["company.com"], "color": "#FA6831" }],
  "profiles": [
    {
      "id": "default", "name": "Work", "default": true, "running": true,
      "color": "#D97757", "effectiveColor": "#FA6831", "accountDomain": "company.com",
      "dataFolder": "~/Library/Application Support/Claude"
    },
    {
      "id": "<uuid>", "name": "Personal", "default": false, "running": false,
      "color": "#3B82F6", "effectiveColor": "#3B82F6", "accountDomain": "example.com",
      "dataFolder": "~/Library/Application Support/Claude-Personal", "claudeCodeSettings": "~/.claude-personal"
    }
  ],
  "settings": {
    "version": "1.5.0", "launchAtLogin": false, "offerUpdates": true, "language": "automatic", "appearance": "automatic",
    "configFile": "~/Library/Application Support/Claude++/profiles.json", "configValid": true
  }
}
```

`accountDomain` is missing when nobody is signed in to the profile, `claudeCodeSettings` when the profile uses `~/.claude`. `effectiveColor` is what the menu shows: a color rule for the account's domain wins
over `color`. With `"configValid": false` change nothing and show the person the error from `--list`.

## 4. Set it up

Ask the person what they want, for example "Which accounts do you want to use side by side, and what should each profile be called?" A profile is
given by its name or id; quote names with spaces.

| Task | Command |
|---|---|
| New profile for another account | `"$CPP" --add-profile "Personal" --color blue` |
| Rename | `"$CPP" --rename "Personal" "Home"` |
| Change color | `"$CPP" --set-color "Home" green` (or `#RRGGBB`) |
| Remove from Claude++ and keep the data | `"$CPP" --remove-profile "Home"` |
| Same color for all accounts of a domain | `"$CPP" --account-color "Company" orange company.com,company.cz` |
| Remove that rule | `"$CPP" --remove-account-color "Company"` |
| Start Claude++ at login | `"$CPP" --launch-at-login on` |
| Offer new Claude++ versions from GitHub | `"$CPP" --offer-updates on` (default) |
| Language of the app | `"$CPP" --language auto` (like macOS), `en` or `cs` |
| Light or dark windows | `"$CPP" --appearance auto` (like macOS), `light` or `dark` |
| Update Claude++ later | `"$CPP" --update` (or the installer command again) |

Colors: orange, claude, blue, green, purple, pink, yellow, teal, red, brown, gray.

**The person wants a profile deleted with its data:** don't run `--remove-profile`, because the app can delete the data only while the profile is still
there. Ask the person to quit that profile (⌘Q in its window), open the Claude++ menu > **Manage Profiles…** > the **⋯** button of the profile >
**Remove Profile…** > **Remove and Delete Data…**, and confirm. The folders go to the Trash.

`--language` and `--appearance` are saved at once and apply when Claude++ starts again (the person quits it from its menu and opens it, or picks them
in the menu under **Settings**). Claude and its windows keep running.

A new profile gets its own Claude Code settings in `~/.claude-<name>` with links to `CLAUDE.md`, `projects` and `skills` in `~/.claude`. So all
profiles share instructions, project memory and the transcripts of Claude Code sessions. Say this to a person who wants to keep two accounts strictly
apart. Add `--shared-code-settings` only if they want the profile to use `~/.claude` directly (then it shares Claude Code's sign-in as well).

## 5. Sign in to a new profile

```sh
"$CPP" --open "Personal"
```

The command waits up to 30 seconds, then prints `Started "Personal" (pid …).`, `Brought "Personal" to front.` or `Error: …`. A new Claude window opens
with the sign-in screen. Tell the person to sign in **with e-mail** in that window (Continue with email) and to type the code from the e-mail there.

Google sign-in returns to Claude through a link that macOS gives to only one running Claude. If the person wants Google, they use the Claude++ menu >
**Sign In to a Profile**, which can quit the other Claude windows for a moment.

Afterwards `"$CPP" --list` shows the account domain of the profile.

## 6. Tell the person

- The Claude++ icon is in the menu bar (top right). Click a profile to bring its window to front or start it.
- The ring around a profile's icon shows what is left of its weekly limit; **Settings › Limits in the Menu** changes or hides it.
- A colored card at the top of the menu says when something needs attention. Blue: Claude has an update; use **Update…** there instead of "Relaunch
  to update" in Claude, which quits only one profile. Purple: a new Claude++. Orange: a chat waits for an answer, or a sign-in is not finished.
  Red: an error, or a limit that is running out.
- Nothing is installed without their click.

Limits and waiting chats are only in the menu, no command prints them.

## If something goes wrong

These commands only read. Folder names in the output can contain profile names, so show it to the person instead of posting it anywhere.

| Command | Shows |
|---|---|
| `"$CPP" --diagnose` | Claude version, a waiting Claude update, recent quits for an update, the data folder of each running Claude |
| `"$CPP" --check-self-update` | the latest Claude++ on GitHub and whether it is newer |
| `"$CPP" --notification-clicks` | notification clicks that reached a profile without that session, and the profile that has it |

| Message or problem | What to do |
|---|---|
| `Error: No profile "…". Profiles: …` | use one of the names it lists |
| `Error: Unknown color "…"` | use a color from step 4 or `#RRGGBB` |
| `A running Claude instance can’t be identified …` | a Claude is just starting or quitting; wait a few seconds and try once more |
| `Error: Claude++ is updating Claude right now …` | wait until the update finishes; profiles start again by themselves |
| `"…" did not start within 30 seconds` | look for a message of Claude++ on the screen (the welcome message, for example), then try again |
| `CONFIG ERROR: …` in `--list` | `profiles.json` is damaged. Change nothing, show the person the message |
| The same account in two windows | a profile quit for a Claude update and another one is in front; the person uses **Update…** in the Claude++ menu |
| **Update** or **Show Progress** in the menu does nothing | Claude++ 1.4.1 or older on macOS 27.3: run the command from step 2 |

If this doesn't help, the person can report it at https://github.com/CzechPrint3D/claude-plus-plus/issues. Don't create an issue yourself without asking.

## Uninstall

Ask first. If a profile should be deleted with its data, the person does that first (step 4). Then turn off launch at login if it was on (`"$CPP" --launch-at-login off`), ask the person to choose **Quit Claude++** in its menu, and
move `Claude++.app` to the Trash.

The default Claude stays as it is. Data of the other profiles stays in `~/Library/Application Support/Claude-<name>` and `~/.claude-<name>`, settings in
`~/Library/Application Support/Claude++`. Deleting them is the person's decision, and theirs to do: `~/.claude-<name>` contains links to `~/.claude`, so a
careless recursive delete could reach data of the default Claude.
