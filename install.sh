#!/usr/bin/env bash
set -Eeuo pipefail

# Border SSH menu installer.
# Run from a checked-out repository as root: sudo ./install.sh

readonly DEFAULT_USER="hopper"
readonly APP_DIR="/usr/local/lib/border"
readonly SSHD_CONFIG="/etc/ssh/sshd_config"
readonly SSHD_DROPIN_DIR="/etc/ssh/sshd_config.d"
readonly DATA_DIR="/var/ssh-menu"
readonly APP_MARKER=".border-managed"
readonly CONFIG_MARKER="# Managed by Border installer"
readonly PENDING_DIR="/var/lib/border"
TEMP_PATHS=()

cleanup() {
    local p
    for p in "${TEMP_PATHS[@]}"; do
        [[ -n "$p" && ( -e "$p" || -L "$p" ) ]] && rm -rf -- "$p"
    done
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

SOURCE="${BASH_SOURCE[0]}"
while [[ -L "$SOURCE" ]]; do
    SOURCE_DIR="$(cd -P "$(dirname "$SOURCE")" && pwd)"
    SOURCE="$(readlink "$SOURCE")"
    [[ "$SOURCE" != /* ]] && SOURCE="$SOURCE_DIR/$SOURCE"
done
SCRIPT_DIR="$(cd -P "$(dirname "$SOURCE")" && pwd)"

log()  { printf '\n[+] %s\n' "$*"; }
info() { printf '[i] %s\n' "$*"; }
warn() { printf '[!] %s\n' "$*" >&2; }
die()  { printf '[x] %s\n' "$*" >&2; exit 1; }

confirm() {
    local answer
    [[ -t 0 ]] || die "This installer is interactive; run it from a terminal."
    read -r -p "$1 [Y/n] " answer || die "Could not read confirmation."
    [[ -z "$answer" || "$answer" =~ ^[Yy]([Ee][Ss])?$ ]]
}

confirm_no_default() {
    local answer
    [[ -t 0 ]] || die "This installer is interactive; run it from a terminal."
    read -r -p "$1 [y/N] " answer || die "Could not read confirmation."
    [[ "$answer" =~ ^[Yy]([Ee][Ss])?$ ]]
}

[[ "$EUID" -eq 0 ]] || die "Please run as root: sudo $0"
[[ -f "$SCRIPT_DIR/ssh-menu.sh" && -d "$SCRIPT_DIR/src" ]] || die "Run this script from the Border repository; ssh-menu.sh and src/ must be present."

printf '%s\n' "Border SSH menu installer" "=========================="
read -r -p "Bridge user [${DEFAULT_USER}]: " USER_INPUT || die "Could not read bridge username."
GATEWAY_USER="${USER_INPUT:-$DEFAULT_USER}"
[[ "$GATEWAY_USER" =~ ^[a-z_][a-z0-9_.-]*$ ]] || die "Invalid username '$GATEWAY_USER'. Use lowercase Linux account characters only."
(( ${#GATEWAY_USER} <= 32 )) || die "Username must be 32 characters or fewer."

USER_HOME=""
USER_GROUP=""
EXISTING_KEYS_COUNT=0

load_account() {
    local passwd_entry target_uid
    passwd_entry="$(getent passwd "$GATEWAY_USER" || true)"
    [[ -n "$passwd_entry" ]] || return 1
    target_uid="$(id -u "$GATEWAY_USER")"
    [[ "$target_uid" -ne 0 ]] || die "Using root as the bridge account is not supported; choose a dedicated unprivileged user."
    if (( target_uid < 1000 )); then
        confirm_no_default "Account '$GATEWAY_USER' has system UID $target_uid. Use it as the bridge account anyway?" || die "Aborted for system account '$GATEWAY_USER'."
    fi
    IFS=: read -r _ _ _ _ _ USER_HOME _ <<< "$passwd_entry"
    USER_GROUP="$(id -gn "$GATEWAY_USER")"
    [[ -n "$USER_HOME" && "$USER_HOME" == /* ]] || die "Could not determine an absolute home directory for $GATEWAY_USER."
    [[ "$USER_HOME" != *[[:space:]]* ]] || die "The bridge user's home path contains whitespace, which is not supported by sshd ForceCommand."
    return 0
}

set_random_password_hash() {
    local random_password password_hash
    command -v openssl >/dev/null || die "openssl is required to prepare a key-only SSH account safely."
    random_password="$(openssl rand -base64 48)" || die "Could not generate a random account password."
    password_hash="$(printf '%s' "$random_password" | openssl passwd -6 -stdin)" || die "Could not hash a random account password."
    unset random_password
    [[ -n "$password_hash" ]] || die "Generated an empty password hash; refusing to continue."
    usermod --password "$password_hash" "$GATEWAY_USER" || die "Could not set the account's non-guessable password hash."
    unset password_hash
    log "Account password is not usable/known; SSH access will be public-key-only."
}

prepare_account() {
    local account_existed=0
    if ! getent passwd "$GATEWAY_USER" >/dev/null; then
        confirm "Create bridge user '$GATEWAY_USER' with home directory and /bin/bash shell?" || die "A bridge account is required to continue."
        command -v useradd >/dev/null || die "useradd is not installed."
        command -v openssl >/dev/null || die "openssl is required to prepare a key-only SSH account safely."
        useradd --create-home --user-group --shell /bin/bash "$GATEWAY_USER" || die "Failed to create user '$GATEWAY_USER'."
        log "Created user '$GATEWAY_USER'."
        set_random_password_hash
    else
        account_existed=1
        info "User '$GATEWAY_USER' already exists."
    fi

    load_account || die "Could not read account information for '$GATEWAY_USER'."

    local current_shell password_state
    current_shell="$(getent passwd "$GATEWAY_USER" | cut -d: -f7)"
    if [[ ! -x "$current_shell" || "$current_shell" == */nologin || "$current_shell" == */false ]]; then
        confirm "Set '$GATEWAY_USER' login shell to /bin/bash so sshd can run the forced menu?" || die "The current login shell cannot run the forced command."
        usermod --shell /bin/bash "$GATEWAY_USER" || die "Failed to set the login shell."
    fi

    if [[ ! -d "$USER_HOME" ]]; then
        confirm "Create missing home directory '$USER_HOME'?" || die "The bridge user's home directory is required."
        install -d -o "$GATEWAY_USER" -g "$USER_GROUP" -m 0750 "$USER_HOME"
    elif [[ ! -L "$USER_HOME" ]]; then
        local home_owner home_mode
        home_owner="$(stat -c '%U' "$USER_HOME" 2>/dev/null || true)"
        home_mode="$(stat -c '%a' "$USER_HOME" 2>/dev/null || true)"
        if [[ "$home_owner" != "$GATEWAY_USER" && "$home_owner" != "root" ]]; then
            warn "Home directory '$USER_HOME' is owned by '$home_owner'; OpenSSH StrictModes may reject SSH keys."
        elif [[ -n "$home_mode" ]] && (( (8#$home_mode & 8#022) != 0 )); then
            if confirm "Home directory '$USER_HOME' is group/world-writable ($home_mode), which breaks OpenSSH StrictModes. Tighten permissions (chmod go-w)?"; then
                chmod go-w -- "$USER_HOME"
                log "Removed group/other write permissions on $USER_HOME."
            fi
        fi
    fi

    password_state="$(passwd -S "$GATEWAY_USER" 2>/dev/null | awk '{print $2}' || true)"
    if [[ "$password_state" == "L" || "$password_state" == "LK" ]]; then
        confirm "The account is password-locked. Set a random unknown password hash so SSH public-key authentication can work?" || die "A locked account may be rejected by sshd even for public keys."
        set_random_password_hash
    elif (( account_existed == 1 )) && [[ "$password_state" == "P" || "$password_state" == "PS" ]]; then
        if confirm_no_default "Existing user '$GATEWAY_USER' has a usable password set. Replace it with a random unknown hash so password login is disabled everywhere?"; then
            set_random_password_hash
        fi
    fi
}

prepare_ssh_directory() {
    local ssh_dir="$USER_HOME/.ssh"
    local authorized_keys="$ssh_dir/authorized_keys"
    local user_key="$ssh_dir/id_ed25519"
    local pub_key="${user_key}.pub"

    [[ ! -L "$ssh_dir" ]] || die "$ssh_dir is a symlink; refusing to change it."
    [[ ! -e "$ssh_dir" || -d "$ssh_dir" ]] || die "$ssh_dir exists but is not a directory."
    install -d -o "$GATEWAY_USER" -g "$USER_GROUP" -m 0700 "$ssh_dir"

    [[ ! -L "$authorized_keys" ]] || die "$authorized_keys is a symlink; refusing to change it."
    if [[ ! -e "$authorized_keys" ]]; then
        install -o "$GATEWAY_USER" -g "$USER_GROUP" -m 0600 /dev/null "$authorized_keys"
    else
        [[ -f "$authorized_keys" ]] || die "$authorized_keys exists but is not a regular file."
        chown "$GATEWAY_USER:$USER_GROUP" "$authorized_keys"
        chmod 0600 "$authorized_keys"
    fi

    EXISTING_KEYS_COUNT="$(grep -cve '^[[:space:]]*\(#\|$\)' "$authorized_keys" 2>/dev/null || true)"
    [[ "$EXISTING_KEYS_COUNT" =~ ^[0-9]+$ ]] || EXISTING_KEYS_COUNT=0
    if (( EXISTING_KEYS_COUNT > 0 )); then
        log "Prepared incoming public-key file: $authorized_keys ($EXISTING_KEYS_COUNT existing key(s) preserved)"
    else
        log "Prepared incoming public-key file: $authorized_keys"
    fi

    [[ ! -L "$user_key" && ! -L "$pub_key" ]] || die "SSH key path in $ssh_dir is a symlink; refusing to change it."
    if [[ ! -f "$user_key" ]]; then
        if confirm "Generate outbound SSH keypair ($user_key) for '$GATEWAY_USER' to connect to target hosts?"; then
            command -v ssh-keygen >/dev/null || die "ssh-keygen is not installed."
            local host_label
            host_label="$(hostname -s 2>/dev/null || hostname 2>/dev/null || printf 'border')"
            ssh-keygen -t ed25519 -N "" -C "${GATEWAY_USER}@${host_label}" -f "$user_key" >/dev/null \
                || die "Failed to generate SSH keypair for '$GATEWAY_USER'."
            chown "$GATEWAY_USER:$USER_GROUP" "$user_key" "$pub_key"
            chmod 0600 "$user_key"
            chmod 0644 "$pub_key"
            log "Generated outbound SSH keypair: $user_key"
        fi
    else
        chown "$GATEWAY_USER:$USER_GROUP" "$user_key"
        chmod 0600 "$user_key"
        if [[ -f "$pub_key" ]]; then
            chown "$GATEWAY_USER:$USER_GROUP" "$pub_key"
            chmod 0644 "$pub_key"
        fi
        info "Outbound SSH key already exists: $user_key"
    fi
}

write_version_metadata() {
    local target_dir="$1"
    local branch="" version="" commit="" remote_name="" remote_url=""

    _git_safe() {
        git -c safe.directory="$SCRIPT_DIR" -c safe.directory='*' -C "$SCRIPT_DIR" "$@"
    }

    if command -v git >/dev/null 2>&1 && _git_safe rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        branch="$(_git_safe symbolic-ref --short -q HEAD 2>/dev/null || printf 'detached')"
        commit="$(_git_safe rev-parse --short=7 HEAD 2>/dev/null || true)"
        version="$(_git_safe describe --tags --exact-match HEAD 2>/dev/null \
            || _git_safe describe --tags --abbrev=7 HEAD 2>/dev/null \
            || printf '%s' "$commit")"
        if [ "$branch" != "detached" ]; then
            remote_name="$(_git_safe config "branch.${branch}.remote" 2>/dev/null || true)"
        fi
        if [ -z "$remote_name" ]; then
            remote_name="$(_git_safe remote 2>/dev/null | grep -m1 '^origin$' || _git_safe remote 2>/dev/null | head -n 1 || true)"
        fi
        if [ -n "$remote_name" ]; then
            remote_url="$(_git_safe remote get-url "$remote_name" 2>/dev/null || true)"
        fi
    fi

    cat > "$target_dir/.border-version" <<EOF_VER
BORDER_BRANCH=${branch:-unknown}
BORDER_VERSION=${version:-dev}
BORDER_COMMIT=${commit}
BORDER_REMOTE=${remote_url}
EOF_VER
    chmod 0644 "$target_dir/.border-version"
}

install_runtime() {
    local stage old_dir backup_dir

    if [[ -e "$APP_DIR" || -L "$APP_DIR" ]]; then
        if [[ -L "$APP_DIR" || ! -f "$APP_DIR/$APP_MARKER" ]]; then
            confirm "'$APP_DIR' already exists and is not marked as Border-managed. Back it up and replace it?" || return 1
        fi
    fi

    install -d -o root -g root -m 0755 /usr/local/lib
    stage="$(mktemp -d "${APP_DIR}.staging.XXXXXX")"
    TEMP_PATHS+=("$stage")
    cp "$SCRIPT_DIR/ssh-menu.sh" "$stage/ssh-menu.sh"
    mkdir "$stage/src"
    cp -a "$SCRIPT_DIR/src/." "$stage/src/"

    # The bridge account can execute/read the program but cannot alter it.
    chown -R root:root "$stage"
    chmod 0755 "$stage" "$stage/src" "$stage/ssh-menu.sh"
    find "$stage/src" -type d -exec chmod 0755 {} +
    find "$stage/src" -type f -exec chmod 0644 {} +
    printf '%s\n' "Managed by Border installer; do not edit this directory directly." > "$stage/$APP_MARKER"
    chmod 0644 "$stage/$APP_MARKER"

    write_version_metadata "$stage"

    old_dir=""
    if [[ -e "$APP_DIR" || -L "$APP_DIR" ]]; then
        old_dir="${APP_DIR}.previous.$$"
        mv -- "$APP_DIR" "$old_dir"
    fi

    if ! mv -- "$stage" "$APP_DIR"; then
        [[ -n "$old_dir" && -e "$old_dir" ]] && mv -- "$old_dir" "$APP_DIR"
        rm -rf -- "$stage"
        return 1
    fi

    if [[ -n "$old_dir" && -e "$old_dir" ]]; then
        if [[ ! -L "$old_dir" && -f "$old_dir/$APP_MARKER" ]]; then
            rm -rf -- "$old_dir"
        else
            backup_dir="${APP_DIR}.backup.$(date +%Y%m%d%H%M%S)"
            mv -- "$old_dir" "$backup_dir"
            info "Previous unmanaged directory was preserved at $backup_dir"
        fi
    fi

    log "Installed/updated runtime in $APP_DIR (root-owned, executable, and read-only to the bridge user)."
}

prepare_data_dir() {
    [[ ! -L "$DATA_DIR" ]] || die "$DATA_DIR is a symlink; refusing to change it."
    [[ ! -e "$DATA_DIR" || -d "$DATA_DIR" ]] || die "$DATA_DIR exists but is not a directory."
    install -d -o "$GATEWAY_USER" -g "$USER_GROUP" -m 0700 "$DATA_DIR"
    if [[ -e "$DATA_DIR/hosts.csv" || -L "$DATA_DIR/hosts.csv" ]]; then
        [[ ! -L "$DATA_DIR/hosts.csv" ]] || die "$DATA_DIR/hosts.csv is a symlink; refusing to change it."
        [[ -f "$DATA_DIR/hosts.csv" ]] || die "$DATA_DIR/hosts.csv exists but is not a regular file."
        chown "$GATEWAY_USER:$USER_GROUP" "$DATA_DIR/hosts.csv"
        chmod 0600 "$DATA_DIR/hosts.csv"
    fi
    log "Data directory is writable only by $GATEWAY_USER: $DATA_DIR"
}

warn_existing_sshd_conflicts() {
    local target_dropin="$1"
    local -a files_to_scan=("$SSHD_CONFIG")
    local -a found_conflicts=()
    local f

    if [[ -d "$SSHD_DROPIN_DIR" ]]; then
        shopt -s nullglob
        for f in "$SSHD_DROPIN_DIR"/*.conf; do
            [[ "$f" == "$target_dropin" ]] && continue
            files_to_scan+=("$f")
        done
        shopt -u nullglob
    fi

    if ! grep -Eiq '^[[:space:]]*Include[[:space:]]+.*sshd_config\.d' "$SSHD_CONFIG"; then
        warn "$SSHD_CONFIG does not appear to include $SSHD_DROPIN_DIR/*.conf; drop-in settings may be ignored."
    fi

    for f in "${files_to_scan[@]}"; do
        [[ -f "$f" ]] || continue
        if grep -Eiq "^[[:space:]]*Match[[:space:]].*\b${GATEWAY_USER}\b|^[[:space:]]*(AllowUsers|DenyUsers|AllowGroups|DenyGroups)[[:space:]]" "$f"; then
            found_conflicts+=("$f")
        fi
    done

    if (( ${#found_conflicts[@]} > 0 )); then
        warn "Found existing user/access rules in OpenSSH configuration:"
        printf '  - %s\n' "${found_conflicts[@]}" >&2
        warn "OpenSSH applies the first matching rule; Border will verify the effective configuration after writing."
    fi
}

sshd_effective_config_is_correct() {
    local effective directive line tokens token user_pat allowed user_groups grp
    local context="user=${GATEWAY_USER},host=localhost,addr=127.0.0.1"
    if ! effective="$("$SSHD_BIN" -T -f "$SSHD_CONFIG" -C "$context" 2>&1)"; then
        warn "Could not evaluate the effective sshd configuration:"
        warn "$effective"
        return 1
    fi

    for directive in \
        "forcecommand ${APP_DIR}/ssh-menu.sh" \
        "pubkeyauthentication yes" \
        "authenticationmethods publickey" \
        "passwordauthentication no" \
        "permittty yes" \
        "allowtcpforwarding no" \
        "allowstreamlocalforwarding no" \
        "x11forwarding no" \
        "allowagentforwarding no" \
        "permittunnel no" \
        "permituserrc no" \
        "permituserenvironment no"; do
        if ! grep -Fqx -- "$directive" <<< "$effective"; then
            warn "sshd does not apply the expected setting: $directive"
            warn "Check $SSHD_CONFIG and $SSHD_DROPIN_DIR/*.conf for overriding global or Match directives."
            return 1
        fi
    done

    # Check effective AllowUsers / DenyUsers / AllowGroups / DenyGroups rules
    line="$(grep -E '^denyusers ' <<< "$effective" || true)"
    if [[ -n "$line" ]]; then
        read -r _ tokens <<< "$line"
        for token in $tokens; do
            user_pat="${token%%@*}"
            if [[ "$GATEWAY_USER" == $user_pat ]]; then
                warn "Effective sshd DenyUsers rule ($token) blocks '$GATEWAY_USER'."
                return 1
            fi
        done
    fi

    line="$(grep -E '^allowusers ' <<< "$effective" || true)"
    if [[ -n "$line" ]]; then
        allowed=0
        read -r _ tokens <<< "$line"
        for token in $tokens; do
            user_pat="${token%%@*}"
            if [[ "$GATEWAY_USER" == $user_pat ]]; then
                allowed=1
                break
            fi
        done
        if (( allowed == 0 )); then
            warn "Effective sshd AllowUsers rule ($tokens) does not include '$GATEWAY_USER'."
            return 1
        fi
    fi

    user_groups="$(id -Gn "$GATEWAY_USER" 2>/dev/null || true)"
    line="$(grep -E '^denygroups ' <<< "$effective" || true)"
    if [[ -n "$line" ]]; then
        read -r _ tokens <<< "$line"
        for token in $tokens; do
            for grp in $user_groups; do
                if [[ "$grp" == $token ]]; then
                    warn "Effective sshd DenyGroups rule ($token) blocks '$GATEWAY_USER'."
                    return 1
                fi
            done
        done
    fi

    line="$(grep -E '^allowgroups ' <<< "$effective" || true)"
    if [[ -n "$line" ]]; then
        allowed=0
        read -r _ tokens <<< "$line"
        for token in $tokens; do
            for grp in $user_groups; do
                if [[ "$grp" == $token ]]; then
                    allowed=1
                    break 2
                fi
            done
        done
        if (( allowed == 0 )); then
            warn "Effective sshd AllowGroups rule ($tokens) does not match any group of '$GATEWAY_USER'."
            return 1
        fi
    fi

    return 0
}

ensure_sshd_privsep_dir() {
    local privsep_dir
    for privsep_dir in /run/sshd /var/run/sshd; do
        if [[ -d "$privsep_dir" ]]; then
            return 0
        fi
    done

    if command -v systemd-tmpfiles >/dev/null 2>&1 && [[ -f /usr/lib/tmpfiles.d/sshd.conf ]]; then
        systemd-tmpfiles --create /usr/lib/tmpfiles.d/sshd.conf 2>/dev/null || true
    fi

    if [[ ! -d /run/sshd && ! -L /run/sshd ]]; then
        install -d -o root -g root -m 0755 /run/sshd
        info "Created OpenSSH privilege separation directory: /run/sshd"
    fi
}

install_sshd_config() {
    local config_file backup_file temp_file snapshot had_config=0 effective_ok=0 backup_created=0

    [[ -f "$SSHD_CONFIG" ]] || { warn "$SSHD_CONFIG not found; cannot configure OpenSSH."; return 1; }
    SSHD_BIN="$(command -v sshd || true)"
    [[ -n "$SSHD_BIN" ]] || { warn "sshd is not installed or not in PATH."; return 1; }

    config_file="$SSHD_DROPIN_DIR/9-${GATEWAY_USER}.conf"
    backup_file="${config_file}.border-backup"

    warn_existing_sshd_conflicts "$config_file"

    if [[ ! -d "$SSHD_DROPIN_DIR" ]]; then
        confirm "Create OpenSSH drop-in directory '$SSHD_DROPIN_DIR'?" || return 1
        install -d -o root -g root -m 0755 "$SSHD_DROPIN_DIR"
    fi

    [[ ! -L "$config_file" && ! -L "$backup_file" ]] || { warn "Refusing to follow a symlink at the managed SSH config or backup path."; return 1; }

    if [[ -e "$config_file" ]]; then
        if grep -Fq "$CONFIG_MARKER" "$config_file"; then
            info "Updating existing Border-managed drop-in: $config_file"
        else
            confirm "'$config_file' already exists and is not Border-managed. Back it up and replace it?" || return 1
            if [[ -e "$backup_file" ]]; then
                warn "A backup already exists at $backup_file; refusing to overwrite it. Move that backup first."
                return 1
            fi
            cp -a -- "$config_file" "$backup_file"
            backup_created=1
            info "Original SSH configuration backed up to $backup_file"
        fi
    fi

    snapshot="$(mktemp)"
    temp_file="$(mktemp "$SSHD_DROPIN_DIR/.9-${GATEWAY_USER}.XXXXXX")"
    TEMP_PATHS+=("$snapshot" "$temp_file")
    if [[ -e "$config_file" ]]; then
        cp -a -- "$config_file" "$snapshot"
        had_config=1
    fi

    # Note: PermitUserEnvironment is global-only in OpenSSH (defaults to no) and is checked via sshd -T.
    cat > "$temp_file" <<EOF_CONFIG
${CONFIG_MARKER}; local changes will be replaced by install.sh.
Match User ${GATEWAY_USER}
    ForceCommand ${APP_DIR}/ssh-menu.sh
    PubkeyAuthentication yes
    AuthenticationMethods publickey
    PasswordAuthentication no
    PermitTTY yes
    AllowTcpForwarding no
    AllowStreamLocalForwarding no
    X11Forwarding no
    AllowAgentForwarding no
    PermitTunnel no
    PermitUserRC no
Match all
EOF_CONFIG
    chown root:root "$temp_file"
    chmod 0644 "$temp_file"
    mv -f -- "$temp_file" "$config_file"

    ensure_sshd_privsep_dir

    if ! "$SSHD_BIN" -t -f "$SSHD_CONFIG"; then
        warn "sshd configuration validation failed; restoring the previous drop-in."
    elif sshd_effective_config_is_correct; then
        effective_ok=1
    else
        warn "The drop-in was not applied as expected; restoring the previous drop-in."
    fi

    if (( effective_ok == 0 )); then
        if (( had_config == 1 )); then
            cp -a -- "$snapshot" "$config_file"
        else
            rm -f -- "$config_file"
        fi
        rm -f -- "$snapshot"
        (( backup_created == 0 )) || rm -f -- "$backup_file"
        return 1
    fi

    rm -f -- "$snapshot"
    CONFIG_UPDATED=1
    log "Validated OpenSSH drop-in: $config_file"
}

reload_sshd() {
    local sock svc
    if command -v systemctl >/dev/null 2>&1; then
        for sock in sshd.socket ssh.socket; do
            if systemctl is-active --quiet "$sock" 2>/dev/null; then
                svc="${sock%.socket}.service"
                if systemctl is-active --quiet "$svc" 2>/dev/null || systemctl is-failed --quiet "$svc" 2>/dev/null; then
                    systemctl reset-failed "$svc" 2>/dev/null || true
                    if systemctl restart "$svc"; then
                        log "Restarted ${svc} under ${sock}."
                        return 0
                    fi
                fi
                if systemctl restart "$sock"; then
                    log "Restarted ${sock} (new connections will use the updated sshd config)."
                    return 0
                fi
            fi
        done
        for svc in sshd.service ssh.service; do
            if systemctl is-active --quiet "$svc" 2>/dev/null; then
                if systemctl reload "$svc"; then
                    log "Reloaded ${svc}."
                    return 0
                fi
            fi
        done
    fi
    if command -v rc-service >/dev/null 2>&1; then
        if rc-service sshd status >/dev/null 2>&1 && rc-service sshd reload; then
            log "Reloaded sshd via OpenRC."
            return 0
        fi
    fi
    if command -v service >/dev/null 2>&1; then
        if service sshd reload 2>/dev/null || service ssh reload 2>/dev/null; then
            log "Reloaded the SSH service."
            return 0
        fi
    fi
    if [[ -r /run/sshd.pid ]]; then
        local sshd_pid
        sshd_pid="$(tr -dc '0-9' < /run/sshd.pid)"
        if [[ -n "$sshd_pid" ]] && kill -0 "$sshd_pid" 2>/dev/null; then
            if kill -HUP "$sshd_pid"; then
                log "Sent SIGHUP to sshd (PID ${sshd_pid})."
                return 0
            fi
        fi
    fi
    warn "Could not reload the SSH daemon automatically. Reload it manually (for example: systemctl reload sshd)."
    return 1
}

CONFIG_UPDATED=0
SSHD_BIN=""
SSHD_DROPIN_STATUS="skipped"
SSHD_RELOAD_STATUS="not_needed"

if confirm "Prepare bridge account '$GATEWAY_USER' (create it if missing and ensure it can run commands)?"; then
    prepare_account
else
    load_account || die "User '$GATEWAY_USER' does not exist; cannot continue without the account."
    current_shell="$(getent passwd "$GATEWAY_USER" | cut -d: -f7)"
    [[ -x "$current_shell" && "$current_shell" != */nologin && "$current_shell" != */false ]] || die "The login shell '$current_shell' cannot execute ForceCommand. Re-run and allow the installer to change it to /bin/bash."
    password_state="$(passwd -S "$GATEWAY_USER" 2>/dev/null | awk '{print $2}' || true)"
    [[ "$password_state" != "L" && "$password_state" != "LK" ]] || die "The account is password-locked and may be denied even for public-key SSH. Re-run and allow account preparation."
    info "Using existing account without changing its shell/home."
fi

if confirm "Copy/update the full Border runtime to $APP_DIR and set safe execution permissions?"; then
    install_runtime || die "Runtime installation failed."
else
    [[ -x "$APP_DIR/ssh-menu.sh" && -f "$APP_DIR/$APP_MARKER" ]] || die "No managed runtime is installed at $APP_DIR."
    info "Keeping the existing runtime."
fi

if confirm "Prepare $USER_HOME/.ssh (authorized_keys and outbound keypair) with safe permissions?"; then
    prepare_ssh_directory
else
    if [[ -f "$USER_HOME/.ssh/authorized_keys" ]]; then
        EXISTING_KEYS_COUNT="$(grep -cve '^[[:space:]]*\(#\|$\)' "$USER_HOME/.ssh/authorized_keys" 2>/dev/null || true)"
        [[ "$EXISTING_KEYS_COUNT" =~ ^[0-9]+$ ]] || EXISTING_KEYS_COUNT=0
    fi
    info "Skipped SSH key directory preparation. Add the public key manually and verify its permissions."
fi

if confirm "Prepare $DATA_DIR and grant ownership to '$GATEWAY_USER'?"; then
    prepare_data_dir
else
    info "Skipped data-directory ownership setup. The menu may not be able to save changes until this is fixed."
fi

if confirm "Install/update the sshd ForceCommand drop-in for '$GATEWAY_USER'?"; then
    if install_sshd_config; then
        SSHD_DROPIN_STATUS="installed"
    else
        SSHD_DROPIN_STATUS="failed"
        warn "SSH drop-in was not installed. Review the message above; no daemon reload was attempted."
    fi
else
    info "Skipped sshd configuration."
fi

if (( CONFIG_UPDATED )); then
    if confirm "Reload the SSH daemon now?"; then
        if reload_sshd; then
            SSHD_RELOAD_STATUS="reloaded"
            rm -f -- "${PENDING_DIR}/ssh-reload-pending-${GATEWAY_USER}"
            rmdir --ignore-fail-on-non-empty -- "$PENDING_DIR" 2>/dev/null || true
        else
            SSHD_RELOAD_STATUS="pending"
            warn "The configuration is installed and validated, but the running daemon was not reloaded."
        fi
    else
        SSHD_RELOAD_STATUS="pending"
        warn "The running daemon has not been reloaded. Apply it manually when ready."
    fi
fi

HOST_DISPLAY="$(hostname -f 2>/dev/null || hostname 2>/dev/null || printf '<bridge-host>')"
DROPIN_PATH="${SSHD_DROPIN_DIR}/9-${GATEWAY_USER}.conf"

log "Installation summary"
printf '  Bridge user:  %s (home: %s)\n' "$GATEWAY_USER" "$USER_HOME"
printf '  Menu runtime: %s/ssh-menu.sh\n' "$APP_DIR"
printf '  Data storage: %s/hosts.csv\n' "$DATA_DIR"
case "$SSHD_DROPIN_STATUS" in
    installed)
        printf '  SSH drop-in:  %s (validated; daemon: %s)\n' "$DROPIN_PATH" "$SSHD_RELOAD_STATUS"
        ;;
    failed)
        printf '  SSH drop-in:  NOT INSTALLED (%s rolled back due to validation error)\n' "$DROPIN_PATH"
        ;;
    skipped)
        printf '  SSH drop-in:  SKIPPED (not configured by installer)\n'
        ;;
