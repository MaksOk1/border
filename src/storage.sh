#!/usr/bin/env bash

# CSV format: site,name,target,key(optional),favorite(0|1)
init_data_file() {
    if [[ ! -d "$DATA_DIR" ]]; then
        if ! mkdir -p "$DATA_DIR" 2>/dev/null; then
            echo "Error: directory ${DATA_DIR} does not exist and cannot be created."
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
# site,name,target,key(optional),favorite(0|1)
EOF
    elif [[ ! -w "$DATA_FILE" ]]; then
        echo "Error: no write permissions for ${DATA_FILE}."
        echo "Run: sudo chown \$USER:\$USER ${DATA_FILE}"
        exit 1
    fi
}

# Load unique sites sorted alphabetically with host & favorite counts
load_sites() {
    sites=()
    site_counts=()
    site_fav_counts=()

    local line site name target key fav idx found
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line//$'\r'/}"
        [[ -z "$(trim "$line")" || "$line" =~ ^[[:space:]]*# ]] && continue

        IFS=',' read -r site name target key fav <<< "$line"
        site="$(trim "$site")"
        name="$(trim "$name")"
        target="$(trim "$target")"
        fav="$(trim "$fav")"
        [[ "$fav" != "1" ]] && fav="0"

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
                site_fav_counts+=("$fav")
            else
                site_counts+=(0)
                site_fav_counts+=(0)
            fi
        else
            if [[ -n "$name" && -n "$target" ]]; then
                ((site_counts[found]++))
                (( fav == 1 )) && ((site_fav_counts[found]++))
            fi
        fi
    done < "$DATA_FILE"

    # Sort sites alphabetically (case-insensitive)
    local n=${#sites[@]} i j tmp_s tmp_c tmp_f
    for ((i = 0; i < n; i++)); do
        for ((j = i + 1; j < n; j++)); do
            if [[ "${sites[$i],,}" > "${sites[$j],,}" ]]; then
                tmp_s="${sites[$i]}"; sites[$i]="${sites[$j]}"; sites[$j]="$tmp_s"
                tmp_c="${site_counts[$i]}"; site_counts[$i]="${site_counts[$j]}"; site_counts[$j]="$tmp_c"
                tmp_f="${site_fav_counts[$i]}"; site_fav_counts[$i]="${site_fav_counts[$j]}"; site_fav_counts[$j]="$tmp_f"
            fi
        done
    done
}

# Load entries for a site sorted alphabetically, with favorite slot mapping (1..9)
load_entries_for_site() {
    local target_site="$1"
    entry_names=()
    entry_targets=()
    entry_keys=()
    entry_favs=()
    entry_fav_nums=()
    fav_entry_indices=()

    local line site name target key fav
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line//$'\r'/}"
        [[ -z "$(trim "$line")" || "$line" =~ ^[[:space:]]*# ]] && continue

        IFS=',' read -r site name target key fav <<< "$line"
        site="$(trim "$site")"
        name="$(trim "$name")"
        target="$(trim "$target")"
        key="$(trim "$key")"
        fav="$(trim "$fav")"
        [[ "$fav" != "1" ]] && fav="0"

        if [[ "$site" == "$target_site" && -n "$name" && -n "$target" ]]; then
            entry_names+=("$name")
            entry_targets+=("$target")
            entry_keys+=("${key:-$DEFAULT_KEY}")
            entry_favs+=("$fav")
        fi
    done < "$DATA_FILE"

    # Sort entries alphabetically by name (case-insensitive)
    local n=${#entry_names[@]} i j tmp
    for ((i = 0; i < n; i++)); do
        for ((j = i + 1; j < n; j++)); do
            if [[ "${entry_names[$i],,}" > "${entry_names[$j],,}" ]]; then
                tmp="${entry_names[$i]}"; entry_names[$i]="${entry_names[$j]}"; entry_names[$j]="$tmp"
                tmp="${entry_targets[$i]}"; entry_targets[$i]="${entry_targets[$j]}"; entry_targets[$j]="$tmp"
                tmp="${entry_keys[$i]}"; entry_keys[$i]="${entry_keys[$j]}"; entry_keys[$j]="$tmp"
                tmp="${entry_favs[$i]}"; entry_favs[$i]="${entry_favs[$j]}"; entry_favs[$j]="$tmp"
            fi
        done
    done

    # Assign favorite numbers (1..9) in alphabetical order
    local fav_counter=0
    for ((i = 0; i < n; i++)); do
        if [[ "${entry_favs[$i]}" == "1" ]] && (( fav_counter < MAX_FAVORITES )); then
            ((fav_counter++))
            entry_fav_nums+=("$fav_counter")
            fav_entry_indices+=("$i")
        else
            entry_favs[$i]="0"
            entry_fav_nums+=(0)
        fi
    done
}

toggle_entry_favorite() {
    local target_site="$1"
    local target_name="$2"
    local target_addr="$3"

    load_entries_for_site "$target_site"
    local current_favs=${#fav_entry_indices[@]}

    local tmp_file="${DATA_FILE}.tmp.$$"
    local updated=0
    local line site name target key fav new_fav

    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line//$'\r'/}"
        if [[ -z "$(trim "$line")" || "$line" =~ ^[[:space:]]*# ]]; then
            printf '%s\n' "$line" >> "$tmp_file"
            continue
        fi

        IFS=',' read -r site name target key fav <<< "$line"
        fav="$(trim "$fav")"
        [[ "$fav" != "1" ]] && fav="0"

        if (( updated == 0 )) && [[ "$(trim "$site")" == "$target_site" && "$(trim "$name")" == "$target_name" && "$(trim "$target")" == "$target_addr" ]]; then
            if [[ "$fav" == "1" ]]; then
                new_fav="0"
                STATUS_MSG="Removed '${target_name}' from favorites."
            else
                if (( current_favs >= MAX_FAVORITES )); then
                    rm -f "$tmp_file"
                    STATUS_MSG="Limit reached: max ${MAX_FAVORITES} favorites per site."
                    return 1
                fi
                new_fav="1"
                STATUS_MSG="Added '${target_name}' to favorites."
            fi
            printf '%s,%s,%s,%s,%s\n' "$(trim "$site")" "$(trim "$name")" "$(trim "$target")" "$(trim "$key")" "$new_fav" >> "$tmp_file"
            updated=1
        else
            printf '%s\n' "$line" >> "$tmp_file"
        fi
    done < "$DATA_FILE"

    mv "$tmp_file" "$DATA_FILE"
    return 0
}

add_entry_record() {
    local target_site="$1"
    local new_name="$2"
    local new_target="$3"
    local new_key="$4"

    # Remove empty site placeholder row if present
    local tmp_file="${DATA_FILE}.tmp.$$"
    local line site name target key fav
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line//$'\r'/}"
        if [[ -z "$(trim "$line")" || "$line" =~ ^[[:space:]]*# ]]; then
            printf '%s\n' "$line" >> "$tmp_file"
            continue
        fi
        IFS=',' read -r site name target key fav <<< "$line"
        if [[ "$(trim "$site")" == "$target_site" && -z "$(trim "$name")" && -z "$(trim "$target")" ]]; then
            continue
        fi
        printf '%s\n' "$line" >> "$tmp_file"
    done < "$DATA_FILE"

    printf '%s,%s,%s,%s,0\n' "$target_site" "$new_name" "$new_target" "$new_key" >> "$tmp_file"
    mv "$tmp_file" "$DATA_FILE"
}

update_entry_record() {
    local target_site="$1"
    local old_name="$2"
    local old_target="$3"
    local new_name="$4"
    local new_target="$5"
    local new_key="$6"

    local tmp_file="${DATA_FILE}.tmp.$$"
    local updated=0
    local line site name target key fav

    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line//$'\r'/}"
        if [[ -z "$(trim "$line")" || "$line" =~ ^[[:space:]]*# ]]; then
            printf '%s\n' "$line" >> "$tmp_file"
            continue
        fi

        IFS=',' read -r site name target key fav <<< "$line"
        fav="$(trim "$fav")"
        [[ "$fav" != "1" ]] && fav="0"

        if (( updated == 0 )) && [[ "$(trim "$site")" == "$target_site" && "$(trim "$name")" == "$old_name" && "$(trim "$target")" == "$old_target" ]]; then
            printf '%s,%s,%s,%s,%s\n' "$target_site" "$new_name" "$new_target" "$new_key" "$fav" >> "$tmp_file"
            updated=1
        else
            printf '%s\n' "$line" >> "$tmp_file"
        fi
    done < "$DATA_FILE"

    mv "$tmp_file" "$DATA_FILE"
}

delete_entry_record() {
    local target_site="$1"
    local target_name="$2"
    local target_addr="$3"

    local tmp_file="${DATA_FILE}.tmp.$$"
    local deleted=0
    local remaining_in_site=0
    local line site name target key fav

    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line//$'\r'/}"
        if [[ -z "$(trim "$line")" || "$line" =~ ^[[:space:]]*# ]]; then
            printf '%s\n' "$line" >> "$tmp_file"
            continue
        fi

        IFS=',' read -r site name target key fav <<< "$line"
        if (( deleted == 0 )) && [[ "$(trim "$site")" == "$target_site" && "$(trim "$name")" == "$target_name" && "$(trim "$target")" == "$target_addr" ]]; then
            deleted=1
            continue
        fi

        [[ "$(trim "$site")" == "$target_site" ]] && ((remaining_in_site++))
        printf '%s\n' "$line" >> "$tmp_file"
    done < "$DATA_FILE"

    # Keep the site alive with a placeholder if its last entry was removed
    if (( remaining_in_site == 0 )); then
        printf '%s,,,,0\n' "$target_site" >> "$tmp_file"
    fi

    mv "$tmp_file" "$DATA_FILE"
}

move_entry_record() {
    local current_site="$1"
    local target_name="$2"
    local target_addr="$3"
    local new_site="$4"

    local tmp_file="${DATA_FILE}.tmp.$$"
    local moved=0
    local remaining_in_old=0
    local line site name target key fav

    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line//$'\r'/}"
        if [[ -z "$(trim "$line")" || "$line" =~ ^[[:space:]]*# ]]; then
            printf '%s\n' "$line" >> "$tmp_file"
            continue
        fi

        IFS=',' read -r site name target key fav <<< "$line"
        fav="$(trim "$fav")"
        [[ "$fav" != "1" ]] && fav="0"

        # Drop empty placeholder on destination site if present
        if [[ "$(trim "$site")" == "$new_site" && -z "$(trim "$name")" && -z "$(trim "$target")" ]]; then
            continue
        fi

        if (( moved == 0 )) && [[ "$(trim "$site")" == "$current_site" && "$(trim "$name")" == "$target_name" && "$(trim "$target")" == "$target_addr" ]]; then
            printf '%s,%s,%s,%s,%s\n' "$new_site" "$(trim "$name")" "$(trim "$target")" "$(trim "$key")" "$fav" >> "$tmp_file"
            moved=1
        else
            [[ "$(trim "$site")" == "$current_site" ]] && ((remaining_in_old++))
            printf '%s\n' "$line" >> "$tmp_file"
        fi
    done < "$DATA_FILE"

    if (( remaining_in_old == 0 )); then
        printf '%s,,,,0\n' "$current_site" >> "$tmp_file"
    fi

    mv "$tmp_file" "$DATA_FILE"
}

add_site_record() {
    local new_site="$1"
    load_sites
    local s
    for s in "${sites[@]}"; do
        [[ "$s" == "$new_site" ]] && return 0
    done
    printf '%s,,,,0\n' "$new_site" >> "$DATA_FILE"
}

rename_site_record() {
    local old_site="$1"
    local new_site="$2"
    local tmp_file="${DATA_FILE}.tmp.$$"
    local line site name target key fav

    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line//$'\r'/}"
        if [[ -z "$(trim "$line")" || "$line" =~ ^[[:space:]]*# ]]; then
            printf '%s\n' "$line" >> "$tmp_file"
            continue
        fi
        IFS=',' read -r site name target key fav <<< "$line"
        if [[ "$(trim "$site")" == "$old_site" ]]; then
            printf '%s,%s,%s,%s,%s\n' "$new_site" "$(trim "$name")" "$(trim "$target")" "$(trim "$key")" "$(trim "$fav")" >> "$tmp_file"
        else
            printf '%s\n' "$line" >> "$tmp_file"
        fi
    done < "$DATA_FILE"

    mv "$tmp_file" "$DATA_FILE"
}

delete_site_record() {
    local target_site="$1"
    local tmp_file="${DATA_FILE}.tmp.$$"
    local line site name target key fav

    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line//$'\r'/}"
        if [[ -z "$(trim "$line")" || "$line" =~ ^[[:space:]]*# ]]; then
            printf '%s\n' "$line" >> "$tmp_file"
            continue
        fi
        IFS=',' read -r site name target key fav <<< "$line"
        [[ "$(trim "$site")" == "$target_site" ]] && continue
        printf '%s\n' "$line" >> "$tmp_file"
    done < "$DATA_FILE"

    mv "$tmp_file" "$DATA_FILE"
}
