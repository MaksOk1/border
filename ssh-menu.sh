#!/usr/bin/env bash

# Default SSH key and path to the entries file
DEFAULT_KEY="/home/hopper/.ssh/id_ed25519"
DATA_DIR="/var/ssh-menu"
DATA_FILE="${DATA_DIR}/hosts.csv"

# (1) Directory check and auto-creation of hosts.csv
init_data_file() {
    if [[ ! -d "$DATA_DIR" ]]; then
        if ! mkdir -p "$DATA_DIR" 2>/dev/null; then
            echo "Error: directory ${DATA_DIR} does not exist and there are no permissions to create it."
            echo "Run once:"
            echo "  sudo mkdir -p ${DATA_DIR} && sudo chown \$USER:\$USER ${DATA_DIR}"
            exit 1
        fi
    fi

    if [[ ! -w "$DATA_DIR" ]]; then
        echo "Error: no write permissions for ${DATA_DIR}."
        echo "Run: sudo chown \$USER:\$USER ${DATA_DIR}"
        exit 1
    fi

    if [[ ! -f "$DATA_FILE" ]]; then
        cat > "$DATA_FILE" <<'EOF'
# site,name,target,key(optional)
EOF
    elif [[ ! -w "$DATA_FILE" ]]; then
        echo "Error: no write permissions for ${DATA_FILE}."
        echo "Run: sudo chown \$USER:\$USER ${DATA_FILE}"
        exit 1
    fi
}
# (/1)

cleanup() {
    tput cnorm
}
trap 'cleanup; echo; exit 0' INT TERM

