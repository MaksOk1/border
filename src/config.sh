#!/usr/bin/env bash

# Default SSH key and storage paths
umask 077
if [[ -z "${HOME:-}" ]]; then
    HOME="$(getent passwd "$(id -un)" 2>/dev/null | cut -d: -f6)"
fi
# Use the current account's home directory so a custom bridge user works too.
DEFAULT_KEY="${DEFAULT_KEY:-${HOME}/.ssh/id_ed25519}"
DATA_DIR="/var/ssh-menu"
DATA_FILE="${DATA_DIR}/hosts.csv"
MAX_FAVORITES=9

# Transient status line shown in the bottom info bar
STATUS_MSG=""
TMP_FILE=""
TERM_ROWS=24
TERM_COLS=80
WINCH_DIRTY=0

# ANSI styling
C_RESET=$'\e[0m'
C_BOLD=$'\e[1m'
C_DIM=$'\e[2m'
C_GREEN=$'\e[1;32m'
C_YELLOW=$'\e[1;33m'
C_CYAN=$'\e[1;36m'
C_RED=$'\e[1;31m'
C_REV=$'\e[7m'

cleanup() {
    [[ -n "$TMP_FILE" && -f "$TMP_FILE" ]] && rm -f "$TMP_FILE"
    printf '\e[?7h' 2>/dev/null || true
    tput cnorm 2>/dev/null || true
}
trap 'cleanup' EXIT
trap 'cleanup; echo; exit 0' INT TERM
trap 'WINCH_DIRTY=1' WINCH

# Trim whitespace in-place via nameref without spawning subshells
trim_var() {
    local -n _ref="$1"
    _ref="${_ref//$'\r'/}"
    _ref="${_ref//$'\u00A0'/ }"
    _ref="${_ref#"${_ref%%[![:space:]]*}"}"
    _ref="${_ref%"${_ref##*[![:space:]]}"}"
}

# Expand leading tilde in file paths
expand_path() {
    local -n _path="$1"
    if [[ "$_path" == "~" ]]; then
        _path="$HOME"
    elif [[ "$_path" == "~/"* ]]; then
        _path="${HOME}/${_path:2}"
    fi
}

update_term_size() {
    local sz
    if sz="$(stty size </dev/tty 2>/dev/null)" && [[ -n "$sz" ]]; then
        TERM_ROWS="${sz% *}"
        TERM_COLS="${sz#* }"
    else
        TERM_ROWS="${LINES:-24}"
        TERM_COLS="${COLUMNS:-80}"
    fi
}

# Print a single line and clear to EOL
print_line() {
    printf "%b\e[K\n" "$1"
}

# Print the final bottom line without trailing newline to prevent terminal scroll
print_last_line() {
    printf "%b\e[K" "$1"
}

# Version & non-blocking update check
APP_ROOT="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BORDER_BRANCH=""
BORDER_VERSION=""
BORDER_COMMIT=""
BORDER_REMOTE=""
BORDER_UPDATE_BADGE=""
UPDATE_CACHE_FILE="${DATA_DIR}/.update-cache"
UPDATE_CHECK_TTL=21600 # 6 hours

load_version_info() {
    if [[ -f "${APP_ROOT}/.border-version" ]]; then
        local k v
        while IFS='=' read -r k v; do
            case "$k" in
                BORDER_BRANCH)  BORDER_BRANCH="$v" ;;
                BORDER_VERSION) BORDER_VERSION="$v" ;;
                BORDER_COMMIT)  BORDER_COMMIT="$v" ;;
                BORDER_REMOTE)  BORDER_REMOTE="$v" ;;
            esac
        done < "${APP_ROOT}/.border-version"
    elif command -v git >/dev/null 2>&1 && git -C "$APP_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        BORDER_BRANCH="$(git -C "$APP_ROOT" symbolic-ref --short -q HEAD 2>/dev/null || printf 'detached')"
        BORDER_COMMIT="$(git -C "$APP_ROOT" rev-parse --short=7 HEAD 2>/dev/null || true)"
        BORDER_VERSION="$(git -C "$APP_ROOT" describe --tags --exact-match HEAD 2>/dev/null \
            || git -C "$APP_ROOT" describe --tags --abbrev=7 HEAD 2>/dev/null \
            || printf '%s' "$BORDER_COMMIT")"
        BORDER_REMOTE="$(git -C "$APP_ROOT" remote get-url origin 2>/dev/null || true)"
    fi

    [[ -z "$BORDER_BRANCH" ]] && BORDER_BRANCH="local"
    [[ -z "$BORDER_VERSION" ]] && BORDER_VERSION="dev"
}

refresh_update_badge() {
    BORDER_UPDATE_BADGE=""
    [[ -r "$UPDATE_CACHE_FILE" ]] || return 0
    local badge=""
    IFS= read -r badge < "$UPDATE_CACHE_FILE" || true
    # Ignore stale badge if current local version already matches cached remote tag
    if [[ -n "$badge" && "$badge" != "↑ ${BORDER_VERSION}" ]]; then
        BORDER_UPDATE_BADGE="$badge"
    fi
}

check_updates_async() {
    [[ -n "$BORDER_REMOTE" ]] || return 0
    command -v git >/dev/null 2>&1 || return 0

    local now mtime=0
    printf -v now '%(%s)T' -1
    if [[ -f "$UPDATE_CACHE_FILE" ]]; then
        mtime="$(stat -c '%Y' "$UPDATE_CACHE_FILE" 2>/dev/null || printf '0')"
    fi

    refresh_update_badge
    (( now - mtime < UPDATE_CHECK_TTL )) && return 0

    # Touch cache immediately so concurrent/fast re-opens don't spawn duplicate checks
    : > "$UPDATE_CACHE_FILE" 2>/dev/null || UPDATE_CACHE_FILE="/tmp/.border-update-${UID}"
    : > "$UPDATE_CACHE_FILE" 2>/dev/null || return 0

    (
        local remote_head="" remote_short="" latest_tag="" new_badge=""
        if [[ -n "$BORDER_BRANCH" && "$BORDER_BRANCH" != "detached" && "$BORDER_BRANCH" != "unknown" ]]; then
            remote_head="$(GIT_TERMINAL_PROMPT=0 timeout 4 git ls-remote --heads "$BORDER_REMOTE" "refs/heads/${BORDER_BRANCH}" 2>/dev/null | awk 'NR==1{print $1}')"
            remote_short="${remote_head:0:7}"
        fi

        latest_tag="$(GIT_TERMINAL_PROMPT=0 timeout 4 git ls-remote --tags --refs "$BORDER_REMOTE" 2>/dev/null \
            | awk -F'refs/tags/' '{print $2}' | sort -V | tail -n 1)"

        if [[ -n "$latest_tag" && "$BORDER_VERSION" == v* && "$latest_tag" != "$BORDER_VERSION" ]]; then
            new_badge="↑ ${latest_tag}"
        elif [[ -n "$remote_short" && -n "$BORDER_COMMIT" && "$remote_short" != "$BORDER_COMMIT" ]]; then
            new_badge="↑ ${remote_short}"
        fi

        printf '%s\n' "$new_badge" > "${UPDATE_CACHE_FILE}.tmp.$$" 2>/dev/null \
            && mv -f -- "${UPDATE_CACHE_FILE}.tmp.$$" "$UPDATE_CACHE_FILE" 2>/dev/null
    ) >/dev/null 2>&1 &
    disown 2>/dev/null || true
}

load_version_info
check_updates_async
