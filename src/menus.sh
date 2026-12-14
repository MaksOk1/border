#!/usr/bin/env bash

# Launch SSH session cleanly with optional identity file
_exec_ssh() {
    local key_path="$1"
    local target="$2"
    expand_path key_path

    cleanup
    clear
    if [[ -n "$key_path" && -f "$key_path" ]]; then
        exec ssh -i "$key_path" "$target"
    else
        exec ssh "$target"
    fi
}

# Menu for entries inside a specific Site (e.g., ssh.domain.com)
site_entries_loop() {
    local current_site="$1"
    local cursor=0

    while true; do
        load_entries_for_site "$current_site"

        run_menu "Site: ${current_site}" "entries" 1 "$cursor"
        cursor="${MENU_CURSOR:-0}"

        case "$MENU_RESULT" in
            BACK)
                return 0
                ;;
            SELECT:*|FAV_CONNECT:*)
                local e_idx="${MENU_RESULT#*:}"
                _exec_ssh "${entry_keys[$e_idx]}" "${entry_targets[$e_idx]}"
                ;;
            ACT_FAV:*)
                local e_idx="${MENU_RESULT#ACT_FAV:}"
                toggle_entry_favorite "$current_site" "${entry_names[$e_idx]}" "${entry_targets[$e_idx]}"
                ;;
            ACT_EDIT:*)
                local e_idx="${MENU_RESULT#ACT_EDIT:}"
                action_edit_entry "$current_site" "${entry_names[$e_idx]}" "${entry_targets[$e_idx]}" "${entry_keys[$e_idx]}"
                ;;
            ACT_REMOVE:*)
                local e_idx="${MENU_RESULT#ACT_REMOVE:}"
                action_remove_entry "$current_site" "${entry_names[$e_idx]}" "${entry_targets[$e_idx]}"
                ;;
            ACT_ADD)
                action_add_entry "$current_site"
                ;;
            ACT_MOVE:*)
                local e_idx="${MENU_RESULT#ACT_MOVE:}"
                action_move_entry "$current_site" "${entry_names[$e_idx]}" "${entry_targets[$e_idx]}"
                ;;
            ACT_COPY:*)
                local e_idx="${MENU_RESULT#ACT_COPY:}"
                action_copy_ssh_key "${entry_keys[$e_idx]}" "${entry_targets[$e_idx]}"
                ;;
            ACT_CUSTOM)
                action_custom_ssh
                ;;
        esac
    done
}

# Top-level Sites menu reusing the exact same UI engine
sites_menu_loop() {
    local cursor=0

    while true; do
        load_sites

        run_menu "SSH Menu — Select Site" "sites" 1 "$cursor"
        cursor="${MENU_CURSOR:-0}"

        case "$MENU_RESULT" in
            BACK)
                cleanup
                clear
                exit 0
                ;;
            SELECT:*)
                local s_idx="${MENU_RESULT#SELECT:}"
                site_entries_loop "${sites[$s_idx]}"
                ;;
            ACT_EDIT:*)
                local s_idx="${MENU_RESULT#ACT_EDIT:}"
                action_rename_site "${sites[$s_idx]}"
                ;;
            ACT_REMOVE:*)
                local s_idx="${MENU_RESULT#ACT_REMOVE:}"
                action_remove_site "${sites[$s_idx]}"
                ;;
            ACT_ADD)
                if action_add_site; then
                    site_entries_loop "$CREATED_SITE"
                fi
                ;;
            ACT_CUSTOM)
                action_custom_ssh
                ;;
        esac
    done
}
