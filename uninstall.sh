#!/usr/bin/env bash
set -Eeuo pipefail

# Border SSH menu uninstaller.
# Run as root: sudo ./uninstall.sh

readonly DEFAULT_USER="hopper"
readonly APP_DIR="/usr/local/lib/border"
readonly APP_MARKER=".border-managed"
readonly SSHD_CONFIG="/etc/ssh/sshd_config"
readonly SSHD_DROPIN_DIR="/etc/ssh/sshd_config.d"
readonly DATA_DIR="/var/ssh-menu"
readonly CONFIG_MARKER="# Managed by Border installer"
readonly PENDING_DIR="/var/lib/border"
CONFIG_SNAPSHOT=""

cleanup() {
    if [[ -n "$CONFIG_SNAPSHOT" && -f "$CONFIG_SNAPSHOT" ]]; then
        rm -f -- "$CONFIG_SNAPSHOT"
    fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

log()  { printf '\n[+] %s\n' "$*"; }
info() { printf '[i] %s\n' "$*"; }
warn() { printf '[!] %s\n' "$*" >&2; }
die()  { printf '[x] %s\n' "$*" >&2; exit 1; }

confirm() {
    local answer
    [[ -t 0 ]] || die "This uninstaller is interactive; run it from a terminal."
    read -r -p "$1 [Y/n] " answer || die "Could not read confirmation."
    [[ -z "$answer" || "$answer" =~ ^[Yy]([Ee][Ss])?$ ]]
}

confirm_no_default() {
    local answer
    [[ -t 0 ]] || die "This uninstaller is interactive; run it from a terminal."
    read -r -p "$1 [y/N] " answer || die "Could not read confirmation."
    [[ "$answer" =~ ^[Yy]([Ee][Ss])?$ ]]
}

[[ "$EUID" -eq 0 ]] || die "Please run as root: sudo $0"

printf '%s\n' "Border SSH menu uninstaller" "============================"
read -r -p "Bridge user [${DEFAULT_USER}]: " USER_INPUT || die "Could not read bridge username."
GATEWAY_USER="${USER_INPUT:-$DEFAULT_USER}"
[[ "$GATEWAY_USER" =~ ^[a-z_][a-z0-9_.-]*$ ]] || die "Invalid username '$GATEWAY_USER'."
(( ${#GATEWAY_USER} <= 32 )) || die "Username must be 32 characters or fewer."
[[ "$GATEWAY_USER" != "root" ]] || die "Refusing to uninstall the bridge configuration for root."

# Capture account metadata before userdel so home directory cleanup remains possible
USER_EXISTS=0
USER_UID=""
USER_HOME=""
if PASSWD_ENTRY="$(getent passwd "$GATEWAY_USER" 2>/dev/null)" && [[ -n "$PASSWD_ENTRY" ]]; then
    USER_EXISTS=1
    IFS=: read -r _ _ USER_UID _ _ USER_HOME _ <<< "$PASSWD_ENTRY"
elif [[ -d "/home/${GATEWAY_USER}" && ! -L "/home/${GATEWAY_USER}" ]]; then
    USER_HOME="/home/${GATEWAY_USER}"
fi

is_safe_home_dir() {
    local dir="$1"
    [[ -n "$dir" && "$dir" == /* && ! -L "$dir" && -d "$dir" ]] || return 1
    case "$dir" in
        /|/bin|/boot|/dev|/etc|/home|/lib|/lib64|/media|/mnt|/opt|/proc|/root|/run|/sbin|/srv|/sys|/tmp|/usr|/var)
            return 1
            ;;
    esac
    local trimmed="${dir#/}"
    [[ "$trimmed" == */* ]] || return 1
    if getent passwd | awk -F: -v u="$GATEWAY_USER" -v h="$dir" '$1 != u && $6 == h { found=1 } END { exit !found }'; then
        return 1
    fi
    return 0
}

CONFIG_FILE="$SSHD_DROPIN_DIR/9-${GATEWAY_USER}.conf"
BACKUP_FILE="${CONFIG_FILE}.border-backup"
CONFIG_CHANGED=0
RELOAD_OK=1
PENDING_FILE="${PENDING_DIR}/ssh-reload-pending-${GATEWAY_USER}"
PENDING_EXISTED=0
if [[ -e "$PENDING_FILE" ]]; then
    PENDING_EXISTED=1
fi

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

if [[ -L "$CONFIG_FILE" || -L "$BACKUP_FILE" ]]; then
    warn "Found a symlink at the SSH drop-in or backup path; refusing to change it."
elif [[ -f "$CONFIG_FILE" ]] && grep -Fq "$CONFIG_MARKER" "$CONFIG_FILE"; then
    if confirm "Remove Border's sshd drop-in for '$GATEWAY_USER' (restore its backup if one exists)?"; then
        CONFIG_SNAPSHOT="$(mktemp)"
        cp -a -- "$CONFIG_FILE" "$CONFIG_SNAPSHOT"
        if [[ -f "$BACKUP_FILE" ]]; then
            cp -a -- "$BACKUP_FILE" "$CONFIG_FILE"
            log "Restored the previous SSH configuration from $BACKUP_FILE"
        else
            rm -f -- "$CONFIG_FILE"
            log "Removed $CONFIG_FILE"
        fi
        CONFIG_CHANGED=1
    else
        info "Keeping the sshd drop-in."
    fi
elif [[ -e "$CONFIG_FILE" ]]; then
    warn "$CONFIG_FILE is not marked as Border-managed; it will not be modified."
else
    info "No Border sshd drop-in found for '$GATEWAY_USER'."
fi

# Handle orphaned backup if drop-in was already removed or edited without marker
if (( CONFIG_CHANGED == 0 )) && [[ -f "$BACKUP_FILE" && ! -L "$BACKUP_FILE" ]]; then
    if [[ ! -e "$CONFIG_FILE" ]]; then
        if confirm "Found orphaned backup $BACKUP_FILE while $CONFIG_FILE is absent. Restore it?"; then
            CONFIG_SNAPSHOT="$(mktemp)"
            cp -a -- "$BACKUP_FILE" "$CONFIG_FILE"
            CONFIG_CHANGED=1
            log "Restored $CONFIG_FILE from $BACKUP_FILE"
        elif confirm_no_default "Remove orphaned backup file $BACKUP_FILE?"; then
            rm -f -- "$BACKUP_FILE"
            log "Removed $BACKUP_FILE"
        fi
    elif confirm_no_default "Remove leftover backup file $BACKUP_FILE?"; then
        rm -f -- "$BACKUP_FILE"
        log "Removed $BACKUP_FILE"
    fi
fi

if (( CONFIG_CHANGED || PENDING_EXISTED )); then
    SSHD_BIN="$(command -v sshd || true)"
    if [[ -z "$SSHD_BIN" || ! -f "$SSHD_CONFIG" ]] || ! "$SSHD_BIN" -t -f "$SSHD_CONFIG"; then
        warn "The resulting sshd configuration did not validate. The daemon was not reloaded."
        if (( CONFIG_CHANGED )); then
            if [[ -s "$CONFIG_SNAPSHOT" ]]; then
                cp -a -- "$CONFIG_SNAPSHOT" "$CONFIG_FILE"
            else
                rm -f -- "$CONFIG_FILE"
            fi
            CONFIG_CHANGED=0
            warn "Reverted the SSH drop-in change so the previously working configuration remains in place."
        fi
        RELOAD_OK=$(( PENDING_EXISTED ? 0 : 1 ))
    elif confirm "Reload the SSH daemon to apply/complete the removal?"; then
        if reload_sshd; then
            rm -f -- "$PENDING_FILE"
            rmdir --ignore-fail-on-non-empty -- "$PENDING_DIR" 2>/dev/null || true
            if (( CONFIG_CHANGED )) && [[ -f "$BACKUP_FILE" ]]; then
                rm -f -- "$BACKUP_FILE"
            fi
            RELOAD_OK=1
        else
            RELOAD_OK=0
        fi
    else
        warn "The running daemon may still have the previous configuration; runtime files will be kept."
        RELOAD_OK=0
    fi

    if (( RELOAD_OK == 0 )); then
        install -d -o root -g root -m 0755 "$PENDING_DIR"
        : > "$PENDING_FILE"
        chmod 0600 "$PENDING_FILE"
    fi
fi
[[ -z "$CONFIG_SNAPSHOT" ]] || rm -f -- "$CONFIG_SNAPSHOT"

# Do not remove the shared runtime while any SSH configuration still references it.
APP_REFERENCES=()
if [[ -f "$SSHD_CONFIG" ]]; then
    mapfile -t APP_REFERENCES < <(grep -lF -- "$APP_DIR/ssh-menu.sh" "$SSHD_CONFIG" "$SSHD_DROPIN_DIR"/*.conf 2>/dev/null || true)
fi
if (( ${#APP_REFERENCES[@]} > 0 )); then
    info "The runtime is still referenced by SSH configuration:"
    printf '  %s\n' "${APP_REFERENCES[@]}"
    info "Keeping $APP_DIR."
elif (( CONFIG_CHANGED && RELOAD_OK == 0 )); then
    info "Keeping $APP_DIR because the running sshd may still use it."
else
    if [[ -f "$APP_DIR/$APP_MARKER" ]]; then
        if confirm "Remove the Border runtime from $APP_DIR?"; then
            rm -rf -- "$APP_DIR"
            log "Removed the Border runtime."
        else
            info "Keeping the Border runtime."
        fi
    else
        info "No Border-managed runtime found at $APP_DIR; leaving it untouched."
    fi

    shopt -s nullglob
    APP_BACKUPS=("${APP_DIR}.backup."*)
    shopt -u nullglob
    if (( ${#APP_BACKUPS[@]} > 0 )); then
        if confirm_no_default "Remove old runtime backup directories (${APP_BACKUPS[*]})?"; then
            rm -rf -- "${APP_BACKUPS[@]}"
            log "Removed old runtime backup directories."
        else
            info "Keeping old runtime backup directories."
        fi
    fi
fi

if (( ${#APP_REFERENCES[@]} > 0 || RELOAD_OK == 0 )); then
    info "Preserving $DATA_DIR, bridge account, and home directory while the SSH daemon may still use Border."
else
    if [[ -L "$DATA_DIR" ]]; then
        warn "$DATA_DIR is a symlink; refusing to remove it."
    elif [[ -d "$DATA_DIR" ]]; then
        if command -v mountpoint >/dev/null 2>&1 && mountpoint -q -- "$DATA_DIR"; then
            warn "$DATA_DIR is a mountpoint; refusing to remove it recursively."
        elif confirm_no_default "Permanently delete stored hosts and data in $DATA_DIR?"; then
            rm -rf -- "$DATA_DIR"
            log "Removed stored Border data."
        else
            info "Preserved stored data in $DATA_DIR."
        fi
    fi

    if (( USER_EXISTS == 1 )); then
        if [[ -n "$USER_UID" ]] && (( USER_UID < 1000 )); then
            warn "Account '$GATEWAY_USER' has system UID $USER_UID; refusing to delete this account."
        else
            if command -v pgrep >/dev/null 2>&1 && pgrep -u "$GATEWAY_USER" >/dev/null 2>&1; then
                warn "User '$GATEWAY_USER' currently has active processes or SSH sessions running."
            fi
            if confirm_no_default "Delete the bridge account '$GATEWAY_USER'?"; then
                if userdel "$GATEWAY_USER"; then
                    log "Deleted account '$GATEWAY_USER'."
                else
                    warn "Could not delete '$GATEWAY_USER' (terminate active sessions/processes first)."
                fi
            else
                info "Keeping bridge account '$GATEWAY_USER'."
            fi
        fi
    else
        info "Bridge account '$GATEWAY_USER' does not exist."
    fi

    if is_safe_home_dir "$USER_HOME"; then
        if confirm_no_default "Permanently delete home directory '$USER_HOME' (including .ssh keys and authorized_keys)?"; then
            rm -rf -- "$USER_HOME"
            log "Removed home directory '$USER_HOME'."
        else
            info "Preserved home directory '$USER_HOME'."
        fi
    elif [[ -L "$USER_HOME" ]]; then
        warn "$USER_HOME is a symlink; refusing to remove it."
    fi
fi

log "Uninstallation flow finished."
