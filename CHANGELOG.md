# Changelog

## 1.5.3 (2026-12-23)

- **The Claude update no longer waits for a profile that already quit.** When something started from a Claude chat (such as a server) keeps running
  after Claude quits, macOS 27 still reports Claude as running. Claude++ believed it, showed "not quitting", and Force Quit had nothing to end.
  It now looks at the Claude process itself, also when it quits the other profiles for a sign-in. What you started from the chat keeps running.
- **Force Quit really ends a stuck Claude.** macOS 27 only asks the app to quit, which a stuck app can ignore; Claude++ now ends it two
  seconds later.

## 1.5.2 (2026-12-22)

- **An old limit no longer looks current.** The ring around the profile icon turns gray when the value is over an hour old (it was five hours). The
  README explains when Claude saves its limits and how to keep them fresh.

## 1.5.1 (2026-12-22)

- **Notification clicks are no longer missed after Claude renames its log.** All profiles write to one log. When it reaches 10 MB, one of them
  renames it and starts a new one, but the others keep writing to the old file, for hours or days. Claude++ followed only the new one, so a click
  that reached one of the other profiles left it on "This session couldn't be found". Now all the log files are followed. The same applies to chats
  that wait for an answer and to profiles that quit for a Claude update.
- **The other profile gets its session back in every case.** After a misrouted click, the profile that got it shows "This session couldn't be found"
  until you switch to it; then Claude++ opens the session it showed before. This did not work when Claude++ had started after that session was
  opened (for example after an update of Claude++), more than an hour after the click, or within three seconds of it.
- **The menu bar icon stays visible when the menu bar is full.** macOS hides items that don't fit, and the icon is wider with the name of the
  profile in front. When it doesn't fit, the name is left out; the color and the badge stay.

## 1.5.0 (2026-12-21)

- **A menu that shows what is going on.** A waiting Claude update, its progress, a finished update, a new Claude++, a sign-in to finish or an
  error is now a colored card with buttons at the top of the menu, and a badge in the same color next to the menu bar icon. Before, it was one
  more line of text among the others.
- **Chats that wait for you.** When a Claude Code chat asks a question or for a permission in a profile you are not looking at, the menu
  says so and opens that chat. Profiles also show when a chat is working.
- **What is left of the limits.** A ring around the profile icon shows what is left of the weekly limit. **Settings › Limits in the Menu** adds
  the 5-hour limit or turns it off. The value is the last one Claude saved in the profile; an older one is gray, with its age.
- Profile icons are back in the menu on macOS 27, which hides menu icons unless the app asks for them.
- Open at Login, Language, Appearance and the Claude++ update options moved to **Settings** in the menu.
- **What's New** can be opened before a Claude update too.
- **Smaller:** 2.9 MB instead of 4.4 MB on disk and 1.2 MB instead of 1.9 MB to download.
- **Lighter and faster:** the helper that watches notification clicks no longer starts a small process every two seconds, the windows with news
  and updates use no processor time when nothing moves in them, and `--list` takes a fraction of a second.
- **Reads less:** the account domain only when a color rule, the Manage Profiles window or `--list` needs it, and only one variable from the
  environment of Claude's processes. Names of profiles and paths are private in the system log.
- Updates check the prepared copy of the app once more before it replaces the old one, and clean up after a failed installation.
- `install.sh` does nothing when its download is cut off.

## 1.4.2 (2026-12-21)

- **The update windows are visible again on macOS 27.3.** The window with the progress of a Claude update and the window that offers a new
  version of Claude++ opened with a size of 0 × 0 points, so **Updating Claude – Show Progress…** and **Claude++ … Available…**
  seemed to do nothing. The updates themselves worked. Both windows, and the one with Claude's news, now get their size in a way that
  works there too.
- The progress window of a Claude update is shown on all desktops and over full-screen apps.

## 1.4.1 (2026-12-17)

- **The Dock shows the new icon after an update.** The Dock caches the icon of an app kept in it, and updates replaced Claude++
  without telling it (from 1.3.x to 1.4.0 the old icon stayed until the app was removed from the Dock and added again). Updates in the
  app and `install.sh` now give Claude++ a new modification date, and a new version does the same when it first starts, with a note to
  macOS, as the Sparkle updater does.

## 1.4.0 (2026-12-17)

- **Own icons.** The Claude++ icon, the menu bar icon and the profile icons are now Claude++'s own artwork instead of a recolored
  Claude logo: three stacked profile cards for the app, two cards and "++" in the menu bar, and for each profile a rounded square in
  its color with the first letter of its name, so profiles are easy to tell apart. Building no longer needs Claude installed for the icon.
