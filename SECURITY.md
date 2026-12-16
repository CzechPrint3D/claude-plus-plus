# Security

Please report security problems privately: **Security > Report a vulnerability** in this repository. Do not open a public issue for them.

Only the latest version is supported. What Claude++ does and does not touch is described in the
[README](README.md#security-and-privacy). Most valuable are reports about

- a second Claude process being started on data that is already in use,
- the default profile's data (`~/Library/Application Support/Claude`, `~/.claude`) being changed, moved or deleted,
- data being deleted outside the Trash or without both confirmations,
- the `claudeplusplus://` URL doing anything other than opening a profile,
- the full e-mail address of an account being stored or logged.
