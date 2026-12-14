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
