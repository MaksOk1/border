#!/usr/bin/env bash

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

# Render bottom tab bar with info line (reusable across menus and submenus)
render_bottom_bar() {
    local cols="$1"
    local info_text="$2"
    local tab_line_1="$3"
    local tab_line_2="$4"

    local sep
    printf -v sep '%*s' "$cols" ''
    sep="${sep// /─}"

    print_line "${C_DIM}${sep}${C_RESET}"
    print_line " ${C_CYAN}ℹ${C_RESET} ${info_text}"
    print_line " ${tab_line_1}"
    if [[ -n "$tab_line_2" ]]; then
        print_last_line " ${tab_line_2}"
    else
        print_last_line ""
    fi
}

# Inline confirmation prompt rendered inside the bottom tab bar
prompt_bottom_confirm() {
    local question="$1"
    update_term_size

    printf '\e[?7l'
    tput cup $((TERM_ROWS - 4)) 0
    render_bottom_bar \
        "$TERM_COLS" \
        "${C_YELLOW}${question}${C_RESET}" \
        "${C_REV} Y / Enter ${C_RESET} Confirm   ${C_REV} N / Esc ${C_RESET} Cancel" \
        ""
    printf '\e[?7h'

    local key seq
    while true; do
        IFS= read -rsn1 key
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
    local key seq rows cols avail_rows total_disp
    local prev_rows=0 prev_cols=0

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

        # Reserve 2 lines for header + 4 lines for bottom info/tab bar
        avail_rows=$((rows - 6))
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
                print_line "   ${C_DIM}(empty — press F4 to add)${C_RESET}"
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

        # Prepare Bottom Tab Submenus per mode
        local tabs_1="" tabs_2=""
        case "$mode" in
            entries)
                tabs_1="${C_REV} 1-9 ${C_RESET} Fav Connect  ${C_REV} F1 ${C_RESET} Un/Fav  ${C_REV} F2 ${C_RESET} Edit  ${C_REV} F3 ${C_RESET} Remove  ${C_REV} F4 ${C_RESET} Add"
                tabs_2="${C_REV} F5 ${C_RESET} Move Site   ${C_REV} F6 ${C_RESET} Copy Key  ${C_REV} F7 ${C_RESET} Custom  ${C_REV} Esc ${C_RESET} Sites"
                ;;
            sites)
                tabs_1="${C_REV} Enter ${C_RESET} Open Site  ${C_REV} F2 ${C_RESET} Rename  ${C_REV} F3 ${C_RESET} Remove  ${C_REV} F4 ${C_RESET} Add Site"
                tabs_2="${C_REV} F7 ${C_RESET} Custom SSH   ${C_REV} Esc ${C_RESET} Exit"
                ;;
            picker)
                tabs_1="${C_REV} Enter ${C_RESET} Select Target Site  ${C_REV} F4 ${C_RESET} + New Site  ${C_REV} Esc ${C_RESET} Cancel"
                tabs_2=""
                ;;
        esac

        render_bottom_bar "$cols" "$info_line" "$tabs_1" "$tabs_2"
        printf '\e[?7h'

        # Read user input
        IFS= read -rsn1 key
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
                '[D') # Left arrow -> Back
                    if [[ "$allow_back" == "1" ]]; then
                        tput cnorm
                        MENU_RESULT="BACK"
                        MENU_CURSOR=$selected
                        return 0
                    fi
                    ;;
                'OP'|'[11~') # F1 -> Un/Favorite
                    if [[ "$mode" == "entries" && $total_disp -gt 0 ]]; then
                        MENU_RESULT="ACT_FAV:${disp_payloads[$selected]}"
                        MENU_CURSOR=$selected
                        return 0
                    fi
                    ;;
                'OQ'|'[12~') # F2 -> Edit / Rename
                    if [[ "$mode" != "picker" && $total_disp -gt 0 ]]; then
                        tput cnorm
                        MENU_RESULT="ACT_EDIT:${disp_payloads[$selected]}"
                        MENU_CURSOR=$selected
                        return 0
                    fi
                    ;;
                'OR'|'[13~') # F3 -> Remove
                    if [[ "$mode" != "picker" && $total_disp -gt 0 ]]; then
                        tput cnorm
                        MENU_RESULT="ACT_REMOVE:${disp_payloads[$selected]}"
                        MENU_CURSOR=$selected
                        return 0
                    fi
                    ;;
                'OS'|'[14~') # F4 -> Add
                    tput cnorm
                    MENU_RESULT="ACT_ADD"
                    MENU_CURSOR=$selected
                    return 0
                    ;;
                '[15~') # F5 -> Move to other Site
                    if [[ "$mode" == "entries" && $total_disp -gt 0 ]]; then
                        tput cnorm
                        MENU_RESULT="ACT_MOVE:${disp_payloads[$selected]}"
                        MENU_CURSOR=$selected
                        return 0
                    fi
                    ;;
                '[17~') # F6 -> Copy SSH Key
                    if [[ "$mode" == "entries" && $total_disp -gt 0 ]]; then
                        tput cnorm
                        MENU_RESULT="ACT_COPY:${disp_payloads[$selected]}"
                        MENU_CURSOR=$selected
                        return 0
                    fi
                    ;;
                '[18~') # F7 -> Custom SSH
                    if [[ "$mode" != "picker" ]]; then
                        tput cnorm
                        MENU_RESULT="ACT_CUSTOM"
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

        # Ctrl key fallbacks for terminals that intercept F-keys
        elif [[ "$key" == $'\x06' && "$mode" == "entries" && $total_disp -gt 0 ]]; then # Ctrl+F
            MENU_RESULT="ACT_FAV:${disp_payloads[$selected]}"
            MENU_CURSOR=$selected
            return 0
        elif [[ "$key" == $'\x05' && "$mode" != "picker" && $total_disp -gt 0 ]]; then # Ctrl+E
            tput cnorm
            MENU_RESULT="ACT_EDIT:${disp_payloads[$selected]}"
            MENU_CURSOR=$selected
            return 0
        elif [[ "$key" == $'\x12' && "$mode" != "picker" && $total_disp -gt 0 ]]; then # Ctrl+R
            tput cnorm
            MENU_RESULT="ACT_REMOVE:${disp_payloads[$selected]}"
            MENU_CURSOR=$selected
            return 0
        elif [[ "$key" == $'\x01' ]]; then # Ctrl+A
            tput cnorm
            MENU_RESULT="ACT_ADD"
            MENU_CURSOR=$selected
            return 0
        elif [[ "$key" == $'\x14' && "$mode" == "entries" && $total_disp -gt 0 ]]; then # Ctrl+T (Move)
            tput cnorm
            MENU_RESULT="ACT_MOVE:${disp_payloads[$selected]}"
            MENU_CURSOR=$selected
            return 0
        elif [[ "$key" == $'\x0b' && "$mode" == "entries" && $total_disp -gt 0 ]]; then # Ctrl+K (Copy Key)
            tput cnorm
            MENU_RESULT="ACT_COPY:${disp_payloads[$selected]}"
            MENU_CURSOR=$selected
            return 0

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
