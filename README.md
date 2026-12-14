# Border installer

Interactive installer and uninstaller for the Border SSH menu.

## Install / update

Run from the repository checkout as root:

```bash
sudo ./install.sh
```

The default bridge account is `hopper`; press Enter to use it, or enter another
unprivileged Linux username. Each major action asks for confirmation (`[Y/n]`).

The installer:

- creates the bridge user when needed and ensures its login shell can execute
  the forced command;
- prepares `~/.ssh/authorized_keys` with OpenSSH-compatible permissions;
- stages the full application (`ssh-menu.sh` and every `src/*.sh` module) in
  `/usr/local/lib/border`, owned by root and executable/readable by the bridge
  account but not writable by it;
- sets `/var/ssh-menu` ownership and permissions for the bridge account;
- creates `/etc/ssh/sshd_config.d/9-<user>.conf` with `ForceCommand`, public-key
  authentication only, a TTY for the menu, and forwarding restrictions;
- validates both the complete sshd configuration and the effective settings
  for the selected user before offering to reload sshd.

Add the desired public key to the displayed `~/.ssh/authorized_keys` path before
connecting. The installer does not generate or copy an SSH key for you.

To update after changing the repository source:

```bash
git pull
sudo ./install.sh
```

Accept the runtime update prompt. The installer replaces the root-owned runtime
without touching `/var/ssh-menu/hosts.csv`.

## Uninstall

```bash
sudo ./uninstall.sh
```

The uninstaller restores a pre-existing SSH drop-in backup when available,
validates the resulting sshd configuration, and asks before reloading. It keeps
the runtime if any SSH config still references it or if a reload is pending.
Stored data and the bridge account are preserved by default. Removing the data
or account requires an explicit `y` response; the account's home directory and
SSH keys are still kept if the account is deleted.

## Paths

| Purpose | Path |
|---|---|
| Root-owned runtime | `/usr/local/lib/border` |
| SSH drop-in | `/etc/ssh/sshd_config.d/9-<user>.conf` |
| SSH public keys | `<user-home>/.ssh/authorized_keys` |
| Menu data | `/var/ssh-menu/hosts.csv` |

The SSH drop-in expects the main `/etc/ssh/sshd_config` to include
`/etc/ssh/sshd_config.d/*.conf`. The installer checks this by evaluating the
effective sshd configuration and rolls back its drop-in if the expected settings
do not take effect.