trim() {
    local s="$1"
    s="${s//$'\r'/}"
    s="${s//$'\u00A0'/ }"
    s="${s#"${s%%[![:space:]]*}"}"
    s="${s%"${s##*[![:space:]]}"}"
    printf '%s' "$s"
}

# (2) Copying public SSH key to remote host
copy_ssh_key() {
    local key_path="$1"
    local target="$2"
    local pub_key="$key_path"

    if [[ "$key_path" != *.pub && -f "${key_path}.pub" ]]; then
        pub_key="${key_path}.pub"
    fi

    if [[ ! -f "$pub_key" ]]; then
        echo "Error: public key not found (${pub_key})."
        read -rp "Press Enter to continue..." _
        return 1
    fi

    echo
    echo "Copying key ${pub_key} -> ${target}..."
    if ssh-copy-id -i "$pub_key" "$target"; then
        echo "Key successfully added to ${target}."
        sleep 1
        return 0
    else
        echo "ssh-copy-id error (check password, host reachability, or PasswordAuthentication)."
        read -rp "Press Enter to continue..." _
        return 1
    fi
}
# (/2)

# (3) Reading unique Sites and host count
load_sites() {
    sites=()
    site_counts=()
    local line site name target key idx found

    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line//$'\r'/}"
        [[ -z "$(trim "$line")" || "$line" =~ ^[[:space:]]*# ]] && continue

        IFS=',' read -r site name target key <<< "$line"
        site="$(trim "$site")"
        name="$(trim "$name")"
        target="$(trim "$target")"

        [[ -z "$site" ]] && continue

        found=-1
        for ((idx = 0; idx < ${#sites[@]}; idx++)); do
            if [[ "${sites[$idx]}" == "$site" ]]; then
                found=$idx
                break
            fi
        done

        if (( found == -1 )); then
            sites+=("$site")
            if [[ -n "$name" && -n "$target" ]]; then
                site_counts+=(1)
            else
                site_counts+=(0)
            fi
        else
            if [[ -n "$name" && -n "$target" ]]; then
                ((site_counts[found]++))
            fi
        fi
    done < "$DATA_FILE"
}
# (/3)

# (4) Reading entries for the selected Site
load_entries_for_site() {
    local target_site="$1"
    entry_names=()
    entry_targets=()
    entry_keys=()
    local line site name target key

    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line//$'\r'/}"
        [[ -z "$(trim "$line")" || "$line" =~ ^[[:space:]]*# ]] && continue

        IFS=',' read -r site name target key <<< "$line"
        site="$(trim "$site")"
        name="$(trim "$name")"
        target="$(trim "$target")"
        key="$(trim "$key")"

        if [[ "$site" == "$target_site" && -n "$name" && -n "$target" ]]; then
            entry_names+=("$name")
            entry_targets+=("$target")
            entry_keys+=("${key:-$DEFAULT_KEY}")
        fi
    done < "$DATA_FILE"
}
# (/4)

# (5) Interactive Site selector for a new or existing entry
choose_site_prompt() {
    local default_site="$1"
    load_sites

    echo -e "\033[1mSelect Site for the record:\033[0m" >&2
    local i
    for ((i = 0; i < ${#sites[@]}; i++)); do
        if [[ "${sites[$i]}" == "$default_site" ]]; then
            printf "  %d) %s \e[2m(current)\e[0m\n" "$((i + 1))" "${sites[$i]}" >&2
        else
            printf "  %d) %s\n" "$((i + 1))" "${sites[$i]}" >&2
        fi
    done
    printf "  n) + Create new Site\n" >&2

    local choice new_site
    while true; do
        read -rp "Choice [Enter = ${default_site}]: " choice
        choice="$(trim "$choice")"

        if [[ -z "$choice" ]]; then
            printf '%s' "$default_site"
            return 0
        elif [[ "$choice" == "n" || "$choice" == "N" ]]; then
            read -rp "New Site name: " new_site
            new_site="$(trim "${new_site//,/}")"
            if [[ -n "$new_site" ]]; then
                printf '%s' "$new_site"
                return 0
            fi
            echo "Name cannot be empty." >&2
        elif [[ "$choice" =~ ^[0-9]+$ ]] && (( choice >= 1 && choice <= ${#sites[@]} )); then
            printf '%s' "${sites[$((choice - 1))]}"
            return 0
        else
            echo "Invalid choice. Enter a number, 'n', or press Enter." >&2
        fi
    done
}
# (/5)

# (6) Adding a new Site
add_new_site() {
    tput cnorm
    echo
    read -rp "New Site name (e.g., Outer, Office): " new_site
    new_site="$(trim "${new_site//,/}")"

    if [[ -z "$new_site" ]]; then
        echo "Canceled: empty name."
        sleep 1
        return 1
    fi

    load_sites
    local s
    for s in "${sites[@]}"; do
        if [[ "$s" == "$new_site" ]]; then
            CREATED_SITE="$new_site"
            return 0
        fi
    done

    printf '%s,,,\n' "$new_site" >> "$DATA_FILE"
    CREATED_SITE="$new_site"
    echo "Added Site: $new_site"
    sleep 0.6
    return 0
}
# (/6)

# (7) Adding a new record + automatic ssh-copy-id
add_new_entry() {
    local current_site="$1"
    tput cnorm
    echo

    local target_site
    target_site="$(choose_site_prompt "$current_site")"

    read -rp "Server name (e.g., VPS Frankfurt): " new_name
    new_name="$(trim "${new_name//,/}")"

    read -rp "SSH target (user@ip or hostname): " new_target
    new_target="$(trim "${new_target//,/}")"

    read -rp "Path to key [Enter = ${DEFAULT_KEY}]: " new_key
    new_key="$(trim "${new_key//,/}")"

    if [[ -z "$new_name" || -z "$new_target" ]]; then
        echo "Error: name and SSH target are required."
        sleep 1.2
        return 1
    fi

    printf '%s,%s,%s,%s\n' "$target_site" "$new_name" "$new_target" "$new_key" >> "$DATA_FILE"
    echo "Record '$new_name' saved in Site '$target_site'."

    local effective_key="${new_key:-$DEFAULT_KEY}"
    local do_copy
    read -rp "Copy SSH key via ssh-copy-id now? [Y/n]: " do_copy
    do_copy="$(trim "$do_copy")"

    if [[ -z "$do_copy" || "$do_copy" =~ ^[YyТт]$ ]]; then # Easter Egg for Ukraine
        copy_ssh_key "$effective_key" "$new_target"
    fi

    return 0
}
# (/7)

# (8) Changing Site for the selected entry
move_entry_site() {
    local current_site="$1"
    local target_name="$2"
    local target_addr="$3"

    tput cnorm
    echo
    echo -e "Changing Site for: \033[1m${target_name}\033[0m (${target_addr})"
    local new_site
    new_site="$(choose_site_prompt "$current_site")"

    [[ "$new_site" == "$current_site" ]] && return 0

    local tmp_file="${DATA_FILE}.tmp.$$"
    local moved=0
    local line site name target key

    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line//$'\r'/}"
        if [[ -z "$(trim "$line")" || "$line" =~ ^[[:space:]]*# ]]; then
            printf '%s\n' "$line" >> "$tmp_file"
            continue
        fi

        IFS=',' read -r site name target key <<< "$line"
        if (( moved == 0 )) && [[ "$(trim "$site")" == "$current_site" && "$(trim "$name")" == "$target_name" && "$(trim "$target")" == "$target_addr" ]]; then
            printf '%s,%s,%s,%s\n' "$new_site" "$(trim "$name")" "$(trim "$target")" "$(trim "$key")" >> "$tmp_file"
            moved=1
        else
            printf '%s\n' "$line" >> "$tmp_file"
        fi
    done < "$DATA_FILE"

    mv "$tmp_file" "$DATA_FILE"
    echo "Moved to Site '$new_site'."
    sleep 0.7
}
# (/8)

# (9) Universal interactive menu renderer
run_menu() {
    local header="$1"
    local allow_back="$2"
    local allow_entry_actions="$3"
    local num_options=${#menu_labels[@]}
    local selected=0
    local i num key seq choice

    clear
    echo -e "\033[1m${header}\033[0m"
    echo
    tput civis

    while true; do
        for ((i = 0; i < num_options; i++)); do
            num=$((i + 1))
            if (( i == selected )); then
                printf " \e[1;32m> %2d) %-22s\e[0m \e[2m%s\e[0m\n" \
                    "$num" "${menu_labels[$i]}" "${menu_hints[$i]}"
            else
                printf "   %2d) %-22s \e[2m%s\e[0m\n" \
                    "$num" "${menu_labels[$i]}" "${menu_hints[$i]}"
            fi
        done

        read -rsn1 key

        if [[ $key == $'\x1b' ]]; then
            read -rsn2 -t 0.05 seq
            if [[ -z "$seq" && "$allow_back" == "1" ]]; then
                tput cnorm
                MENU_RESULT="BACK"
                return 0
            fi
            case "$seq" in
                '[A')
                    ((selected--))
                    (( selected < 0 )) && selected=$((num_options - 1))
                    ;;
                '[B')
                    ((selected++))
                    (( selected >= num_options )) && selected=0
                    ;;
                '[D')
                    if [[ "$allow_back" == "1" ]]; then
                        tput cnorm
                        MENU_RESULT="BACK"
                        return 0
                    fi
                    ;;
            esac

        elif [[ $key =~ ^[1-9]$ ]]; then
            choice=$((key - 1))
            if (( choice < num_options )); then
                tput cnorm
                echo
                MENU_RESULT="SELECT:${choice}"
                return 0
            fi

        elif [[ ( $key == "m" || $key == "M" ) && "$allow_entry_actions" == "1" ]]; then
            tput cnorm
            MENU_RESULT="MOVE:${selected}"
            return 0

        elif [[ ( $key == "c" || $key == "C" ) && "$allow_entry_actions" == "1" ]]; then
            tput cnorm
            MENU_RESULT="COPY:${selected}"
            return 0

        elif [[ -z $key ]]; then
            tput cnorm
            echo
            MENU_RESULT="SELECT:${selected}"
            return 0
        fi

        tput cuu "$num_options"
    done
}
# (/9)

# (10) Server selection menu within a Site
site_entries_loop() {
    local current_site="$1"

    while true; do
        load_entries_for_site "$current_site"
        local num_entries=${#entry_names[@]}

        menu_labels=()
        menu_hints=()
        local menu_actions=()
        local i

        for ((i = 0; i < num_entries; i++)); do
            menu_labels+=("${entry_names[$i]}")
            menu_hints+=("${entry_targets[$i]}")
            menu_actions+=("CONNECT:${i}")
        done

        menu_labels+=("+ Add new entry")
        menu_hints+=("add server")
        menu_actions+=("ADD_ENTRY")

        menu_labels+=("Custom")
        menu_hints+=("manual input")
        menu_actions+=("CUSTOM")

        menu_labels+=("← Back to Sites")
        menu_hints+=("Esc / ←")
        menu_actions+=("BACK")

        menu_labels+=("Exit")
        menu_hints+=("")
        menu_actions+=("EXIT")

        run_menu "Site: ${current_site} — Select server (m = change Site, c = ssh-copy-id):" 1 1

        if [[ "$MENU_RESULT" == "BACK" ]]; then
            return 0
        elif [[ "$MENU_RESULT" == MOVE:* ]]; then
            local idx="${MENU_RESULT#MOVE:}"
            if (( idx < num_entries )); then
                move_entry_site "$current_site" "${entry_names[$idx]}" "${entry_targets[$idx]}"
            fi
            continue
        elif [[ "$MENU_RESULT" == COPY:* ]]; then
            local idx="${MENU_RESULT#COPY:}"
            if (( idx < num_entries )); then
                copy_ssh_key "${entry_keys[$idx]}" "${entry_targets[$idx]}"
            fi
            continue
        fi

        local idx="${MENU_RESULT#SELECT:}"
        local act="${menu_actions[$idx]}"

        case "$act" in
            CONNECT:*)
                local e_idx="${act#CONNECT:}"
                exec ssh -i "${entry_keys[$e_idx]}" "${entry_targets[$e_idx]}"
                ;;
            ADD_ENTRY)
                add_new_entry "$current_site"
                ;;
            CUSTOM)
                read -rp "Enter username: " custom_user
                read -rp "Enter IP/Hostname: " custom_ip
                if [[ -n "$custom_user" && -n "$custom_ip" ]]; then
                    exec ssh -i "$DEFAULT_KEY" "${custom_user}@${custom_ip}"
                else
                    echo "Error: invalid input."
                    sleep 1
                fi
                ;;
            BACK)
                return 0
                ;;
            EXIT)
                echo "Exiting..."
                exit 0
                ;;
        esac
    done
}
# (/10)

# (11) Main loop: Site selection
init_data_file

while true; do
    load_sites
    num_sites=${#sites[@]}

    menu_labels=()
    menu_hints=()
    menu_actions=()

    for ((i = 0; i < num_sites; i++)); do
        menu_labels+=("${sites[$i]}")
        menu_hints+=("(${site_counts[$i]} хостів)")
        menu_actions+=("SITE:${sites[$i]}")
    done

    menu_labels+=("+ Add new site")
    menu_hints+=("new location")
    menu_actions+=("ADD_SITE")

    menu_labels+=("Exit")
    menu_hints+=("")
    menu_actions+=("EXIT")

    run_menu "Select Site (Arrows/Numbers + Enter):" 0 0

    idx="${MENU_RESULT#SELECT:}"
    act="${menu_actions[$idx]}"

    case "$act" in
        SITE:*)
            chosen_site="${act#SITE:}"
            site_entries_loop "$chosen_site"
            ;;
        ADD_SITE)
            if add_new_site; then
                site_entries_loop "$CREATED_SITE"
            fi
            ;;
        EXIT)
            echo "Exiting..."
            exit 0
            ;;
    esac
done
# (/11)
