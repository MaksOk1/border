#!/usr/bin/env bash

action_copy_ssh_key() {
    local key_path="$1"
    local target="$2"
    expand_path key_path
    local pub_key="$key_path"

    clear
    tput cnorm

    if [[ "$key_path" != *.pub && -f "${key_path}.pub" ]]; then
        pub_key="${key_path}.pub"
    fi

    if [[ ! -f "$pub_key" ]]; then
        echo "Error: public key not found (${pub_key})."
        read -rp "Press Enter to continue..." _
        STATUS_MSG="Public key not found: ${pub_key}"
        return 1
    fi

    echo "Copying key ${pub_key} -> ${target}..."
    if ssh-copy-id -i "$pub_key" "$target"; then
        STATUS_MSG="SSH key copied to ${target}."
        sleep 0.8
        return 0
    else
        echo "ssh-copy-id failed (check password, reachability, or PasswordAuthentication)."
        read -rp "Press Enter to continue..." _
        STATUS_MSG="ssh-copy-id failed for ${target}."
        return 1
    fi
}

action_add_site() {
    clear
    print_line "${C_BOLD}Add New Site${C_RESET}"
    print_line ""

    if ! prompt_input 2 "New Site name (e.g., ssh.domain.com, Office): " "Enter site group name or press Esc to go back"; then
        STATUS_MSG="Add site canceled."
        return 1
    fi

    local new_site="${INPUT_VALUE//,/}"
    trim_var new_site

    if [[ -z "$new_site" ]]; then
        STATUS_MSG="Canceled: empty site name."
        return 1
    fi

    add_site_record "$new_site"
    CREATED_SITE="$new_site"
    STATUS_MSG="Site '${new_site}' ready."
    return 0
}

action_rename_site() {
    local old_site="$1"
    clear
    print_line "${C_BOLD}Rename Site: ${old_site}${C_RESET}"
    print_line ""

    if ! prompt_input 2 "New name [${old_site}]: " "Leave empty to keep '${old_site}' or press Esc to go back"; then
        STATUS_MSG="Rename canceled."
        return 1
    fi

    local new_site="${INPUT_VALUE//,/}"
    trim_var new_site

    if [[ -z "$new_site" || "$new_site" == "$old_site" ]]; then
        STATUS_MSG="Rename canceled."
        return 1
    fi

    rename_site_record "$old_site" "$new_site"
    STATUS_MSG="Renamed '${old_site}' -> '${new_site}'."
    return 0
}

action_remove_site() {
    local target_site="$1"
    if prompt_bottom_confirm "Delete site '${target_site}' and ALL its entries?"; then
        delete_site_record "$target_site"
        STATUS_MSG="Deleted site '${target_site}'."
        return 0
    fi
    STATUS_MSG="Deletion canceled."
    return 1
}

action_add_entry() {
    local current_site="$1"
    clear
    print_line "${C_BOLD}Add New Host in Site: ${current_site}${C_RESET}"
    print_line ""

    if ! prompt_input 2 "Server name (e.g., VPS Frankfurt): " "Enter display name for this host"; then
        STATUS_MSG="Add host canceled."
        return 1
    fi
    local new_name="${INPUT_VALUE//,/}"
    trim_var new_name

    if ! prompt_input 3 "SSH target (user@ip or hostname): " "Enter user@host or SSH config alias"; then
        STATUS_MSG="Add host canceled."
        return 1
    fi
    local new_target="${INPUT_VALUE//,/}"
    trim_var new_target

    if ! prompt_input 4 "Path to key [Enter = ${DEFAULT_KEY}]: " "Leave empty to use default key"; then
        STATUS_MSG="Add host canceled."
        return 1
    fi
    local new_key="${INPUT_VALUE//,/}"
    trim_var new_key
    expand_path new_key

    if [[ -z "$new_name" || -z "$new_target" ]]; then
        STATUS_MSG="Error: server name and SSH target are required."
        return 1
    fi

    local stored_key="$new_key"
    [[ "$stored_key" == "$DEFAULT_KEY" ]] && stored_key=""

    add_entry_record "$current_site" "$new_name" "$new_target" "$stored_key"
    STATUS_MSG="Added '${new_name}' to '${current_site}'."

    local effective_key="${stored_key:-$DEFAULT_KEY}"
    if prompt_input 5 "Copy SSH key via ssh-copy-id now? [Y/n]: " "Press Enter/Y to copy key or N/Esc to skip"; then
        local do_copy="$INPUT_VALUE"
        trim_var do_copy
        if [[ -z "$do_copy" || "$do_copy" =~ ^[YyТт]$ ]]; then
            action_copy_ssh_key "$effective_key" "$new_target"
        fi
    fi
    return 0
}

