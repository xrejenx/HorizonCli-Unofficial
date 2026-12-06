#!/usr/bin/env bash
# horizon-cli.sh - Interactive TUI for horizon-launcher
set -u

PROGRAM_NAME="horizon-launcher"
CONFIG_FILE="$HOME/.config/horizon-cli/path.conf"
SELECTED_INSTANCE=""
SELECTED_PATH=""
SELECTED_SERVER=""
IS_JAVA_INSTANCE="false"
HORIZON_LOG=""

# ─────────────────────────────────────────────────────────────
# Auto-update state
# ─────────────────────────────────────────────────────────────
CLI_VERSION="0.0.0"
VERSION_FILE="$(dirname "$0")/.version.txt"
UPDATE_URL="https://github.com/xrejenx/HorizonCli-Unofficial"    #
WINDOWS_ZIP_URL="${UPDATE_URL}/horizon-cli-win.zip"
LINUX_TAR_URL="${UPDATE_URL}/horizon-cli-linux.tar.gz"
REMOTE_VERSION=""

if [[ -f "$VERSION_FILE" ]]; then
    CLI_VERSION="$(<"$VERSION_FILE")"
    CLI_VERSION="${CLI_VERSION//[[:space:]]/}"
fi

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
PURPLE='\033[0;35m'
CYAN='\033[0;36m'
WHITE='\033[0;37m'
DIM='\033[2;37m'
BOLD='\033[1m'
NC='\033[0m'

