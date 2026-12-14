# Border

**Border** is an interactive SSH gateway menu for managing and accessing remote servers through an intermediate Linux bridge account.

[English](README.md) | [Українська](README.uk.md)

## Features

- **Site-based organization** — organize SSH connections into separate sites or groups.
- **Connection management** — add, edit, remove, copy, and move connections between sites.
- **Favorites** — mark up to 9 connections per site as favorites and connect to them using number keys.
- **Custom SSH connections** — connect to arbitrary SSH hosts without saving them in the configuration.
- **SSH key management** — configure individual identity files for connections and copy public keys using `ssh-copy-id`.
- **Interactive terminal UI** — keyboard navigation, scrolling, inline hints, terminal resizing, and cursor-aware input.
- **Version information** — display the installed branch and version, with an optional background update check.
- **Secure bridge account** — public-key authentication, restricted SSH forwarding, and a root-owned application runtime.
- **Interactive installation and uninstallation** — configurable bridge account, SSH configuration validation, backup restoration, and selective cleanup.

## Requirements

- Linux host with OpenSSH Server (`sshd`).
- Bash 4.3 or newer.
- OpenSSH client (`ssh`).
- An interactive terminal with TTY support and standard terminal utilities (`tput`, `stty`, `clear`).
- The main OpenSSH configuration must include `/etc/ssh/sshd_config.d/*.conf`.

Additional utilities are used depending on the selected operations:

| Utility | Purpose |
|---|---|
| `openssl` | Generate a random, undisclosed password hash for the bridge account |
| `ssh-keygen` | Generate the outbound Ed25519 keypair |
| `ssh-copy-id` | Copy public keys to target servers from the menu |
| `git` | Read version metadata and check for remote updates |

The SSH key utilities and Git are only needed for their respective optional features.

## Installation

Clone the repository and run the installer as `root`:

```bash
git clone https://github.com/MaksOk1/border.git
cd border
sudo ./install.sh
```

During installation, you will be prompted to specify the Linux user that will act as the bridge account.

- Default username: `hopper`.
- Press `Enter` to use the default or enter another unprivileged Linux username.
- The `root` account cannot be used as the bridge account.
- Using an account with a system UID below 1000 requires additional confirmation.
- Each major installation operation requires confirmation (`[Y/n]`).

### What the installer does

#### 1. Bridge account

- Creates the user if it does not already exist.
- Creates a home directory and a `/bin/bash` login shell when needed.
- Ensures the account can execute the forced SSH command.
- Sets a randomly generated, undisclosed password hash when preparing a new account or when required for public-key authentication.
- Existing accounts and their data are preserved unless a requested operation explicitly changes them.

#### 2. SSH keys

Prepares the bridge user's `.ssh` directory:

```text
<user-home>/.ssh/
├── authorized_keys
├── id_ed25519
└── id_ed25519.pub
```

- Creates `.ssh` with permissions `0700`.
- Creates or prepares `authorized_keys` with permissions `0600`.
- Preserves existing authorized public keys.
- Offers to generate an outbound Ed25519 keypair for connections from the bridge host to target servers.
- The generated private key has no passphrase and is protected with permissions `0600`.
- The public key has permissions `0644`.

#### 3. Application runtime

Installs the application into:

```text
/usr/local/lib/border
```

The runtime contains:

- `ssh-menu.sh` — application entry point.
- `src/` — application modules.
- `.border-version` — installed branch, version, commit, and remote metadata.
- `.border-managed` — marker identifying the managed runtime.

Permissions and ownership:

| Resource | Permissions | Owner |
|---|---|---|
| Runtime directories | `0755` | `root:root` |
| `ssh-menu.sh` | `0755` | `root:root` |
| Source modules and metadata | `0644` | `root:root` |

The bridge user can execute the application but cannot modify its runtime files.

Installation uses a staging directory before replacing the active runtime. Existing unmanaged directories can be preserved as backups.

#### 4. Application data

Prepares:

```text
/var/ssh-menu
```

- Owner: bridge user.
- Directory permissions: `0700`.
- Hosts configuration: `/var/ssh-menu/hosts.csv`.
- Hosts file permissions: `0600` once created.

The application creates `hosts.csv` on its first launch if it does not exist.

Existing application data is preserved during runtime updates.

#### 5. SSH configuration

Creates the following OpenSSH drop-in:

```text
/etc/ssh/sshd_config.d/9-<user>.conf
```

The configuration applies to the selected bridge account using `Match User`.

It configures:

- `ForceCommand` to launch the Border menu.
- Public-key authentication.
- `AuthenticationMethods publickey`.
- Password authentication disabled for the bridge account.
- TTY allocation allowed for the interactive menu.
- TCP forwarding disabled.
- Stream-local forwarding disabled.
- X11 forwarding disabled.
- Agent forwarding disabled.
- Tunneling disabled.
- User RC execution disabled.

