#!/usr/bin/env bash

# Resolve real script directory even when invoked via symlink
SOURCE="${BASH_SOURCE[0]}"
while [[ -L "$SOURCE" ]]; do
    DIR="$(cd -P "$(dirname "$SOURCE")" && pwd)"
    SOURCE="$(readlink "$SOURCE")"
    [[ "$SOURCE" != /* ]] && SOURCE="$DIR/$SOURCE"
done
SCRIPT_DIR="$(cd -P "$(dirname "$SOURCE")" && pwd)"

# Load modules
source "${SCRIPT_DIR}/src/config.sh"
source "${SCRIPT_DIR}/src/storage.sh"
source "${SCRIPT_DIR}/src/ui.sh"
source "${SCRIPT_DIR}/src/actions.sh"
source "${SCRIPT_DIR}/src/menus.sh"

# Initialize storage and start main loop
init_data_file
sites_menu_loop