info() { echo -e "${CYAN}[INFO]${NC} $*"; }
ok()   { echo -e "${GREEN}[ OK ]${NC} $*"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
err()  { echo -e "${RED}[FAIL]${NC} $*" >&2; }

# ─────────────────────────────────────────────────────────────
# Screen clear
# ─────────────────────────────────────────────────────────────
clear_screen() {
    printf '\033[3J\033[H\033[2J'
}

# ─────────────────────────────────────────────────────────────
# Auto-install dependencies (jq, less, zenity)
# ─────────────────────────────────────────────────────────────
ensure_dependencies() {
    if [[ "${HORIZON_NO_AUTOINSTALL:-0}" == "1" ]]; then
        return 0
    fi

    local -a missing=()
    command -v jq >/dev/null 2>&1 || missing+=("jq")
    command -v less >/dev/null 2>&1 || missing+=("less")
    
    if ! command -v zenity >/dev/null 2>&1 \
        && ! command -v kdialog >/dev/null 2>&1 \
        && ! command -v yad >/dev/null 2>&1 \
        && ! command -v qarma >/dev/null 2>&1; then
        missing+=("zenity")
    fi

    if [[ ${#missing[@]} -eq 0 ]]; then
        return 0
    fi

    echo -e "${YELLOW}[WARN]${NC} Missing required packages: ${BOLD}${missing[*]}${NC}"
    echo -e "${CYAN}[INFO]${NC} Trying to install them automatically..."

    local pm="" install_cmd=""
    local -a pkgs=()
    
    if command -v pacman >/dev/null 2>&1; then
        pm="pacman"; pkgs=("jq" "less" "zenity"); install_cmd="pacman -S --noconfirm --needed"
    elif command -v apt-get >/dev/null 2>&1; then
        pm="apt"; pkgs=("jq" "less" "zenity"); install_cmd="apt-get install -y"
    elif command -v dnf >/dev/null 2>&1; then
        pm="dnf"; pkgs=("jq" "less" "zenity"); install_cmd="dnf install -y"
    elif command -v yum >/dev/null 2>&1; then
        pm="yum"; pkgs=("jq" "less" "zenity"); install_cmd="yum install -y"
    elif command -v zypper >/dev/null 2>&1; then
        pm="zypper"; pkgs=("jq" "less" "zenity"); install_cmd="zypper install -y"
    elif command -v apk >/dev/null 2>&1; then
        pm="apk"; pkgs=("jq" "less" "zenity"); install_cmd="apk add"
    elif command -v xbps-install >/dev/null 2>&1; then
        pm="xbps"; pkgs=("jq" "less" "zenity"); install_cmd="xbps-install -y"
    elif command -v emerge >/dev/null 2>&1; then
        pm="emerge"; pkgs=("app-misc/jq" "sys-apps/less" "gnome-extra/zenity"); install_cmd="emerge --noreplace"
    elif command -v eopkg >/dev/null 2>&1; then
        pm="eopkg"; pkgs=("jq" "less" "zenity"); install_cmd="eopkg install -y"
    elif command -v nix-env >/dev/null 2>&1; then
        pm="nix"; pkgs=("nixpkgs.jq" "nixpkgs.less" "nixpkgs.zenity"); install_cmd="nix-env -iA"
    elif command -v brew >/dev/null 2>&1; then
        pm="brew"; pkgs=("jq" "less" "zenity"); install_cmd="brew install"
    fi

    if [[ -z "$pm" ]]; then
        echo -e "${RED}[FAIL]${NC} Could not detect a package manager."
        echo -e "${YELLOW}Please manually install: ${missing[*]}${NC}"
        sleep 3
        return 1
    fi

    local sudo_cmd=""
    if [[ "$pm" != "nix" && "$pm" != "brew" ]]; then
        if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
            if command -v sudo >/dev/null 2>&1; then
                sudo_cmd="sudo"
            elif command -v doas >/dev/null 2>&1; then
                sudo_cmd="doas"
            else
                echo -e "${RED}[FAIL]${NC} Need root / sudo / doas to install packages."
                sleep 3
                return 1
            fi
        fi
    fi

    echo -e "${CYAN}[INFO]${NC} Running: ${BOLD}${sudo_cmd:+$sudo_cmd }$install_cmd ${pkgs[*]}${NC}"
    if $sudo_cmd $install_cmd "${pkgs[@]}"; then
        echo -e "${GREEN}[ OK ]${NC} Dependencies installed successfully."
        sleep 1
        return 0
    else
        echo -e "${RED}[FAIL]${NC} Auto-install failed."
        echo -e "${YELLOW}Please manually install: ${missing[*]}${NC}"
        sleep 3
        return 1
    fi
}

# ─────────────────────────────────────────────────────────────
# GUI save-as dialog
# ─────────────────────────────────────────────────────────────
gui_save_file() {
    local default_name="$1"
    local title="${2:-Save File}"
    local start_dir="${3:-$HOME}"
    local filter_label="${4:-Archives (*.zip *.mrpack)}"
    local filter_pattern="${5:-*.zip *.mrpack}"
    local initial="$start_dir/$default_name"

    if command -v zenity >/dev/null 2>&1; then
        zenity --file-selection --save --confirm-overwrite \
            --title="$title" \
            --filename="$initial" \
            --file-filter="$filter_label | $filter_pattern" \
            2>/dev/null
        return
    fi

    if command -v kdialog >/dev/null 2>&1; then
        kdialog --title "$title" \
            --getsavefilename "$initial" \
            "$filter_pattern|$filter_label" \
            2>/dev/null
        return
    fi

    if command -v yad >/dev/null 2>&1; then
        yad --file-selection --save --title="$title" \
            --filename="$initial" \
            --file-filter="$filter_label | $filter_pattern" \
            2>/dev/null
        return
    fi

    if command -v qarma >/dev/null 2>&1; then
        qarma --file-selection --save --title="$title" \
            --filename="$initial" \
            --file-filter="$filter_label | $filter_pattern" \
            2>/dev/null
        return
    fi

    echo -e "${YELLOW}No GUI file dialog available.${NC}" >&2
    echo -e "${YELLOW}  Press Enter to accept the default, or type 'exit' to cancel.${NC}" >&2
    echo -en "${BOLD}${CYAN}Save path (default: $initial): ${NC}" >&2
    local ans
    if ! read -r ans; then
        echo ""
        return
    fi
    if [[ "$ans" == "exit" || "$ans" == "Exit" ]]; then
        echo ""
        return
    fi
    echo "${ans:-$initial}"
}

# ─────────────────────────────────────────────────────────────
# Locate horizon-launcher
# ─────────────────────────────────────────────────────────────
is_program_file() {
    local f="$1"
    [[ -f "$f" && -x "$f" ]] || return 1
    [[ "$(basename "$f")" == "$PROGRAM_NAME" ]] || return 1
    return 0
}

is_program_dir() {
    local d="$1"
    [[ -d "$d" ]] || return 1
    is_program_file "$d/$PROGRAM_NAME"
}

search_from_root() {
    info "Searching for '$PROGRAM_NAME' executable starting from / (this may take a while)..."
    local found
    found=$(find / \
        \( -path /proc -o -path /sys -o -path /dev -o -path /run -o -path /snap \) -prune -o \
        -type f -name "$PROGRAM_NAME" -perm -u+x -print 2>/dev/null | head -n 5)

    if [[ -z "$found" ]]; then return 1; fi

    local count chosen_file
    count=$(echo "$found" | wc -l)
    if (( count == 1 )); then
        chosen_file="$(echo "$found" | head -n1)"
    else
        echo "Multiple '$PROGRAM_NAME' executables found:"
        local i=1; local -a options=()
        while IFS= read -r line; do
            options+=("$line"); echo "  [$i] $line"; ((i++))
        done <<< "$found"
        echo "  [0] None of these — enter manually"
        read -rp "Select [1-$count] or 0: " choice
        if [[ "$choice" =~ ^[0-9]+$ ]] && (( choice > 0 && choice <= count )); then
            chosen_file="${options[$((choice-1))]}"
        else
            return 1
        fi
    fi

    HORIZON_DIR="$(dirname "$chosen_file")"; HORIZON_EXE="$chosen_file"
    ok "Found executable: $HORIZON_EXE"
    return 0
}

prompt_for_path() {
    warn "Could not locate '$PROGRAM_NAME' automatically."
    while true; do
        read -rp "Enter path to $PROGRAM_NAME or its folder: " input
        input="${input/#\~/$HOME}"
        if is_program_file "$input"; then
            HORIZON_EXE="$input"; HORIZON_DIR="$(dirname "$input")"; return 0
        elif is_program_dir "$input"; then
            HORIZON_DIR="$input"; HORIZON_EXE="$input/$PROGRAM_NAME"; return 0
        else
            err "Invalid path."
            read -rp "Try again? [Y/n]: " retry
            [[ "$retry" =~ ^[Nn]$ ]] && return 1
        fi
    done
}

save_path() {
    mkdir -p "$(dirname "$CONFIG_FILE")"
    printf '%s\n' "$HORIZON_DIR" > "$CONFIG_FILE"
}

locate_launcher() {
    HORIZON_DIR=""; HORIZON_EXE=""
    if [[ -f "$CONFIG_FILE" ]]; then
        local cached; cached="$(cat "$CONFIG_FILE")"
        if is_program_dir "$cached"; then
            HORIZON_DIR="$cached"; HORIZON_EXE="$cached/$PROGRAM_NAME"
        fi
    fi
    if [[ -z "$HORIZON_DIR" ]]; then
        if search_from_root; then save_path; elif prompt_for_path; then save_path; else exit 1; fi
    fi
    
    HORIZON_LOG="$HORIZON_DIR/horizoncli_log.txt"
    if [[ ! -f "$HORIZON_LOG" ]]; then
        echo "=== Horizon CLI Execution Log ===" > "$HORIZON_LOG"
    fi
}

# ─────────────────────────────────────────────────────────────
# Auto-update
# ─────────────────────────────────────────────────────────────
# Returns 0 if $1 == $2, 1 if $1 < $2, 2 if $1 > $2
version_compare() {
    local IFS=.
    local i ver1=($1) ver2=($2)
    for ((i=${#ver1[@]}; i<${#ver2[@]}; i++)); do ver1[i]=0; done
    for ((i=0; i<${#ver1[@]}; i++)); do
        [[ -z ${ver2[i]} ]] && ver2[i]=0
        if ((10#${ver1[i]} > 10#${ver2[i]})); then return 2; fi
        if ((10#${ver1[i]} < 10#${ver2[i]})); then return 1; fi
    done
    return 0
}

update_launcher() {
    local force="${1:-false}"

    if ! command -v curl >/dev/null 2>&1; then
        echo -e "${YELLOW}curl not found – skipping update check.${NC}"
        return 0
    fi

    local remote_ver
    remote_ver=$(curl -sfL "${UPDATE_URL}/version.txt" 2>/dev/null) || {
        echo -e "${YELLOW}Could not fetch remote version. Skipping update check.${NC}"
        return 0
    }
    REMOTE_VERSION="${remote_ver//[[:space:]]/}"

    version_compare "$CLI_VERSION" "$REMOTE_VERSION"
    local cmp=$?

    if [[ "$force" != "true" && $cmp -ge 0 ]]; then
        return 0
    fi

    echo -e "${CYAN}Updating Horizon CLI from ${CLI_VERSION} → ${REMOTE_VERSION}...${NC}"

    local tmpdir
    tmpdir=$(mktemp -d)
    local archive new_bin

    if [[ "${OSTYPE:-}" == "msys" || "${OSTYPE:-}" == "cygwin" || "${OS:-}" == "Windows_NT" ]]; then
        # ── Windows: download zip & extract ──────────────────────
        archive="$tmpdir/horizon-cli-win.zip"
        if ! curl -sfL -o "$archive" "$WINDOWS_ZIP_URL"; then
            echo -e "${RED}Download failed.${NC}"; rm -rf "$tmpdir"; return 1
        fi
        unzip -q "$archive" -d "$tmpdir"
        new_bin="$tmpdir/horizon-launcher.exe"
        if [[ ! -f "$new_bin" ]]; then
            echo -e "${RED}horizon-launcher.exe not found in archive.${NC}"
            rm -rf "$tmpdir"; return 1
        fi

        local old_exe="${HORIZON_EXE}.old"
        [[ -f "$old_exe" ]] && rm -f "$old_exe"
        mv "$HORIZON_EXE" "$old_exe"
        mv "$new_bin" "$HORIZON_EXE"
        ( sleep 5 && rm -f "$old_exe" ) &
    else
        # ── Linux: download tar.gz, extract, replace ELF ─────────
        archive="$tmpdir/horizon-cli-linux.tar.gz"
        if ! curl -sfL -o "$archive" "$LINUX_TAR_URL"; then
            echo -e "${RED}Download failed.${NC}"; rm -rf "$tmpdir"; return 1
        fi
        tar -xzf "$archive" -C "$tmpdir"
        new_bin="$tmpdir/horizon-launcher"
        if [[ ! -f "$new_bin" ]]; then
            echo -e "${RED}horizon-launcher not found in archive.${NC}"
            rm -rf "$tmpdir"; return 1
        fi
        mv "$new_bin" "$HORIZON_EXE"
        chmod +x "$HORIZON_EXE"
    fi

    echo "$REMOTE_VERSION" > "$VERSION_FILE"
    CLI_VERSION="$REMOTE_VERSION"
    echo -e "${GREEN}Update successful.${NC}"
    rm -rf "$tmpdir"
    return 0
}

# ─────────────────────────────────────────────────────────────
# Execution Functions
# ─────────────────────────────────────────────────────────────
run_hz() {
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    echo -e "\n[$timestamp] \$ ./$PROGRAM_NAME $*" >> "$HORIZON_LOG"
    ( cd "$HORIZON_DIR" && "./$PROGRAM_NAME" "$@" 2>&1 | tee -a "$HORIZON_LOG" )
    return ${PIPESTATUS[0]}
}

run_hz_silent() {
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    echo -e "\n[$timestamp] \$ ./$PROGRAM_NAME $*" >> "$HORIZON_LOG"
    local out
    out=$( cd "$HORIZON_DIR" && "./$PROGRAM_NAME" "$@" 2>&1 )
    echo "$out" >> "$HORIZON_LOG"
    echo "$out"
}

# ─────────────────────────────────────────────────────────────
# Version Selection UI (Used for Creating Instances)
# ─────────────────────────────────────────────────────────────
SELECTED_VERSION=""

fetch_and_select_version() {
    local context="${1:-manage}"
    local installed_json all_json
    installed_json=$(run_hz_silent versions --installed --json)
    all_json=$(run_hz_silent versions --json)

    local -a installed_v=()
    local -a available_v=()

    if command -v jq >/dev/null 2>&1; then
        mapfile -t installed_v < <(echo "$installed_json" | jq -r '.installed[]?' 2>/dev/null)
    else
        mapfile -t installed_v < <(echo "$installed_json" | awk -F'"' '/"installed": \[/ { in_arr=1; next } in_arr && /\]/ { in_arr=0 } in_arr { if ($2 != "") print $2 }')
    fi

    if command -v jq >/dev/null 2>&1; then
        mapfile -t available_v < <(echo "$all_json" | jq -r '.[]? | .tag' 2>/dev/null)
    else
        mapfile -t available_v < <(echo "$all_json" | awk -F'"' '
            /"tag":/ { print $4 }
        ')
    fi

    if [[ ${#installed_v[@]} -eq 0 && ${#available_v[@]} -eq 0 ]]; then
        echo -e "${YELLOW}No versions found or failed to parse JSON output.${NC}"
        sleep 2
        return 1
    fi

    local current_category=""
    local search_filter=""
    SELECTED_VERSION=""

    while true; do
        clear_screen
        echo -e "${BOLD}Fetching available Horizon versions...${NC}"

        echo -e "\n${BOLD}${CYAN}--- Installed ---${NC}"
        local -a i_filtered=()
        for v in "${installed_v[@]}"; do
            if [[ -z "$search_filter" || "$v" == *"$search_filter"* ]]; then
                i_filtered+=("$v")
            fi
        done
        if [[ ${#i_filtered[@]} -eq 0 ]]; then
            echo "  (None)"
        else
            for i in "${!i_filtered[@]}"; do
                local tag="${i_filtered[$i]}"
                if [[ "$context" == "create" && "$tag" == native-* ]]; then
                    echo -e "  [$((i+1))] ${DIM}${tag}${NC} (Installed)"
                else
                    echo -e "  [$((i+1))] ${tag} (Installed)"
                fi
            done
        fi

        echo -e "\n${BOLD}--- Available ---${NC}"
        local -a a_filtered=()
        for v in "${available_v[@]}"; do
            if [[ -z "$search_filter" || "$v" == *"$search_filter"* ]]; then
                a_filtered+=("$v")
            fi
        done
        if [[ ${#a_filtered[@]} -eq 0 ]]; then
            echo "  (None)"
        else
            for i in "${!a_filtered[@]}"; do
                local tag="${a_filtered[$i]}"
                if [[ "$context" == "create" && "$tag" == native-* ]]; then
                    echo -e "  [$((i+1))] ${DIM}${tag}${NC} (Available)"
                else
                    echo -e "  [$((i+1))] ${tag} (Available)"
                fi
            done
        fi

        echo "──────────────────────────────────────────────────────────────────"
        if [[ -n "$search_filter" ]]; then
            echo -e "${YELLOW}Active Search: $search_filter${NC}"
        fi
        echo -e "${BOLD}Commands:${NC}"
        echo "  sel installed | sel available"
        echo "  search <term> | clear | Exit"
        
        if [[ -z "$current_category" ]]; then
            echo -en "${BOLD}${CYAN}Select Version> ${NC}"
        else
            echo -en "${BOLD}${CYAN}Select Version (${current_category})> ${NC}"
        fi
        read -r v_cmd
        [[ -z "$v_cmd" ]] && continue

        if [[ "$v_cmd" == "Exit" || "$v_cmd" == "exit" || "$v_cmd" == "0" || "$v_cmd" == "cancel" ]]; then
            SELECTED_VERSION=""
            break
        elif [[ "$v_cmd" =~ ^sel\ (.*) ]]; then
            local cat=$(echo "${BASH_REMATCH[1]}" | tr '[:upper:]' '[:lower:]')
            if [[ "$cat" == "installed" || "$cat" == "install" ]]; then current_category="installed"
            elif [[ "$cat" == "available" ]]; then current_category="available"
            else echo -e "${RED}Invalid category.${NC}"; sleep 1; continue
            fi
            search_filter=""
        elif [[ "$v_cmd" =~ ^search\ (.*) ]]; then
            search_filter="${BASH_REMATCH[1]}"
        elif [[ "$v_cmd" == "clear" ]]; then
            search_filter=""
            current_category=""
        elif [[ -n "$current_category" ]]; then
            local -a target_list=()
            if [[ "$current_category" == "installed" ]]; then target_list=("${i_filtered[@]}");
            elif [[ "$current_category" == "available" ]]; then target_list=("${a_filtered[@]}");
            fi

            if [[ "$v_cmd" =~ ^[0-9]+$ ]]; then
                local idx=$((v_cmd - 1))
                if (( idx >= 0 && idx < ${#target_list[@]} )); then
                    SELECTED_VERSION="${target_list[$idx]}"
                    break
                else
                    echo -e "${RED}Invalid number.${NC}"; sleep 1
                fi
            else
                local found=0
                for item in "${target_list[@]}"; do
                    if [[ "$item" == "$v_cmd" ]]; then
                        SELECTED_VERSION="$item"
                        found=1
                        break
                    fi
                done
                if (( found )); then
                    break
                else
                    echo -e "${RED}Version not found.${NC}"; sleep 1
                fi
            fi
        else
            echo -e "${RED}Please select a category first (e.g., 'sel installed').${NC}"
            sleep 1
        fi
    done
}

# ─────────────────────────────────────────────────────────────
# Create Instance Wizard
# ─────────────────────────────────────────────────────────────
page_create_instance() {
    while true; do
        clear_screen
        echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
        echo -e "${BOLD}${PURPLE}  Create a new instance${NC}"
        echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
        echo "Select instance type:"
        echo -e "  ${GREEN}1)${NC} Horizon (Minecraft rebuilt in Rust, with Horizon mods)"
        echo -e "  ${CYAN}2)${NC} Vanilla (Minecraft as Mojang ships it)"
        echo -e "  ${YELLOW}3)${NC} Modded  (Fabric, Quilt, NeoForge, Forge)"
        echo -e "  ${RED}Exit)${NC} Cancel"
        echo "──────────────────────────────────────────────────────────────────"
        echo -en "${BOLD}${CYAN}type> ${NC}"
        read -r type_choice

        case "$type_choice" in
            1|2|3) ;;
            Exit|exit|0) return 0 ;;
            *) continue ;;
        esac

        echo -en "${BOLD}${CYAN}Instance Name: ${NC}"
        read -r inst_name
        if [[ -z "$inst_name" ]]; then
            echo "Name cannot be empty."
            sleep 1
            continue
        fi

        local args=("instance" "create" "$inst_name")

        if [[ "$type_choice" == "1" ]]; then
            fetch_and_select_version "create"
            clear_screen
        elif [[ "$type_choice" == "2" ]]; then
            echo -en "${BOLD}${CYAN}Minecraft version (default: latest): ${NC}"
            read -r mc_ver
            args+=("--minecraft" "${mc_ver:-latest}")
        elif [[ "$type_choice" == "3" ]]; then
            echo "Select modloader:"
            echo -e "  ${GREEN}1)${NC} Fabric"
            echo -e "  ${CYAN}2)${NC} Quilt"
            echo -e "  ${PURPLE}3)${NC} NeoForge"
            echo -e "  ${YELLOW}4)${NC} Forge"
            echo -en "${BOLD}${CYAN}loader> ${NC}"
            read -r loader_choice
            
            local loader=""
            case "$loader_choice" in
                1) loader="fabric" ;;
                2) loader="quilt" ;;
                3) loader="neoforge" ;;
                4) loader="forge" ;;
            esac

            if [[ -n "$loader" ]]; then
                echo -en "${BOLD}${CYAN}Minecraft version (default: latest): ${NC}"
                read -r mc_ver
                args+=("--minecraft" "${mc_ver:-latest}" "--loader" "$loader")
            else
                echo "Invalid loader."
                sleep 1
                continue
            fi
        fi

        clear_screen
        echo "Creating instance '$inst_name'..."
        run_hz "${args[@]}"
        
        if [[ "$type_choice" == "1" && -n "$SELECTED_VERSION" ]]; then
            echo -e "${CYAN}Installing engine version '$SELECTED_VERSION' (if necessary)...${NC}"
            run_hz install "$SELECTED_VERSION" >/dev/null 2>&1 || true
            
            echo -e "${CYAN}Setting instance '$inst_name' to version '$SELECTED_VERSION'...${NC}"
            run_hz instance version "$inst_name" "$SELECTED_VERSION"
        fi

        echo "──────────────────────────────────────────────────────────"
        read -rp "Press Enter to return to instance list..."
        return 0
    done
}

# ─────────────────────────────────────────────────────────────
# Versions Page (Management)
# ─────────────────────────────────────────────────────────────
page_versions() {
    local installed_json all_json
    local -a installed_v=()
    local -a available_v=()
    local need_fetch=1
    local search_filter=""

    while true; do
        if (( need_fetch )); then
            installed_json=$(run_hz_silent versions --installed --json)
            all_json=$(run_hz_silent versions --json)
            
            installed_v=()
            available_v=()

            if command -v jq >/dev/null 2>&1; then
                mapfile -t installed_v < <(echo "$installed_json" | jq -r '.installed[]?' 2>/dev/null)
                mapfile -t available_v < <(echo "$all_json" | jq -r '.[]? | .tag' 2>/dev/null)
            else
                mapfile -t installed_v < <(echo "$installed_json" | awk -F'"' '/"installed": \[/ { in_arr=1; next } in_arr && /\]/ { in_arr=0 } in_arr { if ($2 != "") print $2 }')
                mapfile -t available_v < <(echo "$all_json" | awk -F'"' '/"tag":/ { print $4 }')
            fi
            need_fetch=0
        fi

        clear_screen
        echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
        echo -e "${BOLD}${PURPLE}  Horizon Versions${NC}"
        echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"

        local -a i_filtered=()
        local -a a_filtered=()

        for v in "${installed_v[@]}"; do
            if [[ -z "$search_filter" || "$v" == *"$search_filter"* ]]; then
                i_filtered+=("$v")
            fi
        done
        for v in "${available_v[@]}"; do
            if [[ -z "$search_filter" || "$v" == *"$search_filter"* ]]; then
                a_filtered+=("$v")
            fi
        done

        echo -e "\n${BOLD}${CYAN}--- Installed ---${NC}"
        if [[ ${#i_filtered[@]} -eq 0 ]]; then
            echo "  (None)"
        else
            for i in "${!i_filtered[@]}"; do
                echo -e "  ${BOLD}[$((i+1))]${NC} ${YELLOW}${i_filtered[$i]}${NC} (Installed)"
            done
        fi

        echo -e "\n${BOLD}${GREEN}--- Available ---${NC}"
        if [[ ${#a_filtered[@]} -eq 0 ]]; then
            echo "  (None)"
        else
            for i in "${!a_filtered[@]}"; do
                echo -e "  ${BOLD}[$((i+1))]${NC} ${YELLOW}${a_filtered[$i]}${NC} (Available)"
            done
        fi

        echo "──────────────────────────────────────────────────────────────────"
        if [[ -n "$search_filter" ]]; then
            echo -e "${YELLOW}Active Search: $search_filter${NC}"
        fi
        echo -e "${BOLD}Commands:${NC}"
        echo -e "  ${CYAN}prepare <id>${NC}     - Prepare an installed version"
        echo -e "  ${RED}remove -i <id>${NC}   - Remove an installed version"
        echo -e "  ${RED}remove -a <id>${NC}   - Remove an available version"
        echo -e "  ${CYAN}search <term>${NC}    - Filter the list"
        echo -e "  ${CYAN}clear${NC}            - Clear search filter"
        echo -e "  ${YELLOW}Exit${NC}             - Return to main menu"
        
        echo -en "${BOLD}${CYAN}Versions> ${NC}"
        read -r v_cmd
        [[ -z "$v_cmd" ]] && continue

        if [[ "$v_cmd" == "Exit" || "$v_cmd" == "exit" || "$v_cmd" == "0" || "$v_cmd" == "cancel" ]]; then
            break
        elif [[ "$v_cmd" == "clear" ]]; then
            search_filter=""
        elif [[ "$v_cmd" =~ ^search\ (.*) ]]; then
            search_filter="${BASH_REMATCH[1]}"
        elif [[ "$v_cmd" =~ ^prepare\ (.*) ]]; then
            local target="${BASH_REMATCH[1]}"
            local resolved=""
            if [[ "$target" =~ ^[0-9]+$ ]]; then
                local idx=$((target - 1))
                if (( idx >= 0 && idx < ${#i_filtered[@]} )); then
                    resolved="${i_filtered[$idx]}"
                elif (( idx >= 0 && idx < ${#a_filtered[@]} )); then
                    resolved="${a_filtered[$idx]}"
                fi
            else
                for item in "${i_filtered[@]}"; do
                    if [[ "$item" == "$target" ]]; then resolved="$item"; break; fi
                done
                if [[ -z "$resolved" ]]; then
                    for item in "${a_filtered[@]}"; do
                        if [[ "$item" == "$target" ]]; then resolved="$item"; break; fi
                    done
                fi
            fi

            if [[ -n "$resolved" ]]; then
                clear_screen
                echo "Preparing version '$resolved'..."
                run_hz prepare --version "$resolved"
                echo "──────────────────────────────────────────────────────────"
                read -rp "Press Enter to return..."
            else
                echo -e "${RED}Version '$target' not found in current list.${NC}"
                sleep 2
            fi
        elif [[ "$v_cmd" =~ ^remove\ (.*) ]]; then
            local cmd_args="${BASH_REMATCH[1]}"
            local target=""
            local type="installed"
            
            if [[ "$cmd_args" == -i\ * ]]; then
                target="${cmd_args#-i }"
            elif [[ "$cmd_args" == --installed\ * ]]; then
                target="${cmd_args#--installed }"
            elif [[ "$cmd_args" == -a\ * ]]; then
                target="${cmd_args#-a }"
                type="available"
            elif [[ "$cmd_args" == --available\ * ]]; then
                target="${cmd_args#--available }"
                type="available"
            else
                target="$cmd_args"
            fi

            local resolved=""
            local -a check_list=()
            if [[ "$type" == "installed" ]]; then check_list=("${i_filtered[@]}"); else check_list=("${a_filtered[@]}"); fi

            if [[ "$target" =~ ^[0-9]+$ ]]; then
                local idx=$((target - 1))
                if (( idx >= 0 && idx < ${#check_list[@]} )); then
                    resolved="${check_list[$idx]}"
                fi
            else
                for item in "${check_list[@]}"; do
                    if [[ "$item" == "$target" ]]; then resolved="$item"; break; fi
                done
            fi

            if [[ -n "$resolved" ]]; then
                clear_screen
                echo "Removing $type version '$resolved'..."
                run_hz remove "$resolved"
                need_fetch=1
                echo "──────────────────────────────────────────────────────────"
                read -rp "Press Enter to return..."
            else
                echo -e "${RED}Version '$target' not found in $type list.${NC}"
                sleep 2
            fi
        else
            echo -e "${RED}Unknown command.${NC}"
            sleep 1
        fi
    done
}

# ─────────────────────────────────────────────────────────────
# Edit Instance Menu
# ─────────────────────────────────────────────────────────────
page_edit_instance() {
    while true; do
        clear_screen
        
        echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
        echo -e "${BOLD}${PURPLE}  Edit Instance: ${WHITE}$SELECTED_INSTANCE${NC}"
        echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
        
        local instance_json
        instance_json=$(run_hz_silent instance list --json 2>/dev/null)
        if command -v jq >/dev/null 2>&1 && [[ -n "$instance_json" && "$instance_json" != *"error"* ]]; then
            local inst_info
            inst_info=$(echo "$instance_json" | jq -r ".[] | select(.name == \"$SELECTED_INSTANCE\" or .id == \"$SELECTED_INSTANCE\")" 2>/dev/null)
            if [[ -n "$inst_info" && "$inst_info" != "null" ]]; then
                echo -e "${BOLD}Current Instance Details (${SELECTED_INSTANCE}):${NC}"
                echo "$inst_info" | jq -r 'to_entries[] | "  \(.key): \(.value)"' | while read -r line; do
                    echo -e "  ${CYAN}${line}${NC}"
                done
                echo ""
            fi
        fi

        echo "──────────────────────────────────────────────────────────────────"
        echo -e "${BOLD}Instance Options:${NC}"
        echo -e "  ${CYAN}1)${NC} Rename Instance"
        echo -e "  ${CYAN}2)${NC} Change Group"
        echo -e "  ${CYAN}3)${NC} Change Icon"
        echo -e "  ${CYAN}4)${NC} Change Version"
        echo -e "  ${CYAN}5)${NC} Edit Launch Commands"
        echo -e "  ${CYAN}6)${NC} Edit Java Arguments"
        echo -e "  ${CYAN}7)${NC} Make Default (Select)"
        echo -e "  ${CYAN}8)${NC} Edit instances.json (Raw)"
        echo -e "  ${RED}Exit)${NC} Cancel"
        echo "──────────────────────────────────────────────────────────────────"
        
        echo -en "${BOLD}${CYAN}edit> ${NC}"
        read -r e_cmd
        [[ -z "$e_cmd" ]] && continue

        case "$e_cmd" in
            1)
                echo -en "${BOLD}${CYAN}New Name: ${NC}"
                read -r new_name
                if [[ -n "$new_name" ]]; then
                    run_hz instance rename "$SELECTED_INSTANCE" "$new_name"
                    SELECTED_INSTANCE="$new_name"
                fi
                read -rp "Press Enter to continue..."
                ;;
            2)
                echo -en "${BOLD}${CYAN}Group Name (leave empty to clear): ${NC}"
                read -r group_name
                run_hz instance group "$SELECTED_INSTANCE" "$group_name"
                read -rp "Press Enter to continue..."
                ;;
            3)
                echo -en "${BOLD}${CYAN}Icon Path (leave empty to clear): ${NC}"
                read -r icon_path
                run_hz instance icon "$SELECTED_INSTANCE" "$icon_path"
                read -rp "Press Enter to continue..."
                ;;
            4)
                fetch_and_select_version "manage"
                if [[ -n "$SELECTED_VERSION" ]]; then
                    run_hz instance version "$SELECTED_INSTANCE" "$SELECTED_VERSION"
                fi
                read -rp "Press Enter to continue..."
                ;;
            5)
                echo -en "${BOLD}${CYAN}Launch Command (e.g. --width 1920 --height 1080): ${NC}"
                read -r launch_cmd
                run_hz instance launch "$SELECTED_INSTANCE" $launch_cmd
                read -rp "Press Enter to continue..."
                ;;
            6)
                echo -en "${BOLD}${CYAN}Java Arguments (e.g. -Xmx4G -Xms2G): ${NC}"
                read -r java_args
                run_hz instance java "$SELECTED_INSTANCE" $java_args
                read -rp "Press Enter to continue..."
                ;;
            7)
                run_hz instance select "$SELECTED_INSTANCE"
                read -rp "Press Enter to continue..."
                ;;
            8)
                local config_file="$HOME/.local/share/horizon-launcher/instances.json"
                if [[ -f "$config_file" ]]; then
                    clear_screen
                    echo "Opening $config_file in editor..."
                    sleep 1
                    "${EDITOR:-nano}" "$config_file"
                else
                    echo -e "${RED}instances.json not found at $config_file${NC}"
                    read -rp "Press Enter to return..."
                fi
                ;;
            Exit|exit|0)
                return
                ;;
            *)
                echo -e "${RED}Invalid option.${NC}"
                sleep 1
                ;;
        esac
    done
}

# ─────────────────────────────────────────────────────────────
# Instance Menu
# ─────────────────────────────────────────────────────────────
page_instance_menu() {
    while true; do
        clear_screen
        echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
        echo -e "${BOLD}${PURPLE}  Instance: ${WHITE}$SELECTED_INSTANCE${NC}"
        echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
        echo -e "${BOLD}Options (Type the command or shortcut):${NC}"
        echo -e "  ${GREEN}launch (l)${NC}       - Start the game"
        
        if [[ "$IS_JAVA_INSTANCE" == "true" ]]; then
            echo -e "  ${DIM}prepare (p)      - (Not available for Java)${NC}"
        else
            echo -e "  ${CYAN}prepare (p)${NC}      - Prepare instance resources (using Vanilla 26.3)"
        fi
        
        echo -e "  ${CYAN}edit (e)${NC}         - Edit instance settings"
        echo -e "  ${CYAN}duplicate (d)${NC}    - Duplicate this instance"
        echo -e "  ${CYAN}open (o)${NC}         - Open instance folder"
        echo -e "  ${CYAN}export (x)${NC}       - Export this instance"
        echo -e "  ${CYAN}shortcut (s)${NC}     - Create a desktop shortcut"
        echo -e "  ${RED}delete (del)${NC}     - Delete this instance"
        echo -e "  ${YELLOW}Exit (e)${NC}         - Return to main menu"
        echo "──────────────────────────────────────────────────────────────────"
        echo -e "${BOLD}Tabs:${NC}"
        
        if [[ "$IS_JAVA_INSTANCE" == "true" ]]; then
            echo -e "  ${DIM}1) Installed mods${NC}"
        else
            echo -e "  ${CYAN}1) Installed mods${NC}"
        fi
        
        echo -e "  ${CYAN}2) Worlds${NC}"
        echo -e "  ${CYAN}3) Saved servers${NC}"
        echo -e "  ${CYAN}4) Resource packs${NC}"
        echo -e "  ${CYAN}5) Shaders${NC}"
        echo -e "  ${CYAN}6) Screenshots${NC}"
        echo -e "  ${CYAN}7) Log${NC}"
        echo "──────────────────────────────────────────────────────────────────"
        
        echo -en "${BOLD}${CYAN}[$SELECTED_INSTANCE]> ${NC}"
        read -r cmd
        [[ -z "$cmd" ]] && continue

        case "$cmd" in
            launch|l)
                clear_screen
                echo "Launching $SELECTED_INSTANCE..."
                run_hz play --instance "$SELECTED_INSTANCE"
                clear_screen
                read -rp "Game exited. Press Enter to return to the menu..."
                ;;
            prepare|p)
                if [[ "$IS_JAVA_INSTANCE" == "true" ]]; then echo "Not available for Java instances."; sleep 1; continue; fi
                clear_screen
                echo -e "${BOLD}Prepare Instance: $SELECTED_INSTANCE${NC}"
                
                local java_inst_id="vanilla-26-3"
                local inst_output
                inst_output=$(run_hz_silent instance list)
                
                if [[ "$inst_output" != *"($java_inst_id)"* ]]; then
                    echo -e "${YELLOW}Vanilla 26.3 (Java) instance not found. Creating it now...${NC}"
                    run_hz instance create "Vanilla 26.3" --minecraft "26.3"
                    echo -e "${GREEN}Instance created successfully.${NC}"
                else
                    echo -e "${GREEN}Found existing Vanilla 26.3 (Java) instance.${NC}"
                fi
                
                local java_path="$HOME/.local/share/horizon/instances/$java_inst_id"
                
                local inst_line=$(echo "$inst_output" | grep -F "($SELECTED_INSTANCE)")
                local inst_version=$(echo "$inst_line" | awk '{for(i=1;i<=NF;i++) if ($i ~ /^(v[0-9]+\.|nightly-|native-)/) {print $i; break}}')

                if [[ -d "$java_path" ]]; then
                    echo -e "${CYAN}Preparing engine assets using assets from $java_path...${NC}"
                    if [[ -n "$inst_version" ]]; then
                        run_hz prepare --version "$inst_version" --minecraft "$java_path"
                    else
                        run_hz prepare --minecraft "$java_path"
                    fi
                else
                    echo -e "${RED}Warning: Instance folder at $java_path not found. Falling back to Mojang download.${NC}"
                    if [[ -n "$inst_version" ]]; then
                        run_hz prepare --version "$inst_version" --download
                    else
                        run_hz prepare --download
                    fi
                fi
                
                echo "──────────────────────────────────────────────────────────"
                read -rp "Press Enter to return to the menu..."
                ;;
            edit|e)
                page_edit_instance
                ;;
            duplicate|d)
                echo -en "${BOLD}${CYAN}Enter new name for duplicate: ${NC}"
                read -r new_name
                if [[ -n "$new_name" ]]; then
                    echo -e "${CYAN}Duplicating...${NC}"
                    run_hz instance create "$new_name" --copy "$SELECTED_INSTANCE"
                    echo "──────────────────────────────────────────────────────────"
                    read -rp "Press Enter to return..."
                fi
                ;;
            open|o)
                if [[ -d "$SELECTED_PATH" ]]; then
                    xdg-open "$SELECTED_PATH" &>/dev/null || echo "Folder: $SELECTED_PATH"
                else
                    echo -e "${RED}Folder not found: $SELECTED_PATH${NC}"
                fi
                sleep 1
                ;;
            export|x)
                while true; do
                    clear_screen
                    echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
                    echo -e "${BOLD}${PURPLE}  Export Instance: $SELECTED_INSTANCE${NC}"
                    echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
                    echo "Select export format:"
                    echo -e "  ${CYAN}1)${NC} Modrinth Pack (.mrpack) — for sharing on Modrinth"
                    echo -e "  ${CYAN}2)${NC} Zip Archive (.zip)      — plain archive of the instance folder"
                    echo -e "  ${RED}Exit)${NC} Cancel"
                    echo -en "${BOLD}${CYAN}format> ${NC}"
                    read -r format_choice

                    local format=""
                    local ext=""
                    local filter_label=""
                    local filter_pattern=""
                    case "$format_choice" in
                        1) format="mrpack"; ext=".mrpack"; filter_label="Modrinth Pack (*.mrpack)"; filter_pattern="*.mrpack" ;;
                        2) format="zip";    ext=".zip";    filter_label="Zip Archive (*.zip)";       filter_pattern="*.zip" ;;
                        Exit|exit|0) echo "Cancelled."; sleep 1; break ;;
                        *) echo "Invalid choice."; sleep 1; continue ;;
                    esac

                    local start_dir="$HOME"
                    if [[ -d "$HOME/Downloads" ]]; then
                        start_dir="$HOME/Downloads"
                    elif [[ -n "${XDG_DOWNLOAD_DIR:-}" && -d "$XDG_DOWNLOAD_DIR" ]]; then
                        start_dir="$XDG_DOWNLOAD_DIR"
                    fi
                    local safe_name="${SELECTED_INSTANCE//[^A-Za-z0-9._-]/_}"
                    local default_out="${safe_name}${ext}"

                    echo -e "${CYAN}Opening file dialog — choose where to save...${NC}"
                    local out_file
                    out_file="$(gui_save_file "$default_out" "Export $SELECTED_INSTANCE" "$start_dir" "$filter_label" "$filter_pattern")"

                    if [[ -z "$out_file" ]]; then
                        echo -e "${YELLOW}Export cancelled.${NC}"
                        read -rp "Try a different format? [y/N]: " retry
                        if [[ "$retry" =~ ^[Yy]$ ]]; then
                            continue
                        else
                            break
                        fi
                    fi

                    if [[ "$out_file" != *"$ext" ]]; then
                        case "$out_file" in
                            *.zip|*.mrpack) out_file="${out_file%.*}${ext}" ;;
                            *)              out_file="${out_file}${ext}" ;;
                        esac
                    fi

                    echo -e "${CYAN}Exporting $SELECTED_INSTANCE → $out_file (format: $format)...${NC}"
                    run_hz instance export "$SELECTED_INSTANCE" --format "$format" --out "$out_file"
                    echo "──────────────────────────────────────────────────────────"
                    read -rp "Press Enter to return..."
                    break
                done
                ;;
            shortcut|s)
                local desktop_file="$HOME/Desktop/$SELECTED_INSTANCE.desktop"
                if [[ -d "$HOME/Desktop" ]]; then
                    cat <<EOF > "$desktop_file"
[Desktop Entry]
Type=Application
Name=$SELECTED_INSTANCE
Exec=$HORIZON_EXE play --instance $SELECTED_INSTANCE
Terminal=false
EOF
                    chmod +x "$desktop_file"
                    echo -e "${GREEN}Shortcut created at $desktop_file${NC}"
                else
                    echo -e "${RED}Desktop folder not found.${NC}"
                fi
                read -rp "Press Enter to return..."
                ;;
            delete|del|rm)
                echo -en "${BOLD}${RED}Are you sure you want to delete $SELECTED_INSTANCE? [y/N]: ${NC}"
                read -r confirm
                if [[ "$confirm" =~ ^[Yy]$ ]]; then
                    run_hz instance delete "$SELECTED_INSTANCE"
                    echo -e "${GREEN}Instance deleted.${NC}"
                    read -rp "Press Enter to return to list..."
                    return 0
                fi
                ;;
            Exit|exit|0)
                return 0
                ;;
            1|mods)
                if [[ "$IS_JAVA_INSTANCE" == "true" ]]; then echo "Not available for Java instances."; sleep 1; continue; fi
                while true; do
                    clear_screen
                    echo -e "${BOLD}── Installed Mods (${SELECTED_INSTANCE}) ──${NC}"
                    
                    local mods_output
                    mods_output=$(run_hz_silent mods list --instance "$SELECTED_INSTANCE")
                    
                    local -a mod_lines=()
                    local -a mod_slugs=()
                    
                    while IFS= read -r line; do
                        if [[ -n "$line" && ! "$line" =~ ^[[:space:]] && "$line" != "No mods"* && "$line" != "error"* ]]; then
                            mod_lines+=("$line")
                        fi
                    done <<< "$mods_output"
                    
                    if [[ ${#mod_lines[@]} -eq 0 ]]; then
                        echo "  (No mods installed)"
                    else
                        for i in "${!mod_lines[@]}"; do
                            local mod_line="${mod_lines[$i]}"
                            local slug=""
                            if [[ "$mod_line" == *"("*")"* ]]; then
                                local tmp="${mod_line#*(}"
                                slug="${tmp%%)*}"
                            else
                                slug=$(echo "$mod_line" | awk '{print $1}')
                            fi
                            mod_slugs+=("$slug")
                            echo -e "  ${BOLD}[$((i+1))]${NC} $mod_line"
                        done
                    fi
                    
                    local -a local_files=()
                    if [[ -d "$SELECTED_PATH" ]]; then
                        while IFS= read -r file; do
                            local rel_path="${file#$SELECTED_PATH/}"
                            local_files+=("$rel_path")
                        done < <(find "$SELECTED_PATH" -type f \( -name "*.hmod" -o -name "*.hnmod" -o -name "*.jar" -o -name "*.wasm" \) 2>/dev/null)
                    fi
                    
                    if [[ ${#local_files[@]} -gt 0 ]]; then
                        echo -e "\n${YELLOW}Files in instance folder:${NC}"
                        for f in "${local_files[@]}"; do
                            if [[ "$mods_output" != *"$f"* ]]; then
                                echo -e "  ${GREEN}$f${NC}"
                            fi
                        done
                    fi
                    echo ""
                    
                    echo "──────────────────────────────────────────────────────────────────"
                    echo -e "${BOLD}Commands:${NC}"
                    echo -e "  ${CYAN}check (c)${NC}     - Check for updates for all mods"
                    echo -e "  ${CYAN}update all (ua)${NC}- Update all mods"
                    echo -e "  ${CYAN}update <id>${NC}   - Update a specific mod"
                    echo -e "  ${RED}remove <id>${NC}   - Remove a mod"
                    echo -e "  ${PURPLE}build${NC}         - Compile native mods against a specific version"
                    echo -e "  ${PURPLE}rebuild (r)${NC}   - Compile native mods against current version"
                    echo -e "  ${YELLOW}Exit${NC}          - Return to instance menu"
                    
                    echo -en "${BOLD}${CYAN}mods> ${NC}"
                    read -r m_cmd
                    [[ -z "$m_cmd" ]] && continue

                    case "$m_cmd" in
                        Exit|exit|q|0) break ;;
                        check|c)
                            echo -e "${YELLOW}Checking for updates...${NC}"
                            run_hz mods update --check --instance "$SELECTED_INSTANCE"
                            read -rp "Press Enter to continue..."
                            ;;
                        update\ all|ua)
                            echo -e "${YELLOW}Updating all mods...${NC}"
                            echo -en "${BOLD}${CYAN}Proceed with update? [y/N]: ${NC}"
                            read -r u_confirm
                            if [[ "$u_confirm" =~ ^[Yy]$ ]]; then
                                run_hz mods update --instance "$SELECTED_INSTANCE"
                            fi
                            read -rp "Press Enter to continue..."
                            ;;
                        update\ *)
                            local target="${m_cmd#update }"
                            local resolved=""
                            if [[ "$target" =~ ^[0-9]+$ ]]; then
                                local idx=$((target - 1))
                                if (( idx >= 0 && idx < ${#mod_slugs[@]} )); then
                                    resolved="${mod_slugs[$idx]}"
                                fi
                            else
                                resolved="$target"
                            fi
                            if [[ -n "$resolved" ]]; then
                                echo "Updating mod '$resolved'..."
                                run_hz mods update "$resolved" --instance "$SELECTED_INSTANCE"
                            else
                                echo -e "${RED}Invalid mod ID.${NC}"
                            fi
                            read -rp "Press Enter to continue..."
                            ;;
                        remove\ *)
                            local target="${m_cmd#remove }"
                            local resolved=""
                            if [[ "$target" =~ ^[0-9]+$ ]]; then
                                local idx=$((target - 1))
                                if (( idx >= 0 && idx < ${#mod_slugs[@]} )); then
                                    resolved="${mod_slugs[$idx]}"
                                fi
                            else
                                resolved="$target"
                            fi
                            if [[ -n "$resolved" ]]; then
                                echo "Removing mod '$resolved'..."
                                run_hz mods remove "$resolved" --instance "$SELECTED_INSTANCE"
                            else
                                echo -e "${RED}Invalid mod ID.${NC}"
                            fi
                            read -rp "Press Enter to continue..."
                            ;;
                        build)
                            clear_screen
                            echo -e "${BOLD}Build Options for $SELECTED_INSTANCE:${NC}"
                            echo -e "  ${CYAN}1)${NC} Build on current installed version"
                            echo -e "  ${CYAN}2)${NC} Build on a specific installed version"
                            echo -e "  ${RED}Exit)${NC} Cancel"
                            echo -en "${BOLD}${CYAN}choice> ${NC}"
                            read -r b_opt
                            
                            if [[ "$b_opt" == "Exit" || "$b_opt" == "exit" || "$b_opt" == "0" ]]; then continue; fi
                            
                            local b_args=("native-build" "--instance" "$SELECTED_INSTANCE" "--trust-native-code")
                            
                            if [[ "$b_opt" == "2" ]]; then
                                echo -e "\n${CYAN}Installed base versions:${NC}"
                                run_hz_silent versions --installed --json | jq -r '.installed[]' | grep -v native- | nl -w2 -s') '
                                echo -en "${BOLD}${CYAN}Enter base version tag: ${NC}"
                                read -r base_tag
                                b_args+=("--version" "$base_tag")
                            fi
                            
                            echo -e "${CYAN}Building native mods...${NC}"
                            local build_out
                            build_out=$(run_hz "${b_args[@]}")
                            echo "$build_out"
                            
                            local new_native_tag=$(echo "$build_out" | grep -oP 'native-[a-zA-Z0-9-]+' | head -n 1)
                            if [[ -n "$new_native_tag" ]]; then
                                echo -e "${CYAN}Setting instance '$SELECTED_INSTANCE' to use the new build '$new_native_tag'...${NC}"
                                run_hz instance version "$SELECTED_INSTANCE" "$new_native_tag"
                                echo -e "${GREEN}Successfully built and selected native version '$new_native_tag'.${NC}"
                            else
                                echo -e "${YELLOW}Build finished. (Launcher should have auto-selected the new version)${NC}"
                            fi
                            read -rp "Press Enter to continue..."
                            ;;
                        rebuild|r)
                            clear_screen
                            echo -e "${CYAN}Rebuilding native mods for current version...${NC}"
                            local b_args=("native-build" "--instance" "$SELECTED_INSTANCE" "--trust-native-code")
                            
                            echo -e "${CYAN}Building native mods...${NC}"
                            local build_out
                            build_out=$(run_hz "${b_args[@]}")
                            echo "$build_out"
                            
                            local new_native_tag=$(echo "$build_out" | grep -oP 'native-[a-zA-Z0-9-]+' | head -n 1)
                            if [[ -n "$new_native_tag" ]]; then
                                echo -e "${CYAN}Setting instance '$SELECTED_INSTANCE' to use the new build '$new_native_tag'...${NC}"
                                run_hz instance version "$SELECTED_INSTANCE" "$new_native_tag"
                                echo -e "${GREEN}Successfully built and selected native version '$new_native_tag'.${NC}"
                            else
                                echo -e "${YELLOW}Build finished. (Launcher should have auto-selected the new version)${NC}"
                            fi
                            read -rp "Press Enter to continue..."
                            ;;
                        *)
                            echo -e "${RED}Unknown command.${NC}"
                            sleep 1
                            ;;
                    esac
                done
                ;;
            2|worlds)
                clear_screen; echo -e "${BOLD}── Worlds ──${NC}"; run_hz worlds list --instance "$SELECTED_INSTANCE"
                echo ""; read -rp "Press Enter to return..."
                ;;
            3|servers)
                clear_screen; echo -e "${BOLD}── Saved Servers ──${NC}"; run_hz multiplayer list --instance "$SELECTED_INSTANCE"
                echo ""; read -rp "Press Enter to return..."
                ;;
            4|packs)
                clear_screen; echo -e "${BOLD}── Resource Packs ──${NC}"; run_hz packs list --instance "$SELECTED_INSTANCE"
                echo ""; read -rp "Press Enter to return..."
                ;;
            5|shaders)
                clear_screen; echo -e "${BOLD}── Shaders ──${NC}"; run_hz packs list --instance "$SELECTED_INSTANCE"
                echo ""; read -rp "Press Enter to return..."
                ;;
            6|screenshots)
                clear_screen; echo -e "${BOLD}── Screenshots ──${NC}"; run_hz screenshots list --instance "$SELECTED_INSTANCE"
                echo ""; read -rp "Press Enter to return..."
                ;;
            7|log)
                clear_screen; echo -e "${BOLD}── Log ──${NC}"; run_hz logs "$SELECTED_INSTANCE" 2>/dev/null || run_hz logs
                echo ""; read -rp "Press Enter to return..."
                ;;
            *)
                echo "Unknown command."
                sleep 1
                ;;
        esac
    done
}

page_instances() {
    while true; do
        clear_screen
        echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
        echo -e "${BOLD}${PURPLE}  Horizon Launcher - Instances${NC}"
        echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
        
        local instances_raw
        instances_raw=$(run_hz_silent instance list || run_hz_silent instance)
        
        local -a display_lines=()
        local -a inst_ids=()
        local -a inst_paths=()
        local -a inst_java=()
        
        while IFS= read -r line; do
            [[ -z "$line" ]] && continue
            
            if [[ ! "$line" =~ ^[[:space:]]+/ ]]; then
                display_lines+=("$line")
                if [[ "$line" == *"[Java]"* ]] || [[ "$line" == *"Java Edition"* ]]; then
                    inst_java+=("true")
                else
                    inst_java+=("false")
                fi
            else
                local p="${line#"${line%%[![:space:]]*}"}"
                inst_paths+=("$p")
                inst_ids+=("$(basename "$p")")
            fi
        done <<< "$instances_raw"

        if [[ ${#display_lines[@]} -eq 0 ]]; then
            echo "No instances found."
        else
            for i in "${!display_lines[@]}"; do
                local line="${display_lines[$i]}"
                line="${line#"${line%%[![:space:]]*}"}"
                echo -e "  ${BOLD}${CYAN}$((i+1)))${NC} $line"
            done
        fi
        
        echo ""
        echo -e "Type '${CYAN}sel <number>${NC}' or '${CYAN}sel <instance_name>${NC}' to select an instance."
        echo -e "Type '${CYAN}create${NC}' to open the Create Instance wizard."
        echo -e "Type ${YELLOW}Exit${NC} to log out and return to Login Screen."
        echo "──────────────────────────────────────────────────────────────────"
        
        echo -en "${BOLD}${CYAN}instances> ${NC}"
        read -r cmd
        [[ -z "$cmd" ]] && continue
        
        if [[ "$cmd" == "Exit" || "$cmd" == "exit" || "$cmd" == "0" ]]; then
            return 0
        elif [[ "$cmd" == "create" ]]; then
            page_create_instance
        elif [[ "$cmd" =~ ^sel\ (.*) ]]; then
            select_instance "${BASH_REMATCH[1]}" "${inst_ids[@]}" "${inst_paths[@]}" "${inst_java[@]}"
        elif [[ "$cmd" =~ ^[0-9]+$ ]]; then
            select_instance "$cmd" "${inst_ids[@]}" "${inst_paths[@]}" "${inst_java[@]}"
        else
            echo -e "${RED}Unknown command. Use 'sel <number>', 'create', or 'Exit'.${NC}"
            sleep 1
        fi
    done
}

select_instance() {
    local target="$1"
    shift
    local total=$#
    local num_items=$((total / 3))
    
    local -a ids=("${@:1:num_items}")
    local -a paths=("${@:num_items+1:num_items}")
    local -a javas=("${@:num_items*2+1:num_items}")
    local selected_idx=-1
    
    if [[ "$target" =~ ^[0-9]+$ ]] && (( target >= 1 && target <= ${#ids[@]} )); then
        selected_idx=$((target-1))
    else
        for i in "${!ids[@]}"; do
            if [[ "${ids[$i]}" == "$target" ]]; then
                selected_idx=$i
                break
            fi
        done
    fi

    if (( selected_idx != -1 )); then
        SELECTED_INSTANCE="${ids[$selected_idx]}"
        SELECTED_PATH="${paths[$selected_idx]}"
        IS_JAVA_INSTANCE="${javas[$selected_idx]}"
        page_instance_menu
    else
        echo -e "${RED}Instance '$target' not found.${NC}"
        sleep 2
    fi
}

# ─────────────────────────────────────────────────────────────
# Server List Menu
# ─────────────────────────────────────────────────────────────
page_servers() {
    while true; do
        clear_screen
        echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
        echo -e "${BOLD}${PURPLE}  Horizon Launcher - Servers${NC}"
        echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"

        local servers_json
        servers_json=$(run_hz_silent servers list --json 2>/dev/null)

        local -a srv_names=()
        local -a srv_running=()
        local parsed=false

        if command -v jq >/dev/null 2>&1 && [[ -n "$servers_json" && "$servers_json" != *"error"* ]]; then
            while IFS= read -r line; do
                local name=$(echo "$line" | jq -r '.name')
                local running=$(echo "$line" | jq -r '.running')
                srv_names+=("$name")
                srv_running+=("$running")
            done < <(echo "$servers_json" | jq -c '.[]')
            parsed=true
        fi

        if [[ "$parsed" == "true" && ${#srv_names[@]} -gt 0 ]]; then
            for i in "${!srv_names[@]}"; do
                if [[ "${srv_running[$i]}" == "true" ]]; then
                    echo -e "  ${BOLD}${CYAN}$((i+1)))${NC} ${srv_names[$i]} ${GREEN}[Running]${NC}"
                else
                    echo -e "  ${BOLD}${CYAN}$((i+1)))${NC} ${srv_names[$i]} ${RED}[Stopped]${NC}"
                fi
            done
        else
            echo "Fetching servers..."
            local raw_out
            raw_out=$(run_hz_silent servers list || run_hz_silent servers)
            echo "$raw_out"
            if [[ -z "$raw_out" ]]; then
                echo "No servers found."
            fi
        fi

        echo ""
        echo -e "Type '${CYAN}sel <number>${NC}' or '${CYAN}sel <name>${NC}' to select a server."
        echo -e "Type '${CYAN}create${NC}' to open the Create Server wizard."
        echo -e "Type ${YELLOW}Exit${NC} to return to Main Menu."
        echo "──────────────────────────────────────────────────────────────────"

        echo -en "${BOLD}${CYAN}servers> ${NC}"
        read -r cmd
        [[ -z "$cmd" ]] && continue

        if [[ "$cmd" == "Exit" || "$cmd" == "exit" || "$cmd" == "0" ]]; then
            return 0
        elif [[ "$cmd" == "create" ]]; then
            page_create_server
        elif [[ "$cmd" =~ ^sel\ (.*) ]]; then
            local target="${BASH_REMATCH[1]}"
            local idx=-1
            if [[ "$target" =~ ^[0-9]+$ ]] && (( target >= 1 && target <= ${#srv_names[@]} )); then
                idx=$((target-1))
            else
                for i in "${!srv_names[@]}"; do
                    if [[ "${srv_names[$i]}" == "$target" ]]; then idx=$i; break; fi
                done
            fi
            if (( idx != -1 )); then
                SELECTED_SERVER="${srv_names[$idx]}"
                page_server_menu
            else
                echo "Server not found."
                sleep 2
            fi
        elif [[ "$cmd" =~ ^[0-9]+$ ]] && (( cmd >= 1 && cmd <= ${#srv_names[@]} )); then
            local idx=$((cmd-1))
            SELECTED_SERVER="${srv_names[$idx]}"
            page_server_menu
        else
            echo "Unknown command."
            sleep 1
        fi
    done
}

# ─────────────────────────────────────────────────────────────
# Server Detail Menu
# ─────────────────────────────────────────────────────────────
page_server_menu() {
    while true; do
        clear_screen
        
        local srv_json=$(run_hz_silent servers list --json 2>/dev/null)
        local is_running="false"
        if command -v jq >/dev/null 2>&1 && [[ -n "$srv_json" && "$srv_json" != *"error"* ]]; then
            local phase=$(echo "$srv_json" | jq -r ".[] | select(.name == \"$SELECTED_SERVER\") | .phase")
            if [[ "$phase" == "running" ]]; then
                is_running="true"
            fi
        fi

        echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
        echo -e "${BOLD}${PURPLE}  Server: ${WHITE}$SELECTED_SERVER${NC} $(if [[ "$is_running" == "true" ]]; then echo -e "${GREEN}[Running]${NC}"; else echo -e "${RED}[Stopped]${NC}"; fi)"
        echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
        echo -e "${BOLD}Lifecycle:${NC}"
        echo -e "  ${CYAN}console${NC}       - Start in a new terminal (closing stops)"
        echo -e "  ${GREEN}start${NC}         - Start in the background"
        echo -e "  ${RED}stop${NC}          - Stop the server"
        echo -e "  ${YELLOW}restart${NC}       - Restart the server"
        echo ""
        echo -e "${BOLD}Info & Console:${NC}"
        echo -e "  ${CYAN}status${NC}        - Show server status (TPS, players, RAM)"
        echo -e "  ${CYAN}cmd${NC}           - Send a single console command"
        echo -e "  ${CYAN}logs${NC}          - View logs"
        echo -e "  ${CYAN}logs -f${NC}       - Follow logs"
        echo -e "  ${CYAN}players${NC}       - List online players"
        echo ""
        echo -e "${BOLD}Player Management:${NC}"
        echo -e "  ${CYAN}op${NC} / ${CYAN}deop${NC}       - Grant/revoke operator status"
        echo -e "  ${CYAN}whitelist${NC}     - Manage whitelist (on/off/list/add/remove)"
        echo -e "  ${RED}kick${NC} / ${RED}ban${NC}        - Kick or ban a player"
        echo -e "  ${GREEN}pardon${NC}        - Pardon a banned player"
        echo -e "  ${RED}ban-ip${NC} / ${GREEN}pardon-ip${NC} - IP ban management"
        echo ""
        echo -e "${BOLD}Backups:${NC}"
        echo -e "  ${CYAN}backup${NC}        - Create a backup"
        echo -e "  ${CYAN}backups${NC}       - List backups"
        echo -e "  ${GREEN}restore${NC}       - Restore from a backup"
        echo ""
        echo -e "${BOLD}Config & Management:${NC}"
        echo -e "  ${CYAN}config${NC}        - View server config"
        echo -e "  ${CYAN}config set${NC}    - Set a config value"
        echo -e "  ${CYAN}panel${NC}         - Get a web panel login link"
        echo -e "  ${CYAN}update${NC}        - Update to latest release"
        echo -e "  ${YELLOW}rollback${NC}      - Roll back to previous release"
        echo -e "  ${CYAN}init${NC}          - Initialize server files"
        echo -e "  ${CYAN}service install${NC}- Start with computer boot"
        echo -e "  ${CYAN}setup${NC}         - Setup assets for servers"
        echo ""
        echo -e "${BOLD}Other:${NC}"
        echo -e "  ${RED}delete${NC}        - Delete server completely (removes files)"
        echo -e "  ${YELLOW}forget${NC}        - Remove from list (folder stays)"
        echo -e "  ${YELLOW}Exit${NC}          - Return to server list"
        echo "──────────────────────────────────────────────────────────────────"
        echo -e "${DIM}Full docs: https://playhorizon.dev/docs/hosting (section 5)${NC}"
        echo -en "${BOLD}${CYAN}[$SELECTED_SERVER]> ${NC}"
        read -r cmd
        [[ -z "$cmd" ]] && continue

        case "$cmd" in
            console)
                if [[ "$is_running" == "true" ]]; then
                    echo -e "${RED}Server is already running in the background!${NC}"
                    echo -e "Use 'cmd' to send commands, or 'logs -f' to view console output."
                    read -rp "Press Enter to return..."
                    continue
                fi
                clear_screen
                echo "Opening server in a new terminal window..."
                
                local srv_script="/tmp/horizon_srv_${SELECTED_SERVER//[^A-Za-z0-9._-]/_}.sh"
                cat <<EOF > "$srv_script"
#!/usr/bin/env bash
cd "$HORIZON_DIR"
echo "Starting $SELECTED_SERVER..."
./$PROGRAM_NAME servers run "$SELECTED_SERVER" -- run
echo ""
echo "Server stopped or terminal closed. Press Enter to close..."
read -r
EOF
                chmod +x "$srv_script"

                local term=""
                for t in "${TERMINAL:-}" kitty alacritty foot wezterm konsole gnome-terminal xfce4-terminal xterm; do
                    if command -v "$t" >/dev/null 2>&1; then term="$t"; break; fi
                done

                if [[ -z "$term" ]]; then
                    echo -e "${RED}No terminal emulator found. Falling back to background.${NC}"
                    run_hz servers run "$SELECTED_SERVER" -- start
                else
                    case "$term" in
                        kitty) kitty --title "Server: $SELECTED_SERVER" "$srv_script" & ;;
                        alacritty) alacritty --title "Server: $SELECTED_SERVER" -e "$srv_script" & ;;
                        foot) foot "$srv_script" & ;;
                        wezterm) wezterm start -- "$srv_script" & ;;
                        konsole) konsole -e "$srv_script" & ;;
                        gnome-terminal) gnome-terminal --title="Server: $SELECTED_SERVER" -- "$srv_script" & ;;
                        xfce4-terminal) xfce4-terminal --title="Server: $SELECTED_SERVER" -e "$srv_script" & ;;
                        xterm) xterm -T "Server: $SELECTED_SERVER" -e "$srv_script" & ;;
                        *) $term -e "$srv_script" & ;;
                    esac
                    echo "Terminal launched."
                fi
                sleep 2
                ;;
            start)
                if [[ "$is_running" == "true" ]]; then
                    echo -e "${YELLOW}Server is already running.${NC}"
                    read -rp "Press Enter to return..."
                    continue
                fi
                clear_screen
                echo "Starting $SELECTED_SERVER in background..."
                run_hz servers run "$SELECTED_SERVER" -- start
                echo "──────────────────────────────────────────────────────────"
                read -rp "Press Enter to return..."
                ;;
            stop)
                if [[ "$is_running" == "false" ]]; then
                    echo -e "${YELLOW}Server is not running.${NC}"
                    read -rp "Press Enter to return..."
                    continue
                fi
                clear_screen
                echo "Stopping $SELECTED_SERVER..."
                run_hz servers run "$SELECTED_SERVER" -- stop
                echo "──────────────────────────────────────────────────────────"
                read -rp "Press Enter to return..."
                ;;
            restart)
                clear_screen
                echo "Restarting $SELECTED_SERVER..."
                run_hz servers run "$SELECTED_SERVER" -- restart
                echo "──────────────────────────────────────────────────────────"
                read -rp "Press Enter to return..."
                ;;
            status)
                clear_screen
                echo -e "${BOLD}Status for $SELECTED_SERVER:${NC}"
                run_hz servers run "$SELECTED_SERVER" -- status
                echo "──────────────────────────────────────────────────────────"
                read -rp "Press Enter to return..."
                ;;
            cmd)
                echo -en "${BOLD}${CYAN}Enter console command: ${NC}"
                read -r srv_cmd
                if [[ -n "$srv_cmd" ]]; then
                    run_hz servers run "$SELECTED_SERVER" -- cmd "$srv_cmd"
                fi
                read -rp "Press Enter to return..."
                ;;
            logs)
                clear_screen
                echo -e "${BOLD}Logs for $SELECTED_SERVER:${NC}"
                run_hz servers run "$SELECTED_SERVER" -- logs
                echo "──────────────────────────────────────────────────────────"
                read -rp "Press Enter to return..."
                ;;
            "logs -f")
                clear_screen
                echo -e "${BOLD}Following logs for $SELECTED_SERVER (Press Ctrl+C to stop):${NC}"
                run_hz servers run "$SELECTED_SERVER" -- logs -f
                echo "──────────────────────────────────────────────────────────"
                read -rp "Press Enter to return..."
                ;;
            players)
                clear_screen
                echo -e "${BOLD}Players online:${NC}"
                run_hz servers run "$SELECTED_SERVER" -- players
                echo "──────────────────────────────────────────────────────────"
                read -rp "Press Enter to return..."
                ;;
            op)
                echo -en "${BOLD}${CYAN}Player name to OP: ${NC}"
                read -r p_name
                if [[ -n "$p_name" ]]; then
                    run_hz servers run "$SELECTED_SERVER" -- op "$p_name"
                fi
                read -rp "Press Enter to return..."
                ;;
            deop)
                echo -en "${BOLD}${CYAN}Player name to DEOP: ${NC}"
                read -r p_name
                if [[ -n "$p_name" ]]; then
                    run_hz servers run "$SELECTED_SERVER" -- deop "$p_name"
                fi
                read -rp "Press Enter to return..."
                ;;
            whitelist)
                clear_screen
                echo -e "${BOLD}Whitelist Management for $SELECTED_SERVER:${NC}"
                echo -e "  ${CYAN}on${NC}        - Enable whitelist"
                echo -e "  ${CYAN}off${NC}       - Disable whitelist"
                echo -e "  ${CYAN}list${NC}      - Show whitelisted players"
                echo -e "  ${CYAN}add${NC} NAME  - Add player to whitelist"
                echo -e "  ${CYAN}remove${NC} NAME - Remove player from whitelist"
                echo -e "  ${RED}Exit${NC}      - Cancel"
                echo -en "${BOLD}${CYAN}whitelist> ${NC}"
                read -r wl_cmd
                
                case "$wl_cmd" in
                    on) run_hz servers run "$SELECTED_SERVER" -- whitelist on ;;
                    off) run_hz servers run "$SELECTED_SERVER" -- whitelist off ;;
                    list) run_hz servers run "$SELECTED_SERVER" -- whitelist list ;;
                    add)
                        echo -en "${BOLD}${CYAN}Player name: ${NC}"
                        read -r p_name
                        [[ -n "$p_name" ]] && run_hz servers run "$SELECTED_SERVER" -- whitelist add "$p_name"
                        ;;
                    remove)
                        echo -en "${BOLD}${CYAN}Player name: ${NC}"
                        read -r p_name
                        [[ -n "$p_name" ]] && run_hz servers run "$SELECTED_SERVER" -- whitelist remove "$p_name"
                        ;;
                esac
                read -rp "Press Enter to return..."
                ;;
            kick)
                echo -en "${BOLD}${CYAN}Player to kick: ${NC}"
                read -r p_name
                if [[ -n "$p_name" ]]; then
                    run_hz servers run "$SELECTED_SERVER" -- kick "$p_name"
                fi
                read -rp "Press Enter to return..."
                ;;
            ban)
                echo -en "${BOLD}${CYAN}Player to ban: ${NC}"
                read -r p_name
                if [[ -n "$p_name" ]]; then
                    run_hz servers run "$SELECTED_SERVER" -- ban "$p_name"
                fi
                read -rp "Press Enter to return..."
                ;;
            pardon)
                echo -en "${BOLD}${CYAN}Player to pardon: ${NC}"
                read -r p_name
                if [[ -n "$p_name" ]]; then
                    run_hz servers run "$SELECTED_SERVER" -- pardon "$p_name"
                fi
                read -rp "Press Enter to return..."
                ;;
            ban-ip)
                echo -en "${BOLD}${CYAN}IP to ban: ${NC}"
                read -r ip_addr
                if [[ -n "$ip_addr" ]]; then
                    run_hz servers run "$SELECTED_SERVER" -- ban-ip "$ip_addr"
                fi
                read -rp "Press Enter to return..."
                ;;
            pardon-ip)
                echo -en "${BOLD}${CYAN}IP to pardon: ${NC}"
                read -r ip_addr
                if [[ -n "$ip_addr" ]]; then
                    run_hz servers run "$SELECTED_SERVER" -- pardon-ip "$ip_addr"
                fi
                read -rp "Press Enter to return..."
                ;;
            backup)
                clear_screen
                echo "Creating backup for $SELECTED_SERVER..."
                run_hz servers run "$SELECTED_SERVER" -- backup
                echo "──────────────────────────────────────────────────────────"
                read -rp "Press Enter to return..."
                ;;
            backups)
                clear_screen
                echo -e "${BOLD}Backups for $SELECTED_SERVER:${NC}"
                run_hz servers run "$SELECTED_SERVER" -- backups
                echo "──────────────────────────────────────────────────────────"
                read -rp "Press Enter to return..."
                ;;
            restore)
                echo -en "${BOLD}${CYAN}Backup name to restore: ${NC}"
                read -r b_name
                if [[ -n "$b_name" ]]; then
                    run_hz servers run "$SELECTED_SERVER" -- restore "$b_name"
                fi
                read -rp "Press Enter to return..."
                ;;
            config)
                clear_screen
                echo -e "${BOLD}Config for $SELECTED_SERVER:${NC}"
                run_hz servers run "$SELECTED_SERVER" -- config
                echo "──────────────────────────────────────────────────────────"
                read -rp "Press Enter to return..."
                ;;
            "config set")
                echo -en "${BOLD}${CYAN}Enter KEY=VALUE: ${NC}"
                read -r kv
                if [[ -n "$kv" ]]; then
                    run_hz servers run "$SELECTED_SERVER" -- config set "$kv"
                fi
                read -rp "Press Enter to return..."
                ;;
            panel)
                clear_screen
                echo "Generating panel link for $SELECTED_SERVER..."
                run_hz servers run "$SELECTED_SERVER" -- panel
                echo "──────────────────────────────────────────────────────────"
                read -rp "Press Enter to return..."
                ;;
            update)
                clear_screen
                echo "Updating $SELECTED_SERVER..."
                run_hz servers run "$SELECTED_SERVER" -- update
                echo "──────────────────────────────────────────────────────────"
                read -rp "Press Enter to return..."
                ;;
            rollback)
                clear_screen
                echo "Rolling back $SELECTED_SERVER..."
                run_hz servers run "$SELECTED_SERVER" -- rollback
                echo "──────────────────────────────────────────────────────────"
                read -rp "Press Enter to return..."
                ;;
            init)
                clear_screen
                echo "Initializing server files for $SELECTED_SERVER..."
                run_hz servers run "$SELECTED_SERVER" -- init
                echo "──────────────────────────────────────────────────────────"
                read -rp "Press Enter to return..."
                ;;
            "service install")
                clear_screen
                echo "Installing service for $SELECTED_SERVER..."
                run_hz servers run "$SELECTED_SERVER" -- service install
                echo "──────────────────────────────────────────────────────────"
                read -rp "Press Enter to return..."
                ;;
            setup|set-up)
                clear_screen
                echo "Setting up server files..."
                run_hz servers set-up
                echo "──────────────────────────────────────────────────────────"
                read -rp "Press Enter to return..."
                ;;
            delete)
                echo -en "${BOLD}${RED}Are you sure you want to delete $SELECTED_SERVER and its files? [y/N]: ${NC}"
                read -r confirm
                if [[ "$confirm" =~ ^[Yy]$ ]]; then
                    local srv_dir=$(run_hz_silent servers list --json | jq -r ".[] | select(.name == \"$SELECTED_SERVER\") | .dir")
                    run_hz servers forget "$SELECTED_SERVER"
                    if [[ -n "$srv_dir" && "$srv_dir" != "null" ]]; then
                        rm -rf "$srv_dir"
                    fi
                    echo -e "${GREEN}Server deleted.${NC}"
                    read -rp "Press Enter to return..."
                    return 0
                fi
                read -rp "Press Enter to return..."
                ;;
            forget)
                echo -en "${BOLD}${RED}Are you sure you want to forget $SELECTED_SERVER? [y/N]: ${NC}"
                read -r confirm
                if [[ "$confirm" =~ ^[Yy]$ ]]; then
                    run_hz servers forget "$SELECTED_SERVER"
                fi
                read -rp "Press Enter to return..."
                ;;
            Exit|exit|0)
                return 0
                ;;
            *)
                echo "Unknown command."
                sleep 1
                ;;
        esac
    done
}

