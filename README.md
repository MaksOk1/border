# Border

**Border** is an interactive SSH menu for managing connections to remote servers through an intermediate Linux bridge account.

[English](README.md) | [Українська](README.uk.md)

## Installation

Run the installer from the repository root as `root`:

```bash
sudo ./install.sh
```

During installation, you will be prompted to specify the user that will act as the bridge account.

- Default username: `hopper`
- Press `Enter` to use the default value, or enter another unprivileged Linux username.
- Each major operation requires confirmation (`[Y/n]`).

### What the installer does

1. **Bridge account**
   - Creates the user if it does not already exist.
   - Sets a non-guessable password hash for public-key-only SSH access.
   - Ensures the user's login shell allows execution of the forced command (`ForceCommand`).

2. **SSH keys**
   - Creates `~/.ssh/authorized_keys` with permissions `0600` for incoming client connections.
   - Offers to generate an outbound Ed25519 keypair for connecting from the bridge host to target servers:
     - `~/.ssh/id_ed25519`
     - `~/.ssh/id_ed25519.pub`

3. **Application runtime**
   - Installs the application into `/usr/local/lib/border`.
   - Copies `ssh-menu.sh` and all modules from `src/*.sh`.
   - Sets permissions:
     - Directories: `0755`.
     - Files: `0644`.
     - Owner: `root`.
   - The bridge user can read and execute the application but cannot modify it.

4. **Application data**
   - Configures `/var/ssh-menu`.
   - Sets the bridge user as its owner.
   - Sets permissions:
     - Directory: `0700`.
     - `hosts.csv`: `0600`.

5. **SSH configuration**
   - Creates `/etc/ssh/sshd_config.d/9-<user>.conf`.
   - Configures:
     - `ForceCommand` to launch the SSH menu.
     - Public-key-only authentication.
     - Mandatory TTY allocation for the menu.
     - SSH forwarding restrictions.

6. **Configuration validation**
   - Validates the complete SSH configuration using `sshd -t`.
   - Checks effective settings for the selected user using `sshd -T -C`.
   - Verifies that the configuration from `sshd_config.d` is actually applied.
   - Rolls back the created SSH drop-in if the expected settings are not effective.

7. **SSH daemon reload**
   - Offers to reload or restart the SSH daemon.
   - Supports:
     - systemd services;
     - systemd socket units;
     - OpenRC;
     - SysV `service`;
     - sending `SIGHUP`.

### SSH key configuration

After installation, the installer displays the outbound public key:

```text
<user-home>/.ssh/id_ed25519.pub
```

Add this key to `~/.ssh/authorized_keys` on every target server that the bridge host needs to access.

You must also add your client public key to:

```text
<user-home>/.ssh/authorized_keys
```

This allows you to connect to the bridge host.

## Update

To update the application after pulling changes from the repository:

```bash
git pull
sudo ./install.sh
```

Accept the runtime update prompt during installation.

The installer replaces the root-owned runtime in `/usr/local/lib/border` without modifying existing user data, including:

```text
/var/ssh-menu/hosts.csv
```

## Uninstallation

To uninstall Border, run:

```bash
sudo ./uninstall.sh
```

### What the uninstaller does

1. **SSH configuration restoration**
   - Restores a backup of the previous SSH drop-in if one exists.
   - Validates the configuration using `sshd -t`.
   - Offers to reload or restart the SSH daemon.

2. **Runtime protection**
   - Checks whether any SSH configurations still reference:
     `/usr/local/lib/border/ssh-menu.sh`.
   - If such references exist or a daemon reload is still pending, the runtime, application data, and bridge account are retained.

3. **Interactive cleanup**

   Each cleanup operation requires separate confirmation:

   | Resource | Path | Default |
   |---|---|---|
   | Application runtime | `/usr/local/lib/border` | `[Y/n]` |
   | Old runtime backups | `/usr/local/lib/border.backup.*` | `[y/N]` |
   | Application data | `/var/ssh-menu` | `[y/N]` |
   | Bridge account | Linux user account | `[y/N]` |
   | Bridge home directory | `/home/<user>` | `[y/N]` |

   Removing the home directory also removes SSH keys and `authorized_keys`. System or shared directories are skipped.

## Directory structure and paths

| Purpose | Path |
|---|---|
| Root-owned application runtime | `/usr/local/lib/border` |
| SSH configuration drop-in | `/etc/ssh/sshd_config.d/9-<user>.conf` |
| Incoming client public keys | `<user-home>/.ssh/authorized_keys` |
| Outbound bridge private key | `<user-home>/.ssh/id_ed25519` |
| Outbound bridge public key | `<user-home>/.ssh/id_ed25519.pub` |
| Application data directory | `/var/ssh-menu` |
| Hosts configuration | `/var/ssh-menu/hosts.csv` |

## SSH configuration requirements

The SSH drop-in relies on the inclusion of configuration files from:

```text
/etc/ssh/sshd_config.d/*.conf
```

Therefore, the main `/etc/ssh/sshd_config` must contain the corresponding `Include` directive.

The installer validates the effective SSH configuration and verifies that the required settings are applied to the selected bridge user.

If the expected settings are not applied, the installer rolls back the created SSH drop-in.

## Menu controls

Border provides an interactive SSH menu for navigating and managing connections.

| Key | Action |
|---|---|
| `↑` / `↓` | Navigate between menu items |
| `Enter` | Select the current item |
| `1-9` | Quick selection of the corresponding item |
| `F` | Search |
| `E` | Edit |
| `R` | Refresh |
| `A` | Add |
| `M` | Move |
| `K` | Delete |
| `C` | Copy |
| `Esc` | Go back / cancel |