If an unmanaged drop-in already exists at the target path, the installer offers to back it up before replacing it.

#### 6. Configuration validation

Before applying the configuration, the installer:

- Checks the complete SSH configuration using `sshd -t`.
- Evaluates effective settings using `sshd -T -C`.
- Verifies that the expected `ForceCommand`, authentication, TTY, and forwarding restrictions are actually applied.
- Checks relevant `AllowUsers`, `DenyUsers`, `AllowGroups`, and `DenyGroups` restrictions.
- Restores the previous configuration or removes the new drop-in if validation fails.

#### 7. SSH daemon reload

Offers to reload or restart the SSH daemon after successful configuration validation.

Supported mechanisms include:

- systemd services;
- systemd socket units;
- OpenRC;
- SysV `service`;
- sending `SIGHUP` to the running `sshd` process.

If reloading fails or is skipped, the installer reports that the configuration is pending activation.

### SSH key configuration

Border uses two directions of SSH authentication.

**Incoming connection — client to bridge host**

Add your client machine's public key to:

```text
<user-home>/.ssh/authorized_keys
```

This allows your client to authenticate to the bridge account.

**Outgoing connection — bridge host to target servers**

After installation, the installer displays the outbound public key, if it was generated:

```text
<user-home>/.ssh/id_ed25519.pub
```

Add this key to `~/.ssh/authorized_keys` on every target server the bridge account needs to access.

Alternatively, Border can run `ssh-copy-id` directly from the menu when adding a connection or using the **Copy Key** action.

## Usage

Connect to the bridge host using the configured bridge account:

```bash
ssh hopper@bridge.example.com
```

The SSH server launches the Border menu instead of a regular shell.

The application has two navigation levels:

```text
Sites
└── SSH Connections
    ├── Server 1
    ├── Server 2
    └── Server 3
```

### Sites

Sites are logical groups used to organize SSH connections.

Examples:

```text
Production
Development
Office
Personal
ssh.example.com
```

Each site can contain multiple SSH connections.

Available operations:

- Add a new site.
- Rename an existing site.
- Remove a site and all its connections.
- Open a site to manage its connections.
- Start a custom SSH connection without saving it.

Sites are displayed alphabetically.

### SSH connections

Each connection contains:

| Field | Description | Example |
|---|---|---|
| Name | Display name shown in the menu | `Production VPS` |
| Target | SSH username and host, or SSH config alias | `admin@192.0.2.10` |
| Key | Optional private key path | `~/.ssh/id_ed25519_prod` |
| Favorite | Whether the connection is marked as a favorite | `0` / `1` |

If no identity file is specified, Border uses the bridge account's default key:

```text
~/.ssh/id_ed25519
```

Targets can be regular SSH destinations (`user@host`) or aliases defined in the bridge user's OpenSSH client configuration.

Available operations:

- Connect to a server.
- Add a connection.
- Edit its name, target, or identity file.
- Remove a connection.
- Move a connection to another site.
- Mark or unmark a connection as a favorite.
- Copy its public key to the target server using `ssh-copy-id`.
- Start a custom SSH connection.

### Favorites

Each site supports up to **9 favorites**.

Favorites are numbered from `1` to `9` and can be connected to directly using their corresponding number keys.

Press `F` to toggle the favorite status of the currently selected connection.

When the connection list exceeds the available terminal space, favorites are displayed at the top, followed by the remaining connections.

### Custom SSH connection

The `C` action starts a temporary SSH connection.

It prompts for:

- Remote username.
- IP address or hostname.

The connection uses the bridge account's default identity file and does not create a persistent entry in `hosts.csv`.

### SSH key distribution

When adding a connection, Border can offer to copy its public key automatically.

The **Copy Key** action is also available for existing connections.

Both operations use:

```bash
ssh-copy-id
```

The target server must be reachable and allow the authentication method required by `ssh-copy-id`.

## Menu controls

### General navigation

| Key | Action |
|---|---|
| `↑` / `↓` | Navigate between items |
| `Page Up` / `Page Down` | Scroll by a page |
| `Home` / `End` | Jump to the first or last item |
| `Enter` | Select the current item |
| `Esc` / `←` | Go back or cancel |

### Sites menu

| Key | Action |
|---|---|
| `Enter` | Open the selected site |
| `1-9` | Quick-select a site |
| `A` | Add a site |
| `E` | Rename a site |
| `R` / `Delete` | Remove a site and all its connections |
| `C` | Start a custom SSH connection |
| `Esc` | Exit the menu |

### SSH connections menu

| Key | Action |
|---|---|
| `Enter` | Connect to the selected server |
| `1-9` | Connect to the corresponding favorite |
| `F` | Toggle favorite status |
| `A` | Add a connection |
| `E` | Edit a connection |
| `R` / `Delete` | Remove a connection |
| `M` | Move a connection to another site |
| `K` | Copy the connection's public key using `ssh-copy-id` |
| `C` | Start a custom SSH connection |
| `Esc` / `←` | Return to the sites menu |