# ─────────────────────────────────────────────────────────────
# Create Server Wizard
# ─────────────────────────────────────────────────────────────
page_create_server() {
    clear_screen
    echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
    echo -e "${BOLD}${PURPLE}  Create a new Server${NC}"
    echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"

    echo -en "${BOLD}${CYAN}Server Name: ${NC}"
    read -r srv_name
    if [[ -z "$srv_name" ]]; then
        echo "Name cannot be empty."
        sleep 1
        return
    fi

    local args=("servers" "create" "--name" "$srv_name")

    echo -en "${BOLD}${CYAN}Seed (optional): ${NC}"
    read -r seed
    [[ -n "$seed" ]] && args+=("--seed" "$seed")

    echo -en "${BOLD}${CYAN}Mode (survival/creative/adventure/spectator) (optional): ${NC}"
    read -r mode
    if [[ -n "$mode" ]]; then
        mode=$(echo "$mode" | tr '[:upper:]' '[:lower:]')
        args+=("--mode" "$mode")
    fi

    echo -en "${BOLD}${CYAN}Difficulty (peaceful/easy/normal/hard) (optional): ${NC}"
    read -r difficulty
    if [[ -n "$difficulty" ]]; then
        difficulty=$(echo "$difficulty" | tr '[:upper:]' '[:lower:]')
        args+=("--difficulty" "$difficulty")
    fi

    echo -en "${BOLD}${CYAN}Max Players (optional): ${NC}"
    read -r max_players
    if [[ -n "$max_players" ]]; then
        if [[ "$max_players" =~ ^[0-9]+$ ]] && (( max_players <= 4294967295 )); then
            args+=("--max-players" "$max_players")
        else
            echo -e "${RED}Invalid max players. Must be a number between 0 and 4294967295. Using default.${NC}"
            sleep 2
        fi
    fi

    echo -en "${BOLD}${CYAN}Accept EULA? [y/N]: ${NC}"
    read -r accept_eula
    if [[ "$accept_eula" =~ ^[Yy]$ ]]; then
        args+=("--accept-eula")
    fi

    echo -en "${BOLD}${CYAN}Offline Mode? [y/N]: ${NC}"
    read -r offline
    if [[ "$offline" =~ ^[Yy]$ ]]; then
        args+=("--offline")
    fi

    clear_screen
    echo "Creating server '$srv_name'..."
    run_hz "${args[@]}"
    echo "──────────────────────────────────────────────────────────"
    read -rp "Press Enter to return to server list..."
}

