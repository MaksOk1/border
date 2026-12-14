#!/usr/bin/env bash

# Default SSH key and storage paths
DEFAULT_KEY="/home/hopper/.ssh/id_ed25519"
DATA_DIR="/var/ssh-menu"
DATA_FILE="${DATA_DIR}/hosts.csv"
MAX_FAVORITES=9

# Transient status line shown in the bottom info bar
STATUS_MSG=""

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
    tput cnorm 2>/dev/null || true
}
trap 'cleanup' EXIT
trap 'cleanup; echo; exit 0' INT TERM

trim() {
    local s="$1"
    s="${s//$'\r'/}"
    s="${s//$'\u00A0'/ }"
    s="${s#"${s%%[![:space:]]*}"}"
    s="${s%"${s##*[![:space:]]}"}"
    printf '%s' "$s"
}

get_term_rows() {
    local rows
    rows="$(tput lines 2>/dev/null)"
    printf '%s' "${rows:-24}"
}

get_term_cols() {
    local cols
    cols="$(tput cols 2>/dev/null)"
    printf '%s' "${cols:-80}"
}

# Print a single line truncated safely to terminal width and clear to EOL
print_line() {
    local text="$1"
    local cols
    cols="$(get_term_cols)"
    printf "%b\e[K\n" "$text"
}