- The notification-click watcher (`log stream`) no longer outlives Claude++ when it is ended by a signal (`install.sh`, `build.sh`,
  `kill`) or crashes: Claude++ stops it on SIGTERM, SIGINT and SIGHUP, and it runs under a small shell that ends it within two seconds
  of Claude++ being gone. `install.sh` and `build.sh` also stop the watcher of the older version they replace.
- The watcher's restart limit counts only endings in quick succession.
- `--render-ui-preview` and `--render-update-preview` create the folder, or say why they can't.
- The bug report form suggests a current version.

## 1.3.2 (2026-12-17)

- **No "This session couldn't be found" left behind.** When a notification click reaches a profile without that session, Claude++
  opens the session in the right profile (1.3.0) and now also remembers what the other profile showed before the click: the next time
  you switch to it, that session is open again.

## 1.3.1 (2026-12-17)

- **The profile that gets a notification click stays in front.** macOS delivers the click to the right Claude instance, which opens
  the session, but then brings "Claude" to front by its path and may pick another instance, whose window covers the right one. Claude++
  sees in the system log which instance got the click and brings it back to front. Needs an administrator account (`log stream`).

## 1.3.0 (2026-12-17)

- **Update progress window.** "Update Claude" shows each step (quitting the profiles, installing, starting them again), each profile's
  state, the time and what Claude++ is waiting for. It can be cancelled while the profiles quit. A profile that accepts the quit but keeps
  running for 30 s (seen with Claude's Cowork virtual machine) gets a **Force Quit** button, confirmed in the window.
- **What's new in Claude.** After an update, the Claude Desktop entries of the official changelog since your previous update, also after
  an update Claude did by itself.
- No needless 30 s wait for the default profile when the Claude installer does not start it.
- **Claude++ updates itself.** It checks GitHub once a day, offers a new version with its release notes and installs it only when you
  click Install: it verifies the SHA-256 and the app, replaces itself and restarts. Turn the offers off in the menu.
- **`install.sh`**: one command installs Claude++ or updates any older version, including 1.2.0 and older.
- **Notification clicks reach the right profile.** macOS hands a click on a Claude notification to any running instance; 8 of 13 clicks
  in one test log opened in a profile without that session. Claude++ sees it in Claude's log and opens the Code or Cowork session in the
  running profile that has it. `--notification-clicks` lists such clicks.
- The menu shows the installed version above Quit Claude++.
- **English and Czech**: Claude++ follows the language of macOS, or the one picked in the menu. **Appearance**: like macOS, light or dark.
- **Command line and AI agents:** `--list`, `--add-profile`, `--rename`, `--set-color`, `--remove-profile` (keeps data), `--open`,
  `--account-color`, `--launch-at-login`, `--offer-updates`, plus a [guide for agents](docs/agent-guide.md). A running Claude++ reloads
  its configuration when it changes. `--open` asks the running Claude++ to open the profile and waits until it runs; an unknown option
  is an error. While Claude is being updated, commands, Install and Restart and a language change wait instead of quitting Claude++.

## 1.2.0 (2026-12-16)

- First public release.
- A new installation has no default color rule for e-mail domains. Existing configurations keep their rules. Add your own in
  `profiles.json` under `accountColors`, see the README.
- The profile window describes the color rules from the actual configuration.
- Signed with the hardened runtime.
- "Update Claude" relaunches profiles only after the Claude installer has really finished, waits up to 20 s for the default profile that
  the installer starts itself, and takes the list of profiles after you confirm. Every launch outside the profile list goes through the
  same checks as a profile, so nothing can start twice on the same data.
- Claude's update state, its log and the update package are read only as regular files of limited size, and the package only from
  Claude's update folder.

## 1.1 (2026-12-10)

Claude installs an update only after all its instances have quit, but "Relaunch to update" and the automatic overnight update quit only
one. It then looked as if a profile had switched to another account, or as if one account was open twice.

- **Update Claude** in the menu when an update is waiting: quits all profiles like ⌘Q, brings Claude's confirmation
  window to front if it asks, waits for the install and starts again the profiles that were running. The profile that was in front comes
  back to front. If Claude deleted the downloaded update in the meantime, Claude++ waits for the new download and offers to finish.
- After an automatic overnight update, the profiles that were quit for it start again.
- A profile that restarts itself while in front comes back to front.
- Profiles cannot be opened from the menu during an update, so nothing runs twice.

## 1.0 (2026-11-23)

First version: profiles in the menu bar, switching windows, color by account, signing in a new profile, shared `CLAUDE.md`, `projects`
and `skills`, launch at login.