# ─────────────────────────────────────────────────────────────
# Mod Browser
# ─────────────────────────────────────────────────────────────
_parse_and_append() {
    local raw="$1"
    local source="$2"

    [[ -z "$raw" ]] && return 0

    if [[ "$raw" =~ ^(Error|error)(:|\ ) ]] \
        || [[ "$raw" == *"connection refused"* ]] \
        || [[ "$raw" == *"Failed to connect"* ]] \
        || [[ "$raw" == *"failed to connect"* ]]; then
        return 0
    fi

    local _pending_header=""
    local _pending_slug=""
    local _tmp_meta=""

    while IFS= read -r line; do
        [[ -z "${line// }" ]] && continue
        [[ "$line" == *"horizon-launcher mods check"* ]] && continue

        if [[ ! "$line" =~ ^[[:space:]] ]]; then
            if [[ -n "$_pending_header" ]]; then
                res_headers+=("$_pending_header")
                res_slugs+=("$_pending_slug")
                res_meta+=("$_tmp_meta")
                res_sources+=("$source")
                _tmp_meta=""
            fi
            if [[ "$line" =~ ^(.*)\ \((.*)\)\ (.*)$ ]]; then
                _pending_header="${GREEN}${BASH_REMATCH[1]}${NC} ${CYAN}(${BASH_REMATCH[2]})${NC} ${YELLOW}${BASH_REMATCH[3]}${NC}"
                _pending_slug="${BASH_REMATCH[2]}"
            else
                _pending_header="${GREEN}${line}${NC}"
                _pending_slug="$line"
            fi
        else
            if [[ -n "$_tmp_meta" ]]; then
                _tmp_meta+=$'\n'"$line"
            else
                _tmp_meta="$line"
            fi
        fi
    done <<< "$raw"

    if [[ -n "$_pending_header" ]]; then
        res_headers+=("$_pending_header")
        res_slugs+=("$_pending_slug")
        res_meta+=("$_tmp_meta")
        res_sources+=("$source")
    fi
}

