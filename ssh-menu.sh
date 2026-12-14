#!/usr/bin/env bash

# Стандартний ключ SSH та шлях до файлу із записами
DEFAULT_KEY="/home/hopper/.ssh/id_ed25519"
DATA_DIR="/var/ssh-menu"
DATA_FILE="${DATA_DIR}/hosts.csv"

# --- Перевірка директорії та автостворення hosts.csv ---
init_data_file() {
    if [[ ! -d "$DATA_DIR" ]]; then
        if ! mkdir -p "$DATA_DIR" 2>/dev/null; then
            echo "Помилка: директорія ${DATA_DIR} не існує і немає прав на її створення."
            echo "Виконайте один раз:"
            echo "  sudo mkdir -p ${DATA_DIR} && sudo chown \$USER:\$USER ${DATA_DIR}"
            exit 1
        fi
    fi

    if [[ ! -w "$DATA_DIR" ]]; then
        echo "Помилка: немає прав на запис у ${DATA_DIR}."
        echo "Виконайте: sudo chown \$USER:\$USER ${DATA_DIR}"
        exit 1
    fi

    if [[ ! -f "$DATA_FILE" ]]; then
        cat > "$DATA_FILE" <<'EOF'
# site,name,target,key(optional)
EOF
    elif [[ ! -w "$DATA_FILE" ]]; then
        echo "Помилка: немає прав на запис у ${DATA_FILE}."
        echo "Виконайте: sudo chown \$USER:\$USER ${DATA_FILE}"
        exit 1
    fi
}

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

# --- Копіювання публічного SSH-ключа на віддалений хост ---
copy_ssh_key() {
    local key_path="$1"
    local target="$2"
    local pub_key="$key_path"

    if [[ "$key_path" != *.pub && -f "${key_path}.pub" ]]; then
        pub_key="${key_path}.pub"
    fi

    if [[ ! -f "$pub_key" ]]; then
        echo "Помилка: публічний ключ не знайдено (${pub_key})."
        read -rp "Натисніть Enter, щоб продовжити..." _
        return 1
    fi

    echo
    echo "Копіювання ключа ${pub_key} -> ${target}..."
    if ssh-copy-id -i "$pub_key" "$target"; then
        echo "Ключ успішно додано на ${target}."
        sleep 1
        return 0
    else
        echo "Помилка ssh-copy-id (перевірте пароль, доступність хоста або PasswordAuthentication)."
        read -rp "Натисніть Enter, щоб продовжити..." _
        return 1
    fi
}

# --- Зчитування унікальних Sites та кількості хостів ---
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

# --- Зчитування записів для вибраного Site ---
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

