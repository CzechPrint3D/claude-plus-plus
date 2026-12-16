# Changelog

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

- **Update Claude** (Aktualizovat Clauda) in the menu when an update is waiting: quits all profiles like ⌘Q, brings Claude's confirmation
  window to front if it asks, waits for the install and starts again the profiles that were running. The profile that was in front comes
  back to front. If Claude deleted the downloaded update in the meantime, Claude++ waits for the new download and offers to finish.
- After an automatic overnight update, the profiles that were quit for it start again.
- A profile that restarts itself while in front comes back to front.
- Profiles cannot be opened from the menu during an update, so nothing runs twice.

## 1.0 (2026-11-23)

First version: profiles in the menu bar, switching windows, color by account, signing in a new profile, shared `CLAUDE.md`, `projects`
and `skills`, launch at login.
