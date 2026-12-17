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

You need macOS 14 or newer, Xcode or the Command Line Tools, and Claude Desktop installed.

```sh
git config core.hooksPath tools/hooks
```

```sh
./build.sh
```

The hook keeps secrets and personal data out of commits. The build installs the app to `~/Applications` and launches it. What each source file does is in the
[README](README.md#build). The code and its comments are in English; the Czech translation is in `Resources/cs.lproj`. Issues and pull requests in English, please.

These rules keep other people's data safe, please keep them:

- Never change, copy or re-sign Claude.app, only start it with a data folder of its own.
- Never change, move or delete the data of the default profile (`~/Library/Application Support/Claude`, `~/.claude`).
- Never start a second Claude on a data folder that is already in use. If a running Claude cannot be identified, start nothing.
- Delete a profile's data only to the Trash, after two confirmations.
- Read only the domain of an account; never store or log the full address.
