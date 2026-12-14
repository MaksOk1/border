#!/usr/bin/env bash

LAST_BOTTOM_ROWS=4

# Build display arrays for the current terminal height.
# - Entries mode:
#     * Fits on 1 screen  -> pure alphabetical, favorites stay in place as "(1) Name", others "(-) Name"
#     * Needs scrolling   -> favorites pinned on top, separator row, then non-favorites alphabetically
build_display_items() {
    local mode="$1"
    local avail_rows="$2"

    disp_texts=()
    disp_infos=()
    disp_payloads=() # entry index, site index, or "SEP"

    if [[ "$mode" == "entries" ]]; then
        local total=${#entry_names[@]}
        local i prefix

        if (( total <= avail_rows )); then
            # Fits on one screen: alphabetical order, favorites stay in place
            for ((i = 0; i < total; i++)); do
                if [[ "${entry_favs[$i]}" == "1" ]]; then
                    prefix="(${entry_fav_nums[$i]})"
                else
                    prefix="(-)"
                fi
                disp_texts+=("${prefix} ${entry_names[$i]}")
                disp_infos+=("Target: ${entry_targets[$i]}  |  Key: ${entry_keys[$i]}")
                disp_payloads+=("$i")
            done
        else
            # Requires scrolling: favorites on top, separated from remaining alphabetical list
            local has_favs=0 has_nonfavs=0
            for ((i = 0; i < total; i++)); do
                if [[ "${entry_favs[$i]}" == "1" ]]; then
                    has_favs=1
                    disp_texts+=("(${entry_fav_nums[$i]}) ${entry_names[$i]}")
                    disp_infos+=("Target: ${entry_targets[$i]}  |  Key: ${entry_keys[$i]}")
                    disp_payloads+=("$i")
                else
                    has_nonfavs=1
                fi
            done

            if (( has_favs == 1 && has_nonfavs == 1 )); then
                disp_texts+=("── All Other Hosts ─────────────────────")
                disp_infos+=("")
                disp_payloads+=("SEP")
            fi

            for ((i = 0; i < total; i++)); do
                if [[ "${entry_favs[$i]}" != "1" ]]; then
                    disp_texts+=("(-) ${entry_names[$i]}")
                    disp_infos+=("Target: ${entry_targets[$i]}  |  Key: ${entry_keys[$i]}")
                    disp_payloads+=("$i")
                fi
            done
        fi
    else
        # "sites" or "picker" mode
        local total=${#sites[@]}
        local i
        for ((i = 0; i < total; i++)); do
            disp_texts+=("${sites[$i]}")
            disp_infos+=("Site: ${sites[$i]}  |  ${site_counts[$i]} hosts (${site_fav_counts[$i]} fav)")
            disp_payloads+=("$i")
        done
    fi
}

# Pack "KEY|Label" items into full-width justified rows stored in bottom_hint_lines
build_bottom_hint_lines() {
    local cols="$1"
    shift
    bottom_hint_lines=()

    local inner_width=$((cols - 2))
    (( inner_width < 10 )) && inner_width=10

    local -a row_keys=() row_labels=()
    local row_sum=0 row_count=0
    local spec key label w

    _flush_hint_row() {
        (( row_count == 0 )) && return 0
        local out=" "
        if (( row_count == 1 )); then
            out+="${C_REV} ${row_keys[0]} ${C_RESET} ${row_labels[0]}"
        else
            local extra=$((inner_width - row_sum))
            (( extra < row_count - 1 )) && extra=$((row_count - 1))
            local base_gap=$((extra / (row_count - 1)))
            local rem=$((extra % (row_count - 1)))
            local gap_str
            printf -v gap_str '%*s' "$base_gap" ''

            local j
            for ((j = 0; j < row_count; j++)); do
                out+="${C_REV} ${row_keys[$j]} ${C_RESET} ${row_labels[$j]}"
                if (( j < row_count - 1 )); then
                    out+="$gap_str"
                    (( j < rem )) && out+=" "
                fi
            done
        fi
        bottom_hint_lines+=("$out")
        row_keys=()
        row_labels=()
        row_sum=0
        row_count=0
    }

    for spec in "$@"; do
        key="${spec%%|*}"
        label="${spec#*|}"
        w=$(( ${#key} + ${#label} + 3 ))

        if (( row_count > 0 && row_sum + row_count * 2 + w > inner_width )); then
            _flush_hint_row
        fi

        row_keys+=("$key")
        row_labels+=("$label")
        (( row_sum += w ))
        (( ++row_count ))
    done

    _flush_hint_row
}

# Render bottom bar with bordered info row (left info + right branch/version) and justified hint rows
render_bottom_bar() {
    local cols="$1"
    local info_text="$2"
    shift 2

    refresh_update_badge
    build_bottom_hint_lines "$cols" "$@"

    local sep
    printf -v sep '%*s' "$cols" ''
    sep="${sep// /─}"

    # Strip ANSI escape sequences to measure visible length accurately
    local plain_info
    plain_info="$(printf '%b' "$info_text" | sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g')"

    local right_plain="${BORDER_BRANCH} ${BORDER_VERSION}"
    local right_styled="${C_DIM}${BORDER_BRANCH}${C_RESET} ${C_CYAN}${BORDER_VERSION}${C_RESET}"
    if [[ -n "$BORDER_UPDATE_BADGE" ]]; then
        right_plain+=" ${BORDER_UPDATE_BADGE}"
        right_styled+=" ${C_YELLOW}${BORDER_UPDATE_BADGE}${C_RESET}"
    fi

    # Left prefix " ℹ " takes 3 visible columns, right margin takes 1 column
    local left_vis=$((3 + ${#plain_info}))
    local right_vis=${#right_plain}
    local inner_max=$((cols - 1))
    local composed_info=""

    if (( left_vis + 2 + right_vis <= inner_max )); then
        local pad_len=$((inner_max - left_vis - right_vis))
        local pad_str
        printf -v pad_str '%*s' "$pad_len" ''
        composed_info=" ${C_CYAN}ℹ${C_RESET} ${info_text}${pad_str}${right_styled}"
    elif (( 3 + right_vis + 6 <= inner_max )); then
        # Narrow terminal (e.g., mobile portrait): truncate left text so version badge still fits
        local max_left=$((inner_max - right_vis - 5))
        local short_info="${plain_info:0:max_left}…"
        composed_info=" ${C_CYAN}ℹ${C_RESET} ${C_DIM}${short_info}${C_RESET}  ${right_styled}"
    else
        composed_info=" ${C_CYAN}ℹ${C_RESET} ${info_text}"
    fi

    print_line "${C_DIM}${sep}${C_RESET}"
    print_line "${composed_info}"
    print_line "${C_DIM}${sep}${C_RESET}"

    local n=${#bottom_hint_lines[@]}
    local i
    for ((i = 0; i < n; i++)); do
        if (( i == n - 1 )); then
            print_last_line "${bottom_hint_lines[$i]}"
        else
            print_line "${bottom_hint_lines[$i]}"
        fi
    done

    LAST_BOTTOM_ROWS=$((3 + n))
}

# Inline confirmation prompt rendered inside the bottom bar
prompt_bottom_confirm() {
    local question="$1"
    local -a confirm_hints=("Y / Enter|Confirm" "N / Esc|Cancel")
    local prev_rows=0 prev_cols=0
    local key seq got_key rc idle_ticks

    while true; do
        update_term_size
        if (( TERM_ROWS != prev_rows || TERM_COLS != prev_cols )); then
            build_bottom_hint_lines "$TERM_COLS" "${confirm_hints[@]}"
            local confirm_rows=$((3 + ${#bottom_hint_lines[@]}))
            local clear_rows=$LAST_BOTTOM_ROWS
            (( confirm_rows > clear_rows )) && clear_rows=$confirm_rows

            printf '\e[?7l'
            if (( prev_rows > 0 )); then
                local clear_top=$((prev_rows - clear_rows))
                (( clear_top >= TERM_ROWS )) && clear_top=$((TERM_ROWS - 1))
                (( clear_top < 0 )) && clear_top=0
                tput cup "$clear_top" 0
                printf '\e[J'
            fi

            tput cup $((TERM_ROWS - clear_rows)) 0
            local i
            for ((i = confirm_rows; i < clear_rows; i++)); do
                print_line ""
            done
            render_bottom_bar "$TERM_COLS" "${C_YELLOW}${question}${C_RESET}" "${confirm_hints[@]}"
            printf '\e[?7h'

            prev_rows=$TERM_ROWS
            prev_cols=$TERM_COLS
        fi

        got_key=0
        idle_ticks=0
        while true; do
            if (( WINCH_DIRTY )); then
                WINCH_DIRTY=0
                update_term_size
                (( TERM_ROWS != prev_rows || TERM_COLS != prev_cols )) && break
            fi
            if IFS= read -rsn1 -t 0.1 key; then
                got_key=1
                break
            else
                rc=$?
                (( rc == 1 )) && return 1
            fi
            if (( ++idle_ticks >= 5 )); then
                idle_ticks=0
                update_term_size
                (( TERM_ROWS != prev_rows || TERM_COLS != prev_cols )) && break
            fi
        done
        (( got_key == 0 )) && continue

        if [[ "$key" == $'\x1b' ]]; then
            read -rsn4 -t 0.05 seq
            return 1
        elif [[ "$key" == "y" || "$key" == "Y" || -z "$key" ]]; then
            return 0
        elif [[ "$key" == "n" || "$key" == "N" ]]; then
            return 1
        fi
    done
}

# Interactive line input with cursor navigation and Esc-to-back support
# Sets INPUT_VALUE and returns 0 on Enter, or returns 1 on Esc
prompt_input() {
    local row="$1"
    local label="$2"
    local hint="${3:-Type value and press Enter}"

    local buf=""
    local pos=0
    local view_start=0
    local key seq c1 cn
    local prev_rows=0 prev_cols=0
    local got_key rc idle_ticks
    local -a input_hints=("Enter|Confirm" "←/→|Move Cursor" "Esc|Back")

    while true; do
        update_term_size
        build_bottom_hint_lines "$TERM_COLS" "${input_hints[@]}"
        local bottom_rows=$((3 + ${#bottom_hint_lines[@]}))

        printf '\e[?7l'
        tput civis

        if (( TERM_ROWS != prev_rows || TERM_COLS != prev_cols )); then
            if (( prev_rows > 0 )); then
                tput cup "$row" 0
                printf '\e[J'
            fi
            prev_rows=$TERM_ROWS
            prev_cols=$TERM_COLS
        fi

        tput cup $((TERM_ROWS - bottom_rows)) 0
        render_bottom_bar "$TERM_COLS" "${C_DIM}${hint}${C_RESET}" "${input_hints[@]}"

        local label_len=${#label}
        local avail_w=$((TERM_COLS - label_len - 1))
        (( avail_w < 8 )) && avail_w=8

        if (( pos < view_start )); then
            view_start=$pos
        elif (( pos >= view_start + avail_w )); then
            view_start=$((pos - avail_w + 1))
        fi

        local vis_buf="${buf:view_start:avail_w}"
        tput cup "$row" 0
        printf '%s%s\e[K' "$label" "$vis_buf"

        local cursor_col=$((label_len + pos - view_start))
        (( cursor_col >= TERM_COLS )) && cursor_col=$((TERM_COLS - 1))
        tput cup "$row" "$cursor_col"
        printf '\e[?7h'
        tput cnorm

        got_key=0
        idle_ticks=0
        while true; do
            if (( WINCH_DIRTY )); then
                WINCH_DIRTY=0
                update_term_size
                (( TERM_ROWS != prev_rows || TERM_COLS != prev_cols )) && break
            fi
            if IFS= read -rsn1 -t 0.1 key; then
                got_key=1
                break
            else
                rc=$?
                (( rc == 1 )) && return 1
            fi
            if (( ++idle_ticks >= 5 )); then
                idle_ticks=0
                update_term_size
                (( TERM_ROWS != prev_rows || TERM_COLS != prev_cols )) && break
            fi
        done
        (( got_key == 0 )) && continue

        if [[ "$key" == $'\x1b' ]]; then
            seq=""
            if IFS= read -rsn1 -t 0.03 c1; then
                seq+="$c1"
                if [[ "$c1" == "[" || "$c1" == "O" ]]; then
                    while IFS= read -rsn1 -t 0.01 cn; do
                        seq+="$cn"
                        [[ "$cn" =~ [@-~] ]] && break
                    done
                fi
            fi

            if [[ -z "$seq" ]]; then
                tput cup "$row" 0
                printf '%s%s\e[K\n' "$label" "$buf"
                return 1
            fi

            case "$seq" in
                '[D'|'OD') # Left arrow: move cursor left to fix typos
                    (( pos > 0 )) && (( --pos ))
                    ;;
                '[C'|'OC') # Right arrow: move cursor right
                    (( pos < ${#buf} )) && (( ++pos ))
                    ;;
                '[H'|'[1~'|'OH') # Home
                    pos=0
                    ;;
                '[F'|'[4~'|'OF') # End
                    pos=${#buf}
                    ;;
                '[3~') # Delete
                    if (( pos < ${#buf} )); then
                        buf="${buf:0:pos}${buf:pos+1}"
                    fi
                    ;;
            esac

        elif [[ -z "$key" ]]; then
            tput cup "$row" 0
            printf '%s%s\e[K\n' "$label" "$buf"
            INPUT_VALUE="$buf"
            return 0

        elif [[ "$key" == $'\x7f' || "$key" == $'\x08' ]]; then
            if (( pos > 0 )); then
                buf="${buf:0:pos-1}${buf:pos}"
                (( --pos ))
            fi

        elif [[ "$key" == $'\x01' ]]; then # Ctrl+A
            pos=0
        elif [[ "$key" == $'\x05' ]]; then # Ctrl+E
            pos=${#buf}
        elif [[ "$key" == $'\x15' ]]; then # Ctrl+U
            buf="${buf:pos}"
            pos=0

        elif [[ ! "$key" < $'\x20' ]]; then
            buf="${buf:0:pos}${key}${buf:pos}"
            (( ++pos ))
        fi
    done
}

# Universal reusable menu engine
# Sets MENU_RESULT to:
#   SELECT:<payload> | FAV_CONNECT:<entry_idx> | BACK |
#   ACT_FAV:<payload> | ACT_EDIT:<payload> | ACT_REMOVE:<payload> |
#   ACT_ADD | ACT_MOVE:<payload> | ACT_COPY:<payload> | ACT_CUSTOM
run_menu() {
    local header="$1"
    local mode="$2"        # "entries" | "sites" | "picker"
    local allow_back="$3"  # 0 | 1
    local selected="${4:-0}"

    local scroll_offset=0
    local key seq rows cols avail_rows total_disp bottom_rows
    local prev_rows=0 prev_cols=0
    local got_key rc idle_ticks

    clear
    tput civis

    while true; do
        update_term_size
        rows="$TERM_ROWS"
        cols="$TERM_COLS"

        if (( rows != prev_rows || cols != prev_cols )); then
            clear
            prev_rows=$rows
            prev_cols=$cols
        fi

        # Prepare Bottom Tab Submenus per mode
        local -a mode_hints=()
        case "$mode" in
            entries)
                mode_hints=("1-9|Fav Connect" "F|Un/Fav" "E|Edit" "R|Remove" "A|Add" "M|Move" "K|Copy Key" "C|Custom" "Esc|Sites")
                ;;
            sites)
                mode_hints=("Enter|Open Site" "E|Rename" "R|Remove" "A|Add Site" "C|Custom SSH" "Esc|Exit")
                ;;
            picker)
                mode_hints=("Enter|Select Site" "A|+ New Site" "Esc|Cancel")
                ;;
        esac

        build_bottom_hint_lines "$cols" "${mode_hints[@]}"
        bottom_rows=$((3 + ${#bottom_hint_lines[@]}))

        # Reserve 2 lines for header + dynamic bottom info/tab bar
        avail_rows=$((rows - 2 - bottom_rows))
        (( avail_rows < 3 )) && avail_rows=3

        build_display_items "$mode" "$avail_rows"
        total_disp=${#disp_texts[@]}

        # Clamp selected index and skip separator if landed on one
        if (( total_disp == 0 )); then
            selected=0
        else
            (( selected >= total_disp )) && selected=$((total_disp - 1))
            (( selected < 0 )) && selected=0
            if [[ "${disp_payloads[$selected]}" == "SEP" ]]; then
                (( selected + 1 < total_disp )) && ((++selected)) || ((selected--))
            fi
        fi

        # Adjust scroll window
        if (( selected < scroll_offset )); then
            scroll_offset=$selected
        elif (( selected >= scroll_offset + avail_rows )); then
            scroll_offset=$((selected - avail_rows + 1))
        fi
        (( scroll_offset < 0 )) && scroll_offset=0

        # Disable line wrapping during frame render to keep layout intact
        printf '\e[?7l'

        # Draw Header
        tput cup 0 0
        local scroll_badge=""
        if (( total_disp > avail_rows )); then
            scroll_badge=" ${C_DIM}[${scroll_offset}..$((scroll_offset + avail_rows))/${total_disp}]${C_RESET}"
        fi
        print_line "${C_BOLD}${header}${C_RESET}${scroll_badge}"
        print_line ""

        # Draw Viewport Rows
        local row_idx item_idx
        for ((row_idx = 0; row_idx < avail_rows; row_idx++)); do
            item_idx=$((scroll_offset + row_idx))
            if (( total_disp == 0 && row_idx == 0 )); then
                print_line "   ${C_DIM}(empty — press A to add)${C_RESET}"
            elif (( item_idx < total_disp )); then
                if [[ "${disp_payloads[$item_idx]}" == "SEP" ]]; then
                    print_line "   ${C_DIM}${disp_texts[$item_idx]}${C_RESET}"
                elif (( item_idx == selected )); then
                    print_line " ${C_GREEN}▸ ${disp_texts[$item_idx]}${C_RESET}"
                else
                    print_line "   ${disp_texts[$item_idx]}"
                fi
            else
                print_line ""
            fi
        done

        # Prepare Bottom Info Line
        local info_line=""
        if [[ -n "$STATUS_MSG" ]]; then
            info_line="${C_YELLOW}${STATUS_MSG}${C_RESET}"
        elif (( total_disp > 0 )) && [[ "${disp_payloads[$selected]}" != "SEP" ]]; then
            info_line="${C_DIM}${disp_infos[$selected]}${C_RESET}"
        else
            info_line="${C_DIM}No items selected${C_RESET}"
        fi

        render_bottom_bar "$cols" "$info_line" "${mode_hints[@]}"
        printf '\e[?7h'

        # Wait for key press or terminal resize while idle
        got_key=0
        idle_ticks=0
        while true; do
            if (( WINCH_DIRTY )); then
                WINCH_DIRTY=0
                update_term_size
                (( TERM_ROWS != prev_rows || TERM_COLS != prev_cols )) && break
            fi
            if IFS= read -rsn1 -t 0.1 key; then
                got_key=1
                break
            else
                rc=$?
                (( rc == 1 )) && exit 0
            fi
            if (( ++idle_ticks >= 5 )); then
                idle_ticks=0
                update_term_size
                (( TERM_ROWS != prev_rows || TERM_COLS != prev_cols )) && break
            fi
        done
        (( got_key == 0 )) && continue

        STATUS_MSG=""

        if [[ "$key" == $'\x1b' ]]; then
            read -rsn4 -t 0.05 seq
            if [[ -z "$seq" ]]; then
                if [[ "$allow_back" == "1" ]]; then
                    tput cnorm
                    MENU_RESULT="BACK"
                    MENU_CURSOR=$selected
                    return 0
                fi
            fi

            case "$seq" in
                '[A') # Up
                    if (( total_disp > 0 )); then
                        ((selected--))
                        (( selected < 0 )) && selected=$((total_disp - 1))
                        if [[ "${disp_payloads[$selected]}" == "SEP" ]]; then
                            ((selected--))
                            (( selected < 0 )) && selected=$((total_disp - 1))
                        fi
                    fi
                    ;;
                '[B') # Down
                    if (( total_disp > 0 )); then
                        ((++selected))
                        (( selected >= total_disp )) && selected=0
                        if [[ "${disp_payloads[$selected]}" == "SEP" ]]; then
                            ((++selected))
                            (( selected >= total_disp )) && selected=0
                        fi
                    fi
                    ;;
                '[H'|'[1~'|'OH') # Home
                    if (( total_disp > 0 )); then
                        selected=0
                        [[ "${disp_payloads[$selected]}" == "SEP" ]] && ((++selected))
                    fi
                    ;;
                '[F'|'[4~'|'OF') # End
                    if (( total_disp > 0 )); then
                        selected=$((total_disp - 1))
                        [[ "${disp_payloads[$selected]}" == "SEP" ]] && ((selected--))
                    fi
                    ;;
                '[5~') # Page Up
                    if (( total_disp > 0 )); then
                        selected=$((selected - avail_rows))
                        (( selected < 0 )) && selected=0
                        [[ "${disp_payloads[$selected]}" == "SEP" ]] && ((++selected))
                    fi
                    ;;
                '[6~') # Page Down
                    if (( total_disp > 0 )); then
                        selected=$((selected + avail_rows))
                        (( selected >= total_disp )) && selected=$((total_disp - 1))
                        [[ "${disp_payloads[$selected]}" == "SEP" ]] && ((selected--))
                    fi
                    ;;
                '[3~') # Delete -> Remove
                    if [[ "$mode" != "picker" && $total_disp -gt 0 ]]; then
                        tput cnorm
                        MENU_RESULT="ACT_REMOVE:${disp_payloads[$selected]}"
                        MENU_CURSOR=$selected
                        return 0
                    fi
                    ;;
                '[D') # Left arrow -> Back
                    if [[ "$allow_back" == "1" ]]; then
                        tput cnorm
                        MENU_RESULT="BACK"
                        MENU_CURSOR=$selected
                        return 0
                    fi
                    ;;
            esac

        # Number keys 1-9
        elif [[ "$key" =~ ^[1-9]$ ]]; then
            if [[ "$mode" == "entries" ]]; then
                local fav_slot=$((key - 1))
                # If favorite slot does not exist, 1-9 keys intentionally do nothing
                if (( fav_slot < ${#fav_entry_indices[@]} )); then
                    tput cnorm
                    MENU_RESULT="FAV_CONNECT:${fav_entry_indices[$fav_slot]}"
                    MENU_CURSOR=$selected
                    return 0
                fi
            else
                local idx=$((key - 1))
                if (( idx < total_disp )); then
                    tput cnorm
                    MENU_RESULT="SELECT:${disp_payloads[$idx]}"
                    MENU_CURSOR=$idx
                    return 0
                fi
            fi

        # Mnemonic letter hotkeys (case-insensitive)
        elif [[ "$key" == "f" || "$key" == "F" ]]; then
            if [[ "$mode" == "entries" && $total_disp -gt 0 ]]; then
                MENU_RESULT="ACT_FAV:${disp_payloads[$selected]}"
                MENU_CURSOR=$selected
                return 0
            fi
        elif [[ "$key" == "e" || "$key" == "E" ]]; then
            if [[ "$mode" != "picker" && $total_disp -gt 0 ]]; then
                tput cnorm
                MENU_RESULT="ACT_EDIT:${disp_payloads[$selected]}"
                MENU_CURSOR=$selected
                return 0
            fi
        elif [[ "$key" == "r" || "$key" == "R" ]]; then
            if [[ "$mode" != "picker" && $total_disp -gt 0 ]]; then
                tput cnorm
                MENU_RESULT="ACT_REMOVE:${disp_payloads[$selected]}"
                MENU_CURSOR=$selected
                return 0
            fi
        elif [[ "$key" == "a" || "$key" == "A" ]]; then
            tput cnorm
            MENU_RESULT="ACT_ADD"
            MENU_CURSOR=$selected
            return 0
        elif [[ "$key" == "m" || "$key" == "M" ]]; then
            if [[ "$mode" == "entries" && $total_disp -gt 0 ]]; then
                tput cnorm
                MENU_RESULT="ACT_MOVE:${disp_payloads[$selected]}"
                MENU_CURSOR=$selected
                return 0
            fi
        elif [[ "$key" == "k" || "$key" == "K" ]]; then
            if [[ "$mode" == "entries" && $total_disp -gt 0 ]]; then
                tput cnorm
                MENU_RESULT="ACT_COPY:${disp_payloads[$selected]}"
                MENU_CURSOR=$selected
                return 0
            fi
        elif [[ "$key" == "c" || "$key" == "C" ]]; then
            if [[ "$mode" != "picker" ]]; then
                tput cnorm
                MENU_RESULT="ACT_CUSTOM"
                MENU_CURSOR=$selected
                return 0
            fi

        # Enter -> Select highlighted item
        elif [[ -z "$key" ]]; then
            if (( total_disp > 0 )) && [[ "${disp_payloads[$selected]}" != "SEP" ]]; then
                tput cnorm
                MENU_RESULT="SELECT:${disp_payloads[$selected]}"
                MENU_CURSOR=$selected
                return 0
            fi
        fi
    done
}