esac

if [[ -f "$USER_HOME/.ssh/id_ed25519.pub" ]]; then
    printf '\nOutbound public key for %s:\n' "$GATEWAY_USER"
    cat -- "$USER_HOME/.ssh/id_ed25519.pub"
fi

printf '\nNext steps:\n'
step_num=1

if [[ "$SSHD_DROPIN_STATUS" == "failed" ]]; then
    printf '  %d. Fix the OpenSSH configuration issue shown above and re-run:\n     sudo %s/install.sh\n' \
        "$step_num" "$SCRIPT_DIR"
    ((++step_num))
elif [[ "$SSHD_DROPIN_STATUS" == "skipped" ]]; then
    printf '  %d. Re-run sudo %s/install.sh and accept sshd configuration so %s launches the menu on SSH login.\n' \
        "$step_num" "$SCRIPT_DIR" "$GATEWAY_USER"
    ((++step_num))
elif [[ "$SSHD_RELOAD_STATUS" == "pending" ]]; then
    printf '  %d. Reload the SSH daemon to activate the new drop-in:\n     sudo systemctl reload sshd   # or: sudo systemctl reload ssh\n' \
        "$step_num"
    ((++step_num))
fi

if (( EXISTING_KEYS_COUNT == 0 )); then
    printf '  %d. Authorize your client device by adding its public key to:\n     %s/.ssh/authorized_keys\n' \
        "$step_num" "$USER_HOME"
    ((++step_num))
else
    printf '  %d. Client access is ready (%d key(s) in %s/.ssh/authorized_keys).\n' \
        "$step_num" "$EXISTING_KEYS_COUNT" "$USER_HOME"
    ((++step_num))
fi

if [[ -f "$USER_HOME/.ssh/id_ed25519.pub" ]]; then
    printf '  %d. Copy the outbound public key above to target servers'\'' ~/.ssh/authorized_keys\n     (or press [A] / [K] inside the Border menu to run ssh-copy-id automatically).\n' \
        "$step_num"
    ((++step_num))
fi

printf '  %d. Connect from your client machine to open the Border menu:\n     ssh %s@%s\n' \
    "$step_num" "$GATEWAY_USER" "$HOST_DISPLAY"