page_mod_browser() {
    local kind_filter="mods"
    local category_filter=""
    local tag_filter=""
    local sort_filter="Best match"
    local everything_flag=""
    local search_query=""
    local need_fetch=1

    local -a res_headers=()
    local -a res_slugs=()
    local -a res_meta=()
    local -a res_sources=()

    while true; do
        clear_screen
        echo -e "${BOLD}══════════════════════════════════════════════════════════════════${NC}"
        echo -e "${BOLD}  Horizon Mod Browser${NC}"
        echo -e "${BOLD}══════════════════════════════════════════════════════════════════${NC}"
        echo -e "${BOLD}Active Filters:${NC}"
        echo -e "  Kind:     ${CYAN}${kind_filter}${NC}"
        echo -e "  Category: ${CYAN}${category_filter:-None}${NC}"
        echo -e "  Tag:      ${CYAN}${tag_filter:-None}${NC}"
        echo -e "  Search:   ${CYAN}${search_query:-None}${NC}"
        echo -e "  Sort:     ${CYAN}${sort_filter}${NC}"
        if [[ -n "$everything_flag" ]]; then
            echo -e "  Show All: ${CYAN}Yes${NC}"
        else
            echo -e "  Show All: ${CYAN}No${NC}"
        fi
        echo "──────────────────────────────────────────────────────────────────"
        echo -e "${BOLD}Commands:${NC}"
        echo "  [Enter]          - Refresh / Load registry"
        echo -e "  search <term>    - Search for mods by name/keyword ${YELLOW}(Max 20 results, use specific words to narrow down)${NC}"
        echo "  kind <type>      - Filter by mods, modpack, resourcepack, shaderpack"
        echo "  cat <category>   - Filter by category (e.g., Adventure, Tech)"
        echo "  tag <tag>        - Filter by tag (e.g., #port, #horizon)"
        echo "  sort <method>    - Sort by Best match, Downloads, Newest, Updated"
        echo "  all              - Toggle show all versions (--everything)"
        echo "  install <id>     - Install a mod to an instance (ID, number, or slug)"
        echo "  clear            - Clear all filters"
        echo -e "  ${YELLOW}Exit${NC}             - Return to Main Menu"
        echo "──────────────────────────────────────────────────────────────────"

        if (( need_fetch )); then
            res_headers=()
            res_slugs=()
            res_meta=()
            res_sources=()
            need_fetch=0

            local cli_kind="$kind_filter"
            case "$kind_filter" in
                mods) cli_kind="mod" ;;
                shaderpack) cli_kind="shader" ;;
                resourcepack) cli_kind="resource" ;;
                modpack) cli_kind="modpack" ;;
            esac

            echo -e "${CYAN}Loading from Horizon registry...${NC}"
            local hz_args=("mods" "search" "$search_query")
            [[ -n "$cli_kind" ]] && hz_args+=("--kind" "$cli_kind")
            [[ -n "$category_filter" ]] && hz_args+=("$category_filter")
            [[ -n "$tag_filter" ]] && hz_args+=("$tag_filter")
            [[ -n "$everything_flag" ]] && hz_args+=("--everything")
            hz_args+=("--source" "horizon")
            local raw_hz
            raw_hz=$(run_hz_silent "${hz_args[@]}")

            local before_hz=${#res_headers[@]}
            _parse_and_append "$raw_hz" "horizon"
            local hz_count=$(( ${#res_headers[@]} - before_hz ))

            local mr_count=0
            if [[ "$kind_filter" == "resourcepack" ]]; then
                echo -e "${CYAN}Loading from Modrinth...${NC}"
                local mr_args=("mods" "search" "$search_query")
                [[ -n "$cli_kind" ]] && mr_args+=("--kind" "$cli_kind")
                [[ -n "$category_filter" ]] && mr_args+=("$category_filter")
                [[ -n "$tag_filter" ]] && mr_args+=("$tag_filter")
                [[ -n "$everything_flag" ]] && mr_args+=("--everything")
                mr_args+=("--source" "modrinth")
                local raw_mr
                raw_mr=$(run_hz_silent "${mr_args[@]}")

                local before_mr=${#res_headers[@]}
                _parse_and_append "$raw_mr" "modrinth"
                mr_count=$(( ${#res_headers[@]} - before_mr ))
            fi
        fi

        local total=${#res_headers[@]}
        
        echo -e "${BOLD}=== Results ===${NC}"
        if [[ "$kind_filter" == "resourcepack" ]]; then
            echo -e "${DIM}  Horizon: ${hz_count}  |  Modrinth: ${mr_count}${NC}"
        fi

        if (( total == 0 )); then
            echo "No mods found."
        else
            local output_str=""
            for (( i = 0; i < total; i++ )); do
                local num=$(( i + 1 ))
                local src_tag=""
                case "${res_sources[$i]}" in
                    horizon)  src_tag="${DIM}[HZN]${NC} " ;;
                    modrinth) src_tag="${DIM}[MR ]${NC} " ;;
                esac
                output_str+="${BOLD}${YELLOW}[$num]${NC} ${src_tag}${res_headers[$i]}\n"
                if [[ -n "${res_meta[$i]}" ]]; then
                    output_str+="${res_meta[$i]}\n"
                fi
            done
            
            output_str+="\n${BOLD}${CYAN}── [Press Q to End] ──${NC}\n"

            if command -v less >/dev/null 2>&1; then
                echo -e "$output_str" | less -R -F -X
            else
                echo -e "$output_str"
            fi
            echo -e "${DIM}── End of results (${total} total) ──${NC}"
        fi

        echo -e "${BOLD}[End]${NC}"
        echo "──────────────────────────────────────────────────────────────────"

        echo -en "${BOLD}${CYAN}mod-browser> ${NC}"
        read -r cmd
        if [[ -z "$cmd" ]]; then
            need_fetch=1
            continue
        fi

        case "$cmd" in
            search\ *)
                search_query="${cmd#search }"
                need_fetch=1
                ;;
            kind\ *)
                local k="${cmd#kind }"
                if [[ "$k" == "mods" || "$k" == "modpack" || "$k" == "resourcepack" || "$k" == "shaderpack" ]]; then
                    kind_filter="$k"
                    need_fetch=1
                else
                    echo "Invalid kind. Use: mods, modpack, resourcepack, shaderpack"
                    sleep 2
                fi
                ;;
            cat\ *)  category_filter="${cmd#cat }"; need_fetch=1 ;;
            tag\ *)  tag_filter="${cmd#tag }"; need_fetch=1 ;;
            sort\ *) sort_filter="${cmd#sort }" ;;
            all)     if [[ -n "$everything_flag" ]]; then everything_flag=""; else everything_flag="--everything"; fi; need_fetch=1 ;;
            clear)   kind_filter="mods"; category_filter=""; tag_filter=""; everything_flag=""; sort_filter="Best match"; search_query=""; need_fetch=1 ;;
            install\ *)
                local mod_input="${cmd#install }"
                if [[ -z "$mod_input" ]]; then
                    echo -en "${BOLD}${CYAN}Enter mod ID, number, or slug to install: ${NC}"
                    read -r mod_input
                    [[ -z "$mod_input" ]] && continue
                fi

                local target_slug="$mod_input"
                local target_source="horizon"

                if [[ "$mod_input" =~ ^[0-9]+$ ]]; then
                    local idx=$(( mod_input - 1 ))
                    if (( idx >= 0 && idx < total )); then
                        target_slug="${res_slugs[$idx]}"
                        target_source="${res_sources[$idx]}"
                        echo -e "Selected: ${res_headers[$idx]} (${target_slug}) from ${target_source}"
                    else
                        echo -e "${RED}Invalid number '$mod_input'. Not in current list.${NC}"
                        sleep 2
                        continue
                    fi
                fi

                echo -e "${CYAN}Fetching available Horizon instances...${NC}"
                local instances_raw
                instances_raw=$(run_hz_silent instance list || run_hz_silent instance)

                local -a valid_insts=()
                local -a inst_names=()

                local current_line=""
                while IFS= read -r line; do
                    [[ -z "$line" ]] && continue
                    if [[ "$line" =~ ^[[:space:]]+/ ]]; then
                        if [[ -n "$current_line" && "$current_line" != *"[Java]"* && "$current_line" != *"Java Edition"* ]]; then
                            local p="${line#"${line%%[![:space:]]*}"}"
                            valid_insts+=("$(basename "$p")")
                            inst_names+=("${current_line#"${current_line%%[![:space:]]*}"}")
                        fi
                        current_line=""
                        continue
                    fi
                    current_line="$line"
                done <<< "$instances_raw"

                if [[ ${#valid_insts[@]} -eq 0 ]]; then
                    echo -e "${RED}No compatible Horizon instances found.${NC}"
                    read -rp "Press Enter to continue..."
                    continue
                fi

                clear_screen
                echo -e "${BOLD}Select an instance to install '$target_slug' into:${NC}"
                for i in "${!inst_names[@]}"; do
                    echo "  $((i+1))) ${inst_names[$i]}"
                done
                echo -e "  ${RED}Exit)${NC} Cancel"

                echo -en "${BOLD}${CYAN}select instance> ${NC}"
                read -r sel_idx

                if [[ "$sel_idx" =~ ^[0-9]+$ ]] && (( sel_idx >= 1 && sel_idx <= ${#valid_insts[@]} )); then
                    local target_inst="${valid_insts[$((sel_idx-1))]}"
                    echo -e "${CYAN}Installing $target_slug (from $target_source) into $target_inst...${NC}"
                    run_hz mods install --source "$target_source" --instance "$target_inst" "$target_slug"
                    
                    if [[ "$target_source" == "horizon" ]]; then
                        echo ""
                        echo -e "${YELLOW}Would you like to build native mods for this instance? [y/N]${NC}"
                        read -r build_choice
                        if [[ "$build_choice" =~ ^[Yy]$ ]]; then
                            clear_screen
                            echo -e "${BOLD}Build Options for $target_inst:${NC}"
                            echo -e "  ${CYAN}1)${NC} Build on current installed version"
                            echo -e "  ${CYAN}2)${NC} Build on a specific installed version"
                            echo -e "  ${CYAN}3)${NC} Update to newest installed version and build"
                            echo -e "  ${RED}Exit)${NC} Cancel"
                            echo -en "${BOLD}${CYAN}choice> ${NC}"
                            read -r b_opt
                            
                            local b_args=("native-build" "--instance" "$target_inst" "--trust-native-code")
                            
                            if [[ "$b_opt" == "2" ]]; then
                                echo -e "\n${CYAN}Installed base versions:${NC}"
                                run_hz_silent versions --installed --json | jq -r '.installed[]' | grep -v native- | nl -w2 -s') '
                                echo -en "${BOLD}${CYAN}Enter base version tag: ${NC}"
                                read -r base_tag
                                b_args+=("--version" "$base_tag")
                            elif [[ "$b_opt" == "3" ]]; then
                                b_args+=("--update")
                            fi
                            
                            echo -e "${CYAN}Building native mods...${NC}"
                            local build_out
                            build_out=$(run_hz_silent "${b_args[@]}")
                            echo "$build_out"
                            
                            local new_native_tag=$(echo "$build_out" | grep -oP 'native-[a-zA-Z0-9-]+' | head -n 1)
                            if [[ -n "$new_native_tag" ]]; then
                                echo -e "${CYAN}Setting instance '$target_inst' to use the new build '$new_native_tag'...${NC}"
                                run_hz instance version "$target_inst" "$new_native_tag"
                                echo -e "${GREEN}Successfully built and selected native version '$new_native_tag'.${NC}"
                            else
                                echo -e "${YELLOW}Build finished. (Launcher should have auto-selected the new version)${NC}"
                            fi
                        fi
                    fi
                    
                    echo "──────────────────────────────────────────────────────────"
                    read -rp "Press Enter to continue..."
                else
                    echo "Cancelled."
                    sleep 1
                fi
                ;;
            Exit|exit|0) return 0 ;;
            *) echo "Unknown command."; sleep 1 ;;
        esac
    done
}

page_main_menu() {
    while true; do
        clear_screen
        echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
        echo -e "${BOLD}${PURPLE}  Horizon Launcher Cli (${CLI_VERSION}) -- Main Menu${NC}"
        echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
        echo -e "${BOLD}Tabs:${NC}"
        echo -e "  ${CYAN}1) Instances${NC}"
        echo -e "  ${CYAN}2) Mods${NC}"
        echo -e "  ${CYAN}3) Servers${NC}"
        echo -e "  ${CYAN}4) Skins${NC}"
        echo -e "  ${CYAN}5) Versions${NC}"
        echo -e "  ${YELLOW}Exit${NC} - Log out"
        echo "──────────────────────────────────────────────────────────────────"
        
        echo -en "${BOLD}${CYAN}tab> ${NC}"
        read -r tab
        [[ -z "$tab" ]] && continue
        
        case "$tab" in
            1|instances|Instances) page_instances ;;
            2|mods|Mods) page_mod_browser ;;
            3|servers|Servers) page_servers ;;
            4|skins|Skins)
                clear_screen; echo -e "${BOLD}${CYAN}── Skins ──${NC}"
                echo -e "${YELLOW}Skins are not yet supported via the CLI. Please use the GUI.${NC}"
                read -rp "Press Enter to return..."
                ;;
            5|versions|Versions)
                page_versions
                ;;
            Exit|exit|0) 
                return 0 
                ;;
            *) echo "Invalid tab."; sleep 1 ;;
        esac
    done
}

