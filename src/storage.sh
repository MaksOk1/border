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

# Parse a non-comment CSV line into csv_* variables without subshells
_parse_csv_line() {
    local raw="$1"
    raw="${raw//$'\r'/}"
    local check="$raw"
    trim_var check
    [[ -z "$check" || "$check" == \#* ]] && return 1

    IFS=',' read -r csv_site csv_name csv_target csv_key csv_fav <<< "$raw"
    trim_var csv_site
    trim_var csv_name
    trim_var csv_target
    trim_var csv_key
    trim_var csv_fav
    [[ "$csv_fav" != "1" ]] && csv_fav="0"
    return 0
}

_begin_csv_write() {
    TMP_FILE="${DATA_FILE}.tmp.$$"
    : > "$TMP_FILE"
}

_commit_csv_write() {
    mv "$TMP_FILE" "$DATA_FILE"
    TMP_FILE=""
}

# Load unique sites sorted alphabetically with host & favorite counts
load_sites() {
    local -a raw_sites=() raw_counts=() raw_favs=()
    local -A site_idx_map=()

    local line idx
    while IFS= read -r line || [[ -n "$line" ]]; do
        _parse_csv_line "$line" || continue
        [[ -z "$csv_site" ]] && continue

        if [[ -v "site_idx_map[$csv_site]" ]]; then
            idx="${site_idx_map[$csv_site]}"
            if [[ -n "$csv_name" && -n "$csv_target" ]]; then
                ((++raw_counts[idx]))
                if (( csv_fav == 1 && raw_favs[idx] < MAX_FAVORITES )); then
                    ((++raw_favs[idx]))
                fi
            fi
        else
            idx=${#raw_sites[@]}
            site_idx_map["$csv_site"]=$idx
            raw_sites+=("$csv_site")
            if [[ -n "$csv_name" && -n "$csv_target" ]]; then
                raw_counts+=(1)
                raw_favs+=("$csv_fav")
            else
                raw_counts+=(0)
                raw_favs+=(0)
            fi
        fi
    done < "$DATA_FILE"

    sites=()
    site_counts=()
    site_fav_counts=()

    local n=${#raw_sites[@]}
    (( n == 0 )) && return 0

    # Sort site indices alphabetically (case-insensitive)
    local -a order=()
    local i sorted_line
    mapfile -t order < <(
        for ((i = 0; i < n; i++)); do
            printf '%s\t%d\n' "${raw_sites[$i]}" "$i"
        done | sort -f -t $'\t' -k1,1 | cut -f2
    )

    for idx in "${order[@]}"; do
        sites+=("${raw_sites[$idx]}")
        site_counts+=("${raw_counts[$idx]}")
        site_fav_counts+=("${raw_favs[$idx]}")
    done
}

# Load entries for a site sorted alphabetically, with favorite slot mapping (1..9)
load_entries_for_site() {
    local target_site="$1"
    local -a raw_names=() raw_targets=() raw_keys=() raw_favs=()

    local line key_resolved
    while IFS= read -r line || [[ -n "$line" ]]; do
        _parse_csv_line "$line" || continue

        if [[ "$csv_site" == "$target_site" && -n "$csv_name" && -n "$csv_target" ]]; then
            key_resolved="${csv_key:-$DEFAULT_KEY}"
            expand_path key_resolved
            raw_names+=("$csv_name")
            raw_targets+=("$csv_target")
            raw_keys+=("$key_resolved")
            raw_favs+=("$csv_fav")
        fi
    done < "$DATA_FILE"

    entry_names=()
    entry_targets=()
    entry_keys=()
    entry_favs=()
    entry_fav_nums=()
    fav_entry_indices=()

    local n=${#raw_names[@]}
    (( n == 0 )) && return 0

    # Sort entry indices alphabetically by name (case-insensitive)
    local -a order=()
    local i idx
    mapfile -t order < <(
        for ((i = 0; i < n; i++)); do
            printf '%s\t%d\n' "${raw_names[$i]}" "$i"
        done | sort -f -t $'\t' -k1,1 | cut -f2
    )

    local fav_counter=0 pos=0
    for idx in "${order[@]}"; do
        entry_names+=("${raw_names[$idx]}")
        entry_targets+=("${raw_targets[$idx]}")
        entry_keys+=("${raw_keys[$idx]}")

        if [[ "${raw_favs[$idx]}" == "1" ]] && (( fav_counter < MAX_FAVORITES )); then
            ((++fav_counter))
            entry_favs+=("1")
            entry_fav_nums+=("$fav_counter")
            fav_entry_indices+=("$pos")
        else
            entry_favs+=("0")
            entry_fav_nums+=(0)
        fi
        ((++pos))
    done
}

toggle_entry_favorite() {
    local target_site="$1"
    local target_name="$2"
    local target_addr="$3"

    load_entries_for_site "$target_site"
    local current_favs=${#fav_entry_indices[@]}

    _begin_csv_write
    local updated=0
    local line new_fav

    while IFS= read -r line || [[ -n "$line" ]]; do
        if ! _parse_csv_line "$line"; then
            printf '%s\n' "${line//$'\r'/}" >> "$TMP_FILE"
            continue
        fi

        if (( updated == 0 )) && [[ "$csv_site" == "$target_site" && "$csv_name" == "$target_name" && "$csv_target" == "$target_addr" ]]; then
            if [[ "$csv_fav" == "1" ]]; then
                new_fav="0"
                STATUS_MSG="Removed '${target_name}' from favorites."
            else
                if (( current_favs >= MAX_FAVORITES )); then
                    rm -f "$TMP_FILE"
                    TMP_FILE=""
                    STATUS_MSG="Limit reached: max ${MAX_FAVORITES} favorites per site."
                    return 1
                fi
                new_fav="1"
                STATUS_MSG="Added '${target_name}' to favorites."
            fi
            printf '%s,%s,%s,%s,%s\n' "$csv_site" "$csv_name" "$csv_target" "$csv_key" "$new_fav" >> "$TMP_FILE"
            updated=1
        else
            printf '%s\n' "${line//$'\r'/}" >> "$TMP_FILE"
        fi
    done < "$DATA_FILE"

    _commit_csv_write
    return 0
}

add_entry_record() {
    local target_site="$1"
    local new_name="$2"
    local new_target="$3"
    local new_key="$4"

    # Remove empty site placeholder row if present
    _begin_csv_write
    local line
    while IFS= read -r line || [[ -n "$line" ]]; do
        if ! _parse_csv_line "$line"; then
            printf '%s\n' "${line//$'\r'/}" >> "$TMP_FILE"
            continue
        fi
        if [[ "$csv_site" == "$target_site" && -z "$csv_name" && -z "$csv_target" ]]; then
            continue
        fi
        printf '%s\n' "${line//$'\r'/}" >> "$TMP_FILE"
    done < "$DATA_FILE"

    printf '%s,%s,%s,%s,0\n' "$target_site" "$new_name" "$new_target" "$new_key" >> "$TMP_FILE"
    _commit_csv_write
}

update_entry_record() {
    local target_site="$1"
    local old_name="$2"
    local old_target="$3"
    local new_name="$4"
    local new_target="$5"
    local new_key="$6"

    _begin_csv_write
    local updated=0
    local line

    while IFS= read -r line || [[ -n "$line" ]]; do
        if ! _parse_csv_line "$line"; then
            printf '%s\n' "${line//$'\r'/}" >> "$TMP_FILE"
            continue
        fi

        if (( updated == 0 )) && [[ "$csv_site" == "$target_site" && "$csv_name" == "$old_name" && "$csv_target" == "$old_target" ]]; then
            printf '%s,%s,%s,%s,%s\n' "$target_site" "$new_name" "$new_target" "$new_key" "$csv_fav" >> "$TMP_FILE"
            updated=1
        else
            printf '%s\n' "${line//$'\r'/}" >> "$TMP_FILE"
        fi
    done < "$DATA_FILE"

    _commit_csv_write
}

delete_entry_record() {
    local target_site="$1"
    local target_name="$2"
    local target_addr="$3"

    _begin_csv_write
    local deleted=0
    local remaining_in_site=0
    local line

    while IFS= read -r line || [[ -n "$line" ]]; do
        if ! _parse_csv_line "$line"; then
            printf '%s\n' "${line//$'\r'/}" >> "$TMP_FILE"
            continue
        fi

        if (( deleted == 0 )) && [[ "$csv_site" == "$target_site" && "$csv_name" == "$target_name" && "$csv_target" == "$target_addr" ]]; then
            deleted=1
            continue
        fi

        if [[ "$csv_site" == "$target_site" && -n "$csv_name" && -n "$csv_target" ]]; then
            ((++remaining_in_site))
        fi
        printf '%s\n' "${line//$'\r'/}" >> "$TMP_FILE"
    done < "$DATA_FILE"

    # Keep the site alive with a placeholder if its last entry was removed
    if (( remaining_in_site == 0 )); then
        printf '%s,,,,0\n' "$target_site" >> "$TMP_FILE"
    fi

    _commit_csv_write
}

move_entry_record() {
    local current_site="$1"
    local target_name="$2"
    local target_addr="$3"
    local new_site="$4"

    _begin_csv_write
    local moved=0
    local remaining_in_old=0
    local line

    while IFS= read -r line || [[ -n "$line" ]]; do
        if ! _parse_csv_line "$line"; then
            printf '%s\n' "${line//$'\r'/}" >> "$TMP_FILE"
            continue
        fi

        # Drop empty placeholder on destination site if present
        if [[ "$csv_site" == "$new_site" && -z "$csv_name" && -z "$csv_target" ]]; then
            continue
        fi

        if (( moved == 0 )) && [[ "$csv_site" == "$current_site" && "$csv_name" == "$target_name" && "$csv_target" == "$target_addr" ]]; then
            printf '%s,%s,%s,%s,%s\n' "$new_site" "$csv_name" "$csv_target" "$csv_key" "$csv_fav" >> "$TMP_FILE"
            moved=1
        else
            if [[ "$csv_site" == "$current_site" && -n "$csv_name" && -n "$csv_target" ]]; then
                ((++remaining_in_old))
            fi
            printf '%s\n' "${line//$'\r'/}" >> "$TMP_FILE"
        fi
    done < "$DATA_FILE"

    if (( remaining_in_old == 0 )); then
        printf '%s,,,,0\n' "$current_site" >> "$TMP_FILE"
    fi

    _commit_csv_write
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
    _begin_csv_write
    local line

    while IFS= read -r line || [[ -n "$line" ]]; do
        if ! _parse_csv_line "$line"; then
            printf '%s\n' "${line//$'\r'/}" >> "$TMP_FILE"
            continue
        fi
        # Avoid leaving empty placeholder when merging into an existing site
        if [[ "$csv_site" == "$new_site" && -z "$csv_name" && -z "$csv_target" ]]; then
            continue
        fi
        if [[ "$csv_site" == "$old_site" ]]; then
            printf '%s,%s,%s,%s,%s\n' "$new_site" "$csv_name" "$csv_target" "$csv_key" "$csv_fav" >> "$TMP_FILE"
        else
            printf '%s\n' "${line//$'\r'/}" >> "$TMP_FILE"
        fi
    done < "$DATA_FILE"

    _commit_csv_write
}

delete_site_record() {
    local target_site="$1"
    _begin_csv_write
    local line

    while IFS= read -r line || [[ -n "$line" ]]; do
        if ! _parse_csv_line "$line"; then
            printf '%s\n' "${line//$'\r'/}" >> "$TMP_FILE"
            continue
        fi
        [[ "$csv_site" == "$target_site" ]] && continue
        printf '%s\n' "${line//$'\r'/}" >> "$TMP_FILE"
    done < "$DATA_FILE"

    _commit_csv_write
}