# --- Інтерактивний селектор Site для нового або існуючого запису ---
choose_site_prompt() {
    local default_site="$1"
    load_sites

    echo -e "\033[1mОберіть Site для запису:\033[0m" >&2
    local i
    for ((i = 0; i < ${#sites[@]}; i++)); do
        if [[ "${sites[$i]}" == "$default_site" ]]; then
            printf "  %d) %s \e[2m(поточний)\e[0m\n" "$((i + 1))" "${sites[$i]}" >&2
        else
            printf "  %d) %s\n" "$((i + 1))" "${sites[$i]}" >&2
        fi
    done
    printf "  n) + Створити новий Site\n" >&2

    local choice new_site
    while true; do
        read -rp "Вибір [Enter = ${default_site}]: " choice
        choice="$(trim "$choice")"

        if [[ -z "$choice" ]]; then
            printf '%s' "$default_site"
            return 0
        elif [[ "$choice" == "n" || "$choice" == "N" ]]; then
            read -rp "Назва нового Site: " new_site
            new_site="$(trim "${new_site//,/}")"
            if [[ -n "$new_site" ]]; then
                printf '%s' "$new_site"
                return 0
            fi
            echo "Назва не може бути порожньою." >&2
        elif [[ "$choice" =~ ^[0-9]+$ ]] && (( choice >= 1 && choice <= ${#sites[@]} )); then
            printf '%s' "${sites[$((choice - 1))]}"
            return 0
        else
            echo "Невірний вибір. Введіть номер, 'n' або натисніть Enter." >&2
        fi
    done
}

# --- Додавання нового Site ---
add_new_site() {
    tput cnorm
    echo
    read -rp "Назва нового Site (напр. Outer, Office): " new_site
    new_site="$(trim "${new_site//,/}")"

    if [[ -z "$new_site" ]]; then
        echo "Скасовано: порожня назва."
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
    echo "Додано Site: $new_site"
    sleep 0.6
    return 0
}

# --- Додавання нового запису + автоматичний ssh-copy-id ---
add_new_entry() {
    local current_site="$1"
    tput cnorm
    echo

    local target_site
    target_site="$(choose_site_prompt "$current_site")"

    read -rp "Назва сервера (напр. VPS Frankfurt): " new_name
    new_name="$(trim "${new_name//,/}")"

    read -rp "SSH target (user@ip або hostname): " new_target
    new_target="$(trim "${new_target//,/}")"

    read -rp "Шлях до ключа [Enter = ${DEFAULT_KEY}]: " new_key
    new_key="$(trim "${new_key//,/}")"

    if [[ -z "$new_name" || -z "$new_target" ]]; then
        echo "Помилка: назва та SSH target обов'язкові."
        sleep 1.2
        return 1
    fi

    printf '%s,%s,%s,%s\n' "$target_site" "$new_name" "$new_target" "$new_key" >> "$DATA_FILE"
    echo "Запис '$new_name' збережено у Site '$target_site'."

    local effective_key="${new_key:-$DEFAULT_KEY}"
    local do_copy
    read -rp "Скопіювати SSH-ключ через ssh-copy-id зараз? [Y/n]: " do_copy
    do_copy="$(trim "$do_copy")"

    if [[ -z "$do_copy" || "$do_copy" =~ ^[YyТт]$ ]]; then
        copy_ssh_key "$effective_key" "$new_target"
    fi

    return 0
}

# --- Зміна Site для вибраного запису ---
move_entry_site() {
    local current_site="$1"
    local target_name="$2"
    local target_addr="$3"

    tput cnorm
    echo
    echo -e "Зміна Site для: \033[1m${target_name}\033[0m (${target_addr})"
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
    echo "Перенесено до Site '$new_site'."
    sleep 0.7
}

# --- Універсальний рендер інтерактивного меню ---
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

# --- Меню вибору сервера всередині Site ---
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
        menu_hints+=("додати сервер")
        menu_actions+=("ADD_ENTRY")

        menu_labels+=("Custom")
        menu_hints+=("ручне введення")
        menu_actions+=("CUSTOM")

        menu_labels+=("← Back to Sites")
        menu_hints+=("Esc / ←")
        menu_actions+=("BACK")

        menu_labels+=("Exit")
        menu_hints+=("")
        menu_actions+=("EXIT")

        run_menu "Site: ${current_site} — Оберіть сервер (m = змінити Site, c = ssh-copy-id):" 1 1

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
                read -rp "Введіть username: " custom_user
                read -rp "Введіть IP/Hostname: " custom_ip
                if [[ -n "$custom_user" && -n "$custom_ip" ]]; then
                    exec ssh -i "$DEFAULT_KEY" "${custom_user}@${custom_ip}"
                else
                    echo "Помилка: некоректні дані."
                    sleep 1
                fi
                ;;
            BACK)
                return 0
                ;;
            EXIT)
                echo "Вихід..."
                exit 0
                ;;
        esac
    done
}

# --- Головний цикл: вибір Site ---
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
    menu_hints+=("нова локація")
    menu_actions+=("ADD_SITE")

    menu_labels+=("Exit")
    menu_hints+=("")
    menu_actions+=("EXIT")

    run_menu "Оберіть Site (Стрілки/Цифри + Enter):" 0 0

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
            echo "Вихід..."
            exit 0
            ;;
    esac
done
