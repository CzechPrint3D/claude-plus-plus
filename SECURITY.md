# Security

Please report security problems privately: **Security > Report a vulnerability** in this repository. Do not open a public issue for them.

Only the latest version is supported. What Claude++ does and does not touch is described in the
[README](README.md#security-and-privacy). Most valuable are reports about

- a second Claude process being started on data that is already in use,
- the default profile's data (`~/Library/Application Support/Claude`, `~/.claude`) being changed, moved or deleted,
- data being deleted outside the Trash or without both confirmations,
- the `claudeplusplus://` URL doing anything other than opening a profile,
- the full e-mail address of an account, or what a chat says, being stored or logged,
- an update of Claude++ (in the app or with `install.sh`) installing anything that does not match the SHA-256 GitHub publishes,
- forwarding a notification click sending anything other than a session link to a running Claude process, or starting anything,
- the notification-click watcher (`log stream`) reading anything beyond `usernoted`'s lines about Claude notification clicks,
- a command (`--add-profile` and others) or an agent following [the agent guide](docs/agent-guide.md) changing data it must not touch.