The interface automatically adjusts to terminal size changes and provides inline hints for available actions.

## Data storage

Border stores all site and connection information in:

```text
/var/ssh-menu/hosts.csv
```

The CSV format is:

```text
site,name,target,key,favorite
```

Where:

- `site` — site or group name.
- `name` — connection display name.
- `target` — SSH destination.
- `key` — optional identity file path.
- `favorite` — `1` for a favorite, `0` otherwise.

An empty key field means the default identity file is used.

The data file is owned by the bridge account and protected with permissions `0600`.

## Version information and update checks

The installer records the installed Git branch, version, commit, and remote repository in:

```text
/usr/local/lib/border/.border-version
```

When Git and a remote repository are available, Border periodically checks for newer remote commits or tags.

- Checks run in the background and do not block the menu.
- Results are cached for 6 hours.
- Available updates are indicated in the menu's bottom information bar.
- The check does not install or apply updates automatically.

To update the application, follow the manual update procedure below.

## Update

Pull the latest repository changes and run the installer again:

```bash
git pull
sudo ./install.sh
```

Accept the runtime update prompt during installation.

The installer replaces the root-owned application runtime in:

```text
/usr/local/lib/border
```

Existing application data is not modified, including:

```text
/var/ssh-menu/hosts.csv
```

The bridge account, SSH keys, and existing data are retained unless their corresponding operations are explicitly selected.

## Uninstallation

Run the uninstaller as `root`:

```bash
sudo ./uninstall.sh
```

Enter the same bridge username used during installation. The default is `hopper`.

### What the uninstaller does

#### 1. SSH configuration restoration

- Detects the Border-managed SSH drop-in.
- Offers to remove it.
- Restores the previous configuration from its backup, if one exists.
- Leaves SSH configurations that are not marked as Border-managed untouched.
- Validates the resulting configuration using `sshd -t`.
- Offers to reload or restart the SSH daemon.

If validation fails, the uninstaller restores the previous working drop-in.

#### 2. Runtime protection

Before removing the application, the uninstaller checks whether any SSH configuration still references:

```text
/usr/local/lib/border/ssh-menu.sh
```

The runtime is preserved if:

- An SSH configuration still references the application.
- The SSH daemon has not successfully reloaded a configuration change.
- A previous SSH reload is still pending.

In these cases, application data, the bridge account, and its home directory are also preserved.

#### 3. Interactive cleanup

Each cleanup operation requires separate confirmation.

| Resource | Path | Default |
|---|---|---|
| Application runtime | `/usr/local/lib/border` | `[Y/n]` |
| Old runtime backups | `/usr/local/lib/border.backup.*` | `[y/N]` |
| Application data | `/var/ssh-menu` | `[y/N]` |
| Bridge account | Linux user account | `[y/N]` |
| Bridge home directory | `/home/<user>` | `[y/N]` |

Additional safeguards:

- System accounts with UID below `1000` are not deleted.
- Shared or protected home directories are not removed.
- Symbolic links and mount points are protected from recursive deletion.
- The home directory can be removed independently of the user account.

Removing the bridge user's home directory also removes its SSH private keys, public keys, and `authorized_keys`.

## Directory structure and paths

| Purpose | Path |
|---|---|
| Application runtime | `/usr/local/lib/border` |
| Application entry point | `/usr/local/lib/border/ssh-menu.sh` |
| Application modules | `/usr/local/lib/border/src/` |
| Version metadata | `/usr/local/lib/border/.border-version` |
| SSH configuration drop-in | `/etc/ssh/sshd_config.d/9-<user>.conf` |
| Original SSH configuration backup | `/etc/ssh/sshd_config.d/9-<user>.conf.border-backup` |
| Incoming client public keys | `<user-home>/.ssh/authorized_keys` |
| Outbound bridge private key | `<user-home>/.ssh/id_ed25519` |
| Outbound bridge public key | `<user-home>/.ssh/id_ed25519.pub` |
| Application data directory | `/var/ssh-menu` |
| Hosts configuration | `/var/ssh-menu/hosts.csv` |

## SSH configuration requirements

Border installs its SSH configuration into:

```text
/etc/ssh/sshd_config.d/9-<user>.conf
```

The main OpenSSH configuration must include the drop-in directory:

```text
/etc/ssh/sshd_config
```

For example:

```text
Include /etc/ssh/sshd_config.d/*.conf
```

The installer checks the effective SSH configuration and verifies that the expected settings are applied to the selected bridge account.

If the drop-in is ignored, overridden by other SSH rules, or fails validation, the installer rolls back the configuration change.

The bridge account is restricted to launching the Border menu through `ForceCommand`. SSH forwarding features are disabled for that account.

## License

See [LICENSE](LICENSE).