action_edit_entry() {
    local current_site="$1"
    local old_name="$2"
    local old_target="$3"
    local old_key="$4"

    clear
    print_line "${C_BOLD}Edit Entry in ${current_site}${C_RESET} ${C_DIM}(press Enter to keep current value)${C_RESET}"
    print_line ""

    if ! prompt_input 2 "Server name [${old_name}]: " "Leave empty to keep '${old_name}'"; then
        STATUS_MSG="Edit canceled."
        return 1
    fi
    local new_name="${INPUT_VALUE//,/}"
    trim_var new_name
    [[ -z "$new_name" ]] && new_name="$old_name"

    if ! prompt_input 3 "SSH target [${old_target}]: " "Leave empty to keep '${old_target}'"; then
        STATUS_MSG="Edit canceled."
        return 1
    fi
    local new_target="${INPUT_VALUE//,/}"
    trim_var new_target
    [[ -z "$new_target" ]] && new_target="$old_target"

    if ! prompt_input 4 "Key path [${old_key}]: " "Leave empty to keep '${old_key}'"; then
        STATUS_MSG="Edit canceled."
        return 1
    fi
    local new_key="${INPUT_VALUE//,/}"
    trim_var new_key
    [[ -z "$new_key" ]] && new_key="$old_key"
    expand_path new_key

    local stored_key="$new_key"
    [[ "$stored_key" == "$DEFAULT_KEY" ]] && stored_key=""

    update_entry_record "$current_site" "$old_name" "$old_target" "$new_name" "$new_target" "$stored_key"
    STATUS_MSG="Updated '${new_name}'."
}

action_remove_entry() {
    local current_site="$1"
    local target_name="$2"
    local target_addr="$3"

    if prompt_bottom_confirm "Remove '${target_name}' (${target_addr})?"; then
        delete_entry_record "$current_site" "$target_name" "$target_addr"
        STATUS_MSG="Removed '${target_name}'."
        return 0
    fi
    STATUS_MSG="Removal canceled."
    return 1
}

action_move_entry() {
    local current_site="$1"
    local target_name="$2"
    local target_addr="$3"

    while true; do
        load_sites
        run_menu "Move '${target_name}' (${target_addr}) -> Select destination Site:" "picker" 1 0

        if [[ "$MENU_RESULT" == "BACK" ]]; then
            STATUS_MSG="Move canceled."
            return 1
        elif [[ "$MENU_RESULT" == "ACT_ADD" ]]; then
            if action_add_site; then
                move_entry_record "$current_site" "$target_name" "$target_addr" "$CREATED_SITE"
                STATUS_MSG="Moved '${target_name}' -> '${CREATED_SITE}'."
                return 0
            fi
        elif [[ "$MENU_RESULT" == SELECT:* ]]; then
            local s_idx="${MENU_RESULT#SELECT:}"
            local dest_site="${sites[$s_idx]}"
            if [[ "$dest_site" == "$current_site" ]]; then
                STATUS_MSG="Already in site '${current_site}'."
                return 0
            fi
            move_entry_record "$current_site" "$target_name" "$target_addr" "$dest_site"
            STATUS_MSG="Moved '${target_name}' -> '${dest_site}'."
            return 0
        fi
    done
}

action_custom_ssh() {
    clear
    print_line "${C_BOLD}Custom SSH Connection${C_RESET}"
    print_line ""

    if ! prompt_input 2 "Username: " "Enter remote SSH username"; then
        STATUS_MSG="Custom SSH canceled."
        return 1
    fi
    local custom_user="$INPUT_VALUE"
    trim_var custom_user

    if ! prompt_input 3 "IP / Hostname: " "Enter IP address or domain name"; then
        STATUS_MSG="Custom SSH canceled."
        return 1
    fi
    local custom_ip="$INPUT_VALUE"
    trim_var custom_ip

    if [[ -n "$custom_user" && -n "$custom_ip" ]]; then
        _exec_ssh "$DEFAULT_KEY" "${custom_user}@${custom_ip}"
    else
        STATUS_MSG="Canceled: invalid username or host."
    fi
}