# ─────────────────────────────────────────────────────────────
# Account detection (JSON-based)
# ─────────────────────────────────────────────────────────────

# Returns a JSON array of account objects on stdout. Empty array => not signed in.
account_list_json() {
    local raw
    raw=$(run_hz_silent account list --json 2>/dev/null)
    if [[ -z "$raw" ]]; then
        printf '[]\n'
        return
    fi

    # Strip anything before the first { or [ (launcher may have printed log noise)
    local stripped="$raw"
    while [[ -n "$stripped" && "${stripped:0:1}" != "{" && "${stripped:0:1}" != "[" ]]; do
        stripped="${stripped:1}"
    done

    if [[ -n "$stripped" ]] && command -v jq >/dev/null 2>&1; then
        local parsed
        parsed=$(printf '%s' "$stripped" | jq -c '
            if   type == "array"   then .
            elif .accounts         then .accounts
            else [.] end
        ' 2>/dev/null)
        if [[ -n "$parsed" ]]; then
            printf '%s\n' "$parsed"
            return
        fi
    fi

    # Fallback: plain-text account list for older launcher builds
    local plain
    plain=$(run_hz_silent account list 2>/dev/null)
    if [[ -z "$plain" ]]; then
        printf '[]\n'
        return
    fi
    if [[ "$plain" =~ [Nn]ot\ signed\ in ]] || [[ "$plain" =~ [Nn]o\ accounts ]]; then
        printf '[]\n'
        return
    fi

    local name=""
    while IFS= read -r line; do
        if [[ "$line" =~ Signed\ in\ as\ (.+)$ ]]; then
            name="${BASH_REMATCH[1]}"
            # Trim trailing whitespace/CR
            name="${name%"${name##*[![:space:]]}"}"
            break
        fi
    done <<< "$plain"

    if [[ -n "$name" ]]; then
        if command -v jq >/dev/null 2>&1; then
            jq -n --arg n "$name" '[{username: $n}]'
        else
            printf '[{"username":"%s"}]\n' "$name"
        fi
        return
    fi

    if [[ "$plain" =~ (^|[^A-Za-z])Ready([^A-Za-z]|$) ]]; then
        if command -v jq >/dev/null 2>&1; then
            jq -n '[{username: "(signed in)"}]'
        else
            printf '[{"username":"(signed in)"}]\n'
        fi
        return
    fi

    printf '[]\n'
}

# True (returns 0) if at least one account is signed in.
has_account() {
    local list
    list=$(account_list_json)
    [[ "$list" != "[]" && -n "$list" ]]
}

show_sign_in_failure_help() {
    local out="${1:-}"
    echo -e "${RED}Sign-in did not complete.${NC}"
    if [[ "$out" =~ [Cc]ould\ not\ reach ]] \
        || [[ "$out" =~ [Cc]ould\ not\ connect ]] \
        || [[ "$out" == *"connection refused"* ]] \
        || [[ "$out" == *"connection timed out"* ]] \
        || [[ "$out" == *"network is unreachable"* ]] \
        || [[ "$out" =~ [Nn]ame\ resolution ]] \
        || [[ "$out" =~ [Dd][Nn][Ss] ]] \
        || [[ "$out" =~ [Pp]roxy ]] \
        || [[ "$out" == *"timed out"* ]]; then
        echo -e "${YELLOW}The launcher could not reach Microsoft/Mojang services.${NC}"
        echo -e "${YELLOW}This machine may have no internet access, broken DNS,${NC}"
        echo -e "${YELLOW}or a firewall/proxy blocking the request.${NC}"
        echo ""
        echo -en "${CYAN}Run a connectivity test now? [y/N]${NC} "
        local ans
        read -r ans
        if [[ "$ans" =~ ^[Yy]$ ]]; then
            local all_ok=true
            for h in login.microsoftonline.com api.minecraftservices.com api.mojang.com; do
                if timeout 3 bash -c "</dev/tcp/$h/443" 2>/dev/null; then
                    echo -e "  ${GREEN}OK${NC}  $h:443"
                else
                    echo -e "  ${RED}FAIL${NC} $h:443"
                    all_ok=false
                fi
            done
            if $all_ok; then
                echo -e "${YELLOW}Network OK but sign-in failed — check system clock / AV / firewall.${NC}"
            else
                echo -e "${YELLOW}Fix DNS/network/proxy for the FAILing hosts, then retry.${NC}"
            fi
        fi
    elif [[ -n "$out" ]]; then
        echo -e "${DIM}Last launcher output:${NC}"
        echo "$out"
    fi
}

# ─────────────────────────────────────────────────────────────
# Login Page
# ─────────────────────────────────────────────────────────────
page_login() {
    while true; do
        clear_screen
        echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
        echo -e "${BOLD}${PURPLE}  Horizon Launcher - Account${NC}"
        echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"

        local account_json
        account_json=$(account_list_json)
        local has=false
        if [[ "$account_json" != "[]" && -n "$account_json" ]]; then
            has=true
        fi

        if [[ "$has" == "true" ]]; then
            echo -e "${BOLD}Signed-in account(s):${NC}"
            if command -v jq >/dev/null 2>&1; then
                echo "$account_json" | jq -r '.[] | "  " + (.username // .name // .email // "(unknown)") + (if .active then " (active)" else "" end)'
            else
                echo "$account_json"
            fi
            echo ""
            echo -e "${GREEN}You are signed in.${NC}"
            echo -e "${DIM}(Note: 'switch' forces a new Microsoft login prompt. Use only if your token expired or you want another account.)${NC}"
            echo ""
            echo -e "${BOLD}Options:${NC}"
            echo -e "  ${CYAN}[Enter]${NC}  - Continue to Main Menu"
            echo -e "  ${CYAN}switch${NC}   - Force a new login / add another account"
            echo -e "  ${CYAN}list${NC}     - Refresh account list"
            echo -e "  ${YELLOW}Exit${NC}     - Quit program"

            echo -en "${BOLD}${CYAN}> ${NC}"
            local ans
            read -r ans

            if [[ -z "$ans" ]]; then
                return 0
            elif [[ "$ans" == "switch" ]]; then
                clear_screen
                echo -e "${CYAN}Starting sign-in process... Complete the login in your browser.${NC}"
                local sign_in_out
                sign_in_out=$( cd "$HORIZON_DIR" && "./$PROGRAM_NAME" account sign-in 2>&1 | tee -a "$HORIZON_LOG" )
                echo ""
                if [[ "$sign_in_out" == *"Signed in as"* ]]; then
                    echo -e "${GREEN}Sign-in successful.${NC}"
                    sleep 1
                else
                    show_sign_in_failure_help "$sign_in_out"
                    read -rp "Press Enter after you have finished logging in..."
                fi
                return 0
            elif [[ "$ans" == "list" ]]; then
                continue
            elif [[ "$ans" == "Exit" || "$ans" == "exit" || "$ans" == "0" ]]; then
                clear_screen
                exit 0
            fi
        else
            echo -e "${YELLOW}No account is signed in for this user on this machine.${NC}"
            echo -e "${CYAN}Starting sign-in process... Complete the login in your browser.${NC}"
            local sign_in_out
            sign_in_out=$( cd "$HORIZON_DIR" && "./$PROGRAM_NAME" account sign-in 2>&1 | tee -a "$HORIZON_LOG" )
            echo ""

            if [[ "$sign_in_out" == *"Signed in as"* ]]; then
                echo -e "${GREEN}Sign-in successful.${NC}"
                sleep 1
                return 0
            fi

            # Re-check the account list — more reliable than parsing stdout.
            if has_account; then
                echo -e "${GREEN}Sign-in successful.${NC}"
                sleep 1
                return 0
            fi

            show_sign_in_failure_help "$sign_in_out"
            local ans
            read -rp "Press Enter to retry, 'list' to refresh, or 'Exit' to quit: " ans
            if [[ "$ans" == "Exit" || "$ans" == "exit" || "$ans" == "0" ]]; then
                clear_screen
                exit 0
            fi
        fi
    done
}

# ─────────────────────────────────────────────────────────────
# Main Flow
# ─────────────────────────────────────────────────────────────
main() {
    locate_launcher || { echo "Cannot find $PROGRAM_NAME"; exit 1; }
    ensure_dependencies || true

    # ── Auto-update ─────────────────────────────────────────────
    if [[ ! -f "$VERSION_FILE" ]]; then
        echo -e "${CYAN}First run – checking for updates...${NC}"
        update_launcher "true"
    else
        update_launcher "false"
    fi

    while true; do
        page_login
        page_main_menu
    done
}

main "$@"