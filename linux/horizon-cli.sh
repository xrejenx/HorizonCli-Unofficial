#!/usr/bin/env bash
# horizon-cli.sh - Interactive TUI for horizon-launcher
set -u

PROGRAM_NAME="horizon-launcher"
CONFIG_FILE="$HOME/.config/horizon-cli/path.conf"
SELECTED_INSTANCE=""
SELECTED_PATH=""
SELECTED_SERVER=""
IS_JAVA_INSTANCE="false"
HORIZON_DIR=""
HORIZON_EXE=""
HORIZON_LOG=""
LAST_HZ_OUTPUT=""
LAUNCHER_VERSION=""

# ── Version & Source state ────────────────────────────────────
CLI_VERSION="0.0.0"
SCRIPT_SELF="$(readlink -f "$0" 2>/dev/null || echo "$0")"
VERSION_FILE="$(dirname "$SCRIPT_SELF")/.version.txt"
SOURCE_FILE="$(dirname "$SCRIPT_SELF")/.source.txt"

# Defaults (overridden by .source.txt)
CLI_REPO="xrejenx/HorizonCli-Unofficial"
TUI_SOURCE="https://github.com/xrejenx/HorizonCli-Unofficial"
LAUNCHER_SOURCE="https://gitlab.com/horizon-rust/horizon"
LAUNCHER_MIRROR="https://dl.playhorizon.dev"
HORIZON_DL_URL="https://playhorizon.dev/download"

# Load .version.txt
if [[ -f "$VERSION_FILE" ]]; then
    CLI_VERSION="$(<"$VERSION_FILE")"
    CLI_VERSION="${CLI_VERSION//[[:space:]]/}"
fi

# Load .source.txt (safely)
if [[ -f "$SOURCE_FILE" ]]; then
    source "$SOURCE_FILE" 2>/dev/null || true
    if [[ "$TUI_SOURCE" =~ github\.com/([^/]+/[^/]+) ]]; then
        CLI_REPO="${BASH_REMATCH[1]}"
        CLI_REPO="${CLI_REPO%.git}"
    fi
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

script_log() {
    [[ -z "${HORIZON_LOG:-}" ]] && return 0
    local ts=$(date '+%Y-%m-%d %H:%M:%S')
    printf '[%s] %s\n' "$ts" "$*" >> "$HORIZON_LOG"
}
info() { script_log "[INFO] $*"; echo -e "${CYAN}[INFO]${NC} $*"; }
ok()   { script_log "[ OK ] $*"; echo -e "${GREEN}[ OK ]${NC} $*"; }
warn() { script_log "[WARN] $*"; echo -e "${YELLOW}[WARN]${NC} $*"; }
err()  { script_log "[FAIL] $*"; echo -e "${RED}[FAIL]${NC} $*" >&2; }

clear_screen() {
    printf '\033[3J\033[H\033[2J'
}

# ─────────────────────────────────────────────────────────────
# Auto-install dependencies
# ─────────────────────────────────────────────────────────────
ensure_dependencies() {
    if [[ "${HORIZON_NO_AUTOINSTALL:-0}" == "1" ]]; then return 0; fi

    local -a missing=()
    command -v jq >/dev/null 2>&1 || missing+=("jq")
    command -v less >/dev/null 2>&1 || missing+=("less")
    if ! command -v zenity >/dev/null 2>&1 \
        && ! command -v kdialog >/dev/null 2>&1 \
        && ! command -v yad >/dev/null 2>&1 \
        && ! command -v qarma >/dev/null 2>&1; then
        missing+=("zenity")
    fi
    if [[ ${#missing[@]} -eq 0 ]]; then return 0; fi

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
        err "Could not detect a package manager."
        warn "Please manually install: ${missing[*]}"
        sleep 3
        return 1
    fi

    local sudo_cmd=""
    if [[ "$pm" != "nix" && "$pm" != "brew" ]]; then
        if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
            if command -v sudo >/dev/null 2>&1; then sudo_cmd="sudo"
            elif command -v doas >/dev/null 2>&1; then sudo_cmd="doas"
            else err "Need root / sudo / doas to install packages."; sleep 3; return 1; fi
        fi
    fi

    echo -e "${CYAN}[INFO]${NC} Running: ${BOLD}${sudo_cmd:+$sudo_cmd }$install_cmd ${pkgs[*]}${NC}"
    if $sudo_cmd $install_cmd "${pkgs[@]}"; then
        ok "Dependencies installed successfully."
        sleep 1
        return 0
    else
        err "Auto-install failed."
        warn "Please manually install: ${missing[*]}"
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
            --title="$title" --filename="$initial" \
            --file-filter="$filter_label | $filter_pattern" 2>/dev/null
        return
    fi
    if command -v kdialog >/dev/null 2>&1; then
        kdialog --title "$title" --getsavefilename "$initial" "$filter_pattern|$filter_label" 2>/dev/null
        return
    fi
    if command -v yad >/dev/null 2>&1; then
        yad --file-selection --save --title="$title" --filename="$initial" \
            --file-filter="$filter_label | $filter_pattern" 2>/dev/null
        return
    fi
    if command -v qarma >/dev/null 2>&1; then
        qarma --file-selection --save --title="$title" --filename="$initial" \
            --file-filter="$filter_label | $filter_pattern" 2>/dev/null
        return
    fi

    warn "No GUI file dialog available." >&2
    echo -en "${BOLD}${CYAN}Save path (default: $initial): ${NC}" >&2
    local ans
    if ! read -r ans; then echo ""; return; fi
    [[ "$ans" == "exit" || "$ans" == "Exit" ]] && { echo ""; return; }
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
# Launcher version + context display
# ─────────────────────────────────────────────────────────────
get_launcher_version() {
    LAUNCHER_VERSION=""
    [[ -x "$HORIZON_EXE" ]] || return 0
    local out
    for flag in --version -V; do
        out=$( cd "$HORIZON_DIR" && "./$PROGRAM_NAME" "$flag" 2>&1 | head -1 )
        if [[ -n "$out" ]]; then
            LAUNCHER_VERSION="$out"
            return 0
        fi
    done
}

write_launcher_context() {
    local compact="${1:-false}"
    if [[ "$compact" == "true" ]]; then
        echo -e "${DIM}  exe: $HORIZON_EXE${NC}"
        echo -e "${DIM}  cwd: $HORIZON_DIR${NC}"
        return
    fi
    echo -e "${BOLD}Launcher context:${NC}"
    echo -e "  ${CYAN}Executable:${NC}  $HORIZON_EXE"
    echo -e "  ${CYAN}Working dir:${NC} $HORIZON_DIR"
    echo -e "  ${CYAN}Log file:${NC}    $HORIZON_LOG"
    echo -e "  ${CYAN}Config:${NC}      $CONFIG_FILE"
    [[ -n "$LAUNCHER_VERSION" ]] && echo -e "  ${CYAN}Launcher:${NC}    $LAUNCHER_VERSION"
    [[ -n "$CLI_VERSION" ]]      && echo -e "  ${CYAN}TUI:${NC}         $CLI_VERSION"
}

# ─────────────────────────────────────────────────────────────
# Logging helpers
# ─────────────────────────────────────────────────────────────
format_hz_args() {
    local out=""
    local a
    for a in "$@"; do
        if [[ "$a" =~ [[:space:]\"] ]]; then
            out+="\"${a//\"/\\\"}\" "
        else
            out+="$a "
        fi
    done
    printf '%s' "${out% }"
}

write_hz_log_header() {
    local ts
    ts=$(date '+%Y-%m-%d %H:%M:%S')
    local cmd
    cmd=$(format_hz_args "$@")
    printf '\n------------------------\n[%s] %s %s\n' "$ts" "$PROGRAM_NAME" "$cmd" >> "$HORIZON_LOG"
}

write_hz_log_footer() {
    local code="$1"
    local out="$2"
    local err="$3"
    
    if [[ -n "$out" ]]; then
        printf '%s\n' "$out" >> "$HORIZON_LOG"
    fi
    if [[ -n "$err" ]]; then
        printf '%s\n' "$err" >> "$HORIZON_LOG"
    fi
    if [[ $code -ne 0 ]]; then
        printf 'ERROR: Exit code %s\n' "$code" >> "$HORIZON_LOG"
    fi
}

# ─────────────────────────────────────────────────────────────
# Execution
# ─────────────────────────────────────────────────────────────
run_hz() {
    write_hz_log_header "$@"
    LAST_HZ_OUTPUT=""

    local out_tmp err_tmp code=0
    out_tmp=$(mktemp)
    err_tmp=$(mktemp)
    local -a opened=()

    (
        cd "$HORIZON_DIR" || exit 1
        exec "./$PROGRAM_NAME" "$@"
    ) 2> "$err_tmp" | tee "$out_tmp" | while IFS= read -r line; do
        printf '%s\n' "$line"
        if [[ "$line" =~ (https://[^[:space:]]+) ]]; then
            local url="${BASH_REMATCH[1]%[.,]}"
            local seen=false
            local u
            for u in "${opened[@]}"; do
                [[ "$u" == "$url" ]] && { seen=true; break; }
            done
            if ! $seen; then
                opened+=("$url")
                if command -v xdg-open >/dev/null 2>&1; then
                    ( xdg-open "$url" >/dev/null 2>&1 & )
                fi
            fi
        fi
    done

    code=${PIPESTATUS[0]}
    LAST_HZ_OUTPUT="$(cat "$out_tmp")"
    local err_out="$(cat "$err_tmp")"

    if [[ -n "$err_out" ]]; then
        printf '%s\n' "$err_out" >&2
    fi

    write_hz_log_footer "$code" "$LAST_HZ_OUTPUT" "$err_out"
    rm -f "$out_tmp" "$err_tmp"
    return $code
}

# Interactive version that doesn't buffer (for sign-in, auth, etc.)
run_hz_interactive() {
    write_hz_log_header "$@"
    LAST_HZ_OUTPUT=""

    local tmp_out
    tmp_out=$(mktemp)

    (
        cd "$HORIZON_DIR" || exit 1
        exec "./$PROGRAM_NAME" "$@"
    ) 2>&1 | tee "$tmp_out"

    local code=${PIPESTATUS[0]}
    LAST_HZ_OUTPUT="$(cat "$tmp_out")"

    write_hz_log_footer "$code" "$LAST_HZ_OUTPUT" ""
    rm -f "$tmp_out"
    return $code
}

run_hz_silent() {
    write_hz_log_header "$@"
    local out_tmp err_tmp code=0
    out_tmp=$(mktemp)
    err_tmp=$(mktemp)

    ( cd "$HORIZON_DIR" && "./$PROGRAM_NAME" "$@" > "$out_tmp" 2> "$err_tmp" )
    code=$?

    LAST_HZ_OUTPUT="$(cat "$out_tmp")"
    local err_out="$(cat "$err_tmp")"

    if [[ -n "$LAST_HZ_OUTPUT" ]]; then
        printf '%s\n' "$LAST_HZ_OUTPUT"
    fi
    if [[ -n "$err_out" ]]; then
        printf '%s\n' "$err_out" >&2
    fi

    write_hz_log_footer "$code" "$LAST_HZ_OUTPUT" "$err_out"
    rm -f "$out_tmp" "$err_tmp"
    return $code
}

# ─────────────────────────────────────────────────────────────
# Version comparison
# ─────────────────────────────────────────────────────────────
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

extract_numeric_version() {
    local v="${1:-}"
    if [[ "$v" =~ ([0-9]+\.[0-9]+\.[0-9]+) ]]; then
        echo "${BASH_REMATCH[1]}"
    else
        echo ""
    fi
}

launcher_needs_forced_update() {
    [[ -z "$LAUNCHER_VERSION" ]] && return 1
    local num
    num=$(extract_numeric_version "$LAUNCHER_VERSION")
    [[ -z "$num" ]] && return 1
    version_compare "$num" "0.2.109"
    [[ $? -eq 1 ]]
}

# ─────────────────────────────────────────────────────────────
# TUI release listing / fetching
# ─────────────────────────────────────────────────────────────
fetch_latest_tui_version() {
    command -v curl >/dev/null 2>&1 || { echo ""; return; }
    local latest_url remote_ver
    latest_url=$(curl -sfIL -o /dev/null -w '%{url_effective}' \
        "${TUI_SOURCE}/releases/latest" 2>/dev/null) || latest_url=""
    if [[ -z "$latest_url" || "$latest_url" != *"/tag/"* ]]; then
        echo ""; return
    fi
    remote_ver="${latest_url##*/}"
    remote_ver="${remote_ver#v}"
    remote_ver="${remote_ver//[[:space:]]/}"
    echo "$remote_ver"
}

fetch_tui_releases() {
    command -v curl >/dev/null 2>&1 || return 0
    local -a versions=()

    local json
    json=$(curl -sfL "https://api.github.com/repos/${CLI_REPO}/releases?per_page=30" 2>/dev/null) || json=""
    if [[ -n "$json" ]]; then
        if command -v jq >/dev/null 2>&1; then
            while IFS= read -r v; do
                [[ -n "$v" ]] && versions+=("$v")
            done < <(echo "$json" | jq -r '.[].tag_name // empty' 2>/dev/null \
                        | sed -E 's/^v//' \
                        | grep -E '^[0-9]+\.[0-9]+\.[0-9]+' \
                        | head -20)
        fi
    fi

    if [[ ${#versions[@]} -eq 0 ]]; then
        local page
        page=$(curl -sfL "${TUI_SOURCE}/releases" 2>/dev/null) || page=""
        if [[ -n "$page" ]]; then
            while IFS= read -r v; do
                [[ -n "$v" ]] && versions+=("$v")
            done < <(echo "$page" \
                        | grep -oE '/releases/tag/v?[0-9]+\.[0-9]+\.[0-9]+' \
                        | sed -E 's|.*/v?||' \
                        | awk '!seen[$0]++' \
                        | head -20)
        fi
    fi

    printf '%s\n' "${versions[@]}"
}

# ─────────────────────────────────────────────────────────────
# Install a specific TUI version
# ─────────────────────────────────────────────────────────────
install_tui_version() {
    local version="$1"
    if [[ -z "$version" ]]; then
        err "No TUI version specified."
        return 1
    fi
    if ! command -v curl >/dev/null 2>&1; then
        err "curl not found."
        return 1
    fi

    info "Installing Horizon TUI v${version}..."
    local tmpdir archive new_bin
    tmpdir=$(mktemp -d)

    local success=0
    local urls=()

    # 1. Try API for exact asset URL
    for tag in "$version" "v$version"; do
        local api_url="https://api.github.com/repos/${CLI_REPO}/releases/tags/${tag}"
        local release_json
        release_json=$(curl -sfL "$api_url" 2>/dev/null) || release_json=""
        
        if [[ -n "$release_json" ]] && command -v jq >/dev/null 2>&1; then
            local dl=$(echo "$release_json" | jq -r '.assets[]? | select(.name | endswith(".zip")) | .browser_download_url' | head -n1)
            [[ -n "$dl" && "$dl" != "null" ]] && urls+=("$dl")
            
            local zipball=$(echo "$release_json" | jq -r '.zipball_url')
            [[ -n "$zipball" && "$zipball" != "null" ]] && urls+=("$zipball")
            
            local tarball=$(echo "$release_json" | jq -r '.tarball_url')
            [[ -n "$tarball" && "$tarball" != "null" ]] && urls+=("$tarball")
        fi
    done

    # 2. Static fallbacks
    urls+=(
        "https://github.com/${CLI_REPO}/releases/download/${version}/Horizon-tui-${version}.zip"
        "https://github.com/${CLI_REPO}/releases/download/v${version}/Horizon-tui-${version}.zip"
        "https://github.com/${CLI_REPO}/archive/refs/tags/${version}.zip"
        "https://github.com/${CLI_REPO}/archive/refs/tags/v${version}.zip"
        "https://raw.githubusercontent.com/${CLI_REPO}/${version}/horizon-cli.sh"
        "https://raw.githubusercontent.com/${CLI_REPO}/v${version}/horizon-cli.sh"
        "https://raw.githubusercontent.com/${CLI_REPO}/${version}/linux/horizon-cli.sh"
        "https://raw.githubusercontent.com/${CLI_REPO}/v${version}/linux/horizon-cli.sh"
    )

    for url in "${urls[@]}"; do
        echo -e "${CYAN}Trying: $url${NC}"
        script_log "TUI Download URL: $url"
        local ext="${url##*.}"
        archive="$tmpdir/horizon-tui.$ext"
        
        if curl -sfL -o "$archive" "$url"; then
            if file "$archive" | grep -qi "html"; then
                script_log "Download failed: Got HTML instead of file"
                continue
            fi

            case "$ext" in
                zip)
                    if command -v unzip >/dev/null 2>&1; then
                        unzip -q "$archive" -d "$tmpdir" 2>/dev/null && success=1
                    fi
                    ;;
                gz)
                    tar -xzf "$archive" -C "$tmpdir" 2>/dev/null && success=1
                    ;;
                sh)
                    cp "$archive" "$tmpdir/horizon-cli.sh" && success=1
                    ;;
                *)
                    if head -n 1 "$archive" | grep -qE '^#!'; then
                        cp "$archive" "$tmpdir/horizon-cli.sh" && success=1
                    fi
                    ;;
            esac
            [[ $success -eq 1 ]] && break
        fi
    done

    if [[ $success -eq 0 ]]; then
        err "TUI download failed for v${version} across all mirrors."
        rm -rf "$tmpdir"; return 1
    fi

    # Check for setup script in the extracted folder
    local setup_script
    setup_script=$(find "$tmpdir" -type f \( -name 'setup.sh' -o -name 'setup.bat' \) | head -1)
    
    if [[ -n "$setup_script" ]]; then
        echo -e "${CYAN}Found $(basename "$setup_script") in the update archive. Running it to apply changes...${NC}"
        chmod +x "$setup_script"
        
        # Run setup from its directory
        ( cd "$(dirname "$setup_script")" && ./"$(basename "$setup_script")" )
        local setup_rc=$?
        
        if [[ $setup_rc -eq 0 ]]; then
            ok "Setup script finished successfully."
            # Ensure version file is updated
            echo "$version" > "$VERSION_FILE"
            CLI_VERSION="$version"
            rm -rf "$tmpdir"
            return 0
        else
            warn "Setup script failed (Exit code $setup_rc). Falling back to direct copy."
        fi
    fi

    # Fallback: directly copy the script
    echo -e "${CYAN}setup script not found or failed. Updating horizon-cli.sh directly...${NC}"
    new_bin=$(find "$tmpdir" -type f -name 'horizon-cli.sh' ! -name '*.tar.gz' ! -name '*.zip' | head -1)
    [[ -z "$new_bin" ]] && new_bin=$(find "$tmpdir" -type f -name 'horizon-cli*' ! -name '*.tar.gz' ! -name '*.zip' | head -1)
    
    if [[ -z "$new_bin" ]]; then
        err "horizon-cli.sh not found in TUI archive."
        rm -rf "$tmpdir"; return 1
    fi

    cp -f "$new_bin" "$SCRIPT_SELF"
    chmod +x "$SCRIPT_SELF"
    echo "$version" > "$VERSION_FILE"
    CLI_VERSION="$version"
    ok "TUI updated to $version (takes effect on next launch)."
    rm -rf "$tmpdir"
    return 0
}

# ─────────────────────────────────────────────────────────────
# Auto-update: TUI (startup)
# ─────────────────────────────────────────────────────────────
update_launcher() {
    local force="${1:-false}"
    if [[ "${HORIZON_NO_TUI_UPDATE:-0}" == "1" ]]; then return 0; fi
    if ! command -v curl >/dev/null 2>&1; then
        warn "curl not found – skipping TUI update check."
        return 0
    fi

    local remote_ver
    remote_ver=$(fetch_latest_tui_version)
    if [[ -z "$remote_ver" ]]; then
        warn "Could not fetch remote version. Skipping TUI update check."
        return 0
    fi

    version_compare "$CLI_VERSION" "$remote_ver"
    local cmp=$?
    if [[ "$force" != "true" && $cmp -ne 1 ]]; then return 0; fi

    install_tui_version "$remote_ver"
}

# ─────────────────────────────────────────────────────────────
# Auto-update: Horizon launcher & game
# ─────────────────────────────────────────────────────────────
force_update_launcher() {
    if [[ ! -x "$HORIZON_EXE" ]]; then
        err "Launcher executable not found at $HORIZON_EXE"
        return 1
    fi
    echo -e "${CYAN}Running 'horizon-launcher update'..."
    echo -e "${DIM}  Note: The launcher may print 'Horizon: up to date.' for the game${NC}"
    echo -e "${DIM}  before it starts downloading the new launcher binary.${NC}"
    
    ( cd "$HORIZON_DIR" && "./$PROGRAM_NAME" update )
    local rc=$?
    if [[ $rc -eq 0 ]]; then
        ok "Launcher update finished."
        get_launcher_version
        [[ -n "$LAUNCHER_VERSION" ]] && ok "Launcher now reports: $LAUNCHER_VERSION"
    else
        warn "horizon-launcher update exited with code $rc."
    fi
    return $rc
}

update_horizon_launcher() {
    local force="${1:-false}"
    if [[ "${HORIZON_NO_LAUNCHER_UPDATE:-0}" == "1" ]]; then return 0; fi

    if [[ "$force" == "true" ]] || launcher_needs_forced_update; then
        if [[ "$force" != "true" && -n "$LAUNCHER_VERSION" ]]; then
            echo -e "${CYAN}Detected old launcher version ($LAUNCHER_VERSION); forcing update...${NC}"
        fi
        force_update_launcher
        return 0
    fi

    echo -e "${CYAN}Checking for Horizon launcher/game update...${NC}"

    local check_json
    check_json=$( cd "$HORIZON_DIR" && "./$PROGRAM_NAME" update --check --json 2>/dev/null )
    if [[ -z "$check_json" ]]; then
        warn "Could not query launcher update status (is the launcher runnable?)."
        return 0
    fi

    local current_ver="" remote_launcher="" current_game="" remote_game=""
    if command -v jq >/dev/null 2>&1; then
        current_ver=$(echo "$check_json" | jq -r '.launcher_current // empty' 2>/dev/null)
        remote_launcher=$(echo "$check_json" | jq -r '.launcher // empty' 2>/dev/null)
        current_game=$(echo "$check_json" | jq -r '.game_current // empty' 2>/dev/null)
        remote_game=$(echo "$check_json" | jq -r '.game // empty' 2>/dev/null)
    else
        current_ver=$(echo "$check_json" | sed -n 's/.*"launcher_current"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
        remote_launcher=$(echo "$check_json" | sed -n 's/.*"launcher"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
        current_game=$(echo "$check_json" | sed -n 's/.*"game_current"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
        remote_game=$(echo "$check_json" | sed -n 's/.*"game"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
    fi

    [[ "$remote_launcher" == "null" ]] && remote_launcher=""
    [[ "$remote_game" == "null" ]] && remote_game=""

    if [[ -z "$remote_launcher" && -z "$remote_game" ]]; then
        ok "Horizon launcher and game are up-to-date."
        return 0
    fi

    local updates=()
    [[ -n "$remote_launcher" ]] && updates+=("Launcher: ${current_ver:-?} -> $remote_launcher")
    [[ -n "$remote_game" ]] && updates+=("Game: ${current_game:-?} -> $remote_game")

    echo -e "${CYAN}Updates available:${NC}"
    for u in "${updates[@]}"; do echo -e "  - $u"; done

    force_update_launcher
    return 0
}

# ─────────────────────────────────────────────────────────────
# Log Viewer Page
# ─────────────────────────────────────────────────────────────
page_logs() {
    clear_screen
    echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
    echo -e "${BOLD}${PURPLE}  Execution Log Viewer${NC}"
    echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
    if [[ -f "$HORIZON_LOG" ]]; then
        if command -v less >/dev/null 2>&1; then
            less -R "$HORIZON_LOG"
        else
            cat "$HORIZON_LOG"
        fi
    else
        echo "Log file not found."
    fi
    echo ""
    read -rp "Press Enter to return..."
}

# ─────────────────────────────────────────────────────────────
# Update Manager page (TUI + Launcher)
# ─────────────────────────────────────────────────────────────
page_check_update() {
    local -a tui_versions=()
    local launcher_current=""
    local launcher_available=""
    local game_current=""
    local game_available=""
    local tui_loaded=0
    local launcher_loaded=0

    while true; do
        if (( !launcher_loaded )); then
            clear_screen
            echo -e "${CYAN}Querying launcher update status...${NC}"
            launcher_current=""
            launcher_available=""
            game_current=""
            game_available=""
            local check_json
            check_json=$( cd "$HORIZON_DIR" && "./$PROGRAM_NAME" update --check --json 2>/dev/null )
            if [[ -n "$check_json" ]]; then
                if command -v jq >/dev/null 2>&1; then
                    launcher_current=$(echo "$check_json" | jq -r '.launcher_current // empty' 2>/dev/null)
                    launcher_available=$(echo "$check_json" | jq -r '.launcher // empty' 2>/dev/null)
                    game_current=$(echo "$check_json" | jq -r '.game_current // empty' 2>/dev/null)
                    game_available=$(echo "$check_json" | jq -r '.game // empty' 2>/dev/null)
                else
                    launcher_current=$(echo "$check_json" | sed -n 's/.*"launcher_current"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
                    launcher_available=$(echo "$check_json" | sed -n 's/.*"launcher"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
                    game_current=$(echo "$check_json" | sed -n 's/.*"game_current"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
                    game_available=$(echo "$check_json" | sed -n 's/.*"game"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
                fi
            fi
            [[ "$launcher_available" == "null" ]] && launcher_available=""
            [[ "$game_available" == "null" ]] && game_available=""
            if [[ -z "$launcher_current" && -n "$LAUNCHER_VERSION" ]]; then
                launcher_current="$LAUNCHER_VERSION"
            fi
            launcher_loaded=1
        fi

        if (( !tui_loaded )); then
            clear_screen
            echo -e "${CYAN}Loading TUI releases from GitHub...${NC}"
            mapfile -t tui_versions < <(fetch_tui_releases)
            tui_loaded=1
        fi

        clear_screen
        echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
        echo -e "${BOLD}${PURPLE}  Update Manager${NC}"
        echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
        echo ""

        echo -e "${BOLD}${CYAN}-- Launcher & Game --${NC}"
        echo -e "  ${DIM}Source: ${LAUNCHER_SOURCE}${NC}"
        echo -e "  ${DIM}Mirror: ${LAUNCHER_MIRROR}${NC}"
        echo -e "  Current: ${GREEN}${launcher_current:-unknown}${NC}"
        
        local l0_version="" l0_status=""
        if [[ -n "$launcher_available" ]]; then
            l0_version="$launcher_available"
            l0_status=" ${YELLOW}(update available)${NC}"
        elif [[ -n "$launcher_current" ]]; then
            l0_version="$launcher_current"
            l0_status=" ${GREEN}(installed / up to date)${NC}"
        fi
        if [[ -n "$l0_version" ]]; then
            echo -e "  ${BOLD}[L0]${NC} ${CYAN}${l0_version}${NC}${l0_status}"
        else
            echo -e "  ${YELLOW}(could not query launcher version — is it runnable?)${NC}"
        fi

        local g0_version="" g0_status=""
        if [[ -n "$game_available" ]]; then
            g0_version="$game_available"
            g0_status=" ${YELLOW}(update available)${NC}"
        elif [[ -n "$game_current" ]]; then
            g0_version="$game_current"
            g0_status=" ${GREEN}(installed / up to date)${NC}"
        fi
        if [[ -n "$g0_version" ]]; then
            echo -e "  ${BOLD}[G0]${NC} ${CYAN}${g0_version}${NC}${g0_status}"
        fi

        if [[ -n "$launcher_current" ]] && launcher_needs_forced_update; then
            echo -e "  ${YELLOW}Note: Version looks old (pre-0.2.109); --check may be unreliable.${NC}"
            echo -e "  ${YELLOW}      'update launcher l0' will still force-update.${NC}"
        fi
        echo ""

        echo -e "${BOLD}${CYAN}-- TUI --${NC}"
        echo -e "  ${DIM}Source: ${TUI_SOURCE}${NC}"
        echo -e "  Current: ${GREEN}${CLI_VERSION}${NC}"
        if [[ ${#tui_versions[@]} -eq 0 ]]; then
            echo -e "  ${YELLOW}(could not load release list from GitHub)${NC}"
        else
            local i
            for i in "${!tui_versions[@]}"; do
                local tag="[T$i]"
                local ver="${tui_versions[$i]}"
                if [[ "$ver" == "$CLI_VERSION" ]]; then
                    echo -e "  ${BOLD}${tag}${NC} ${CYAN}${ver}${NC} ${GREEN}(installed)${NC}"
                else
                    echo -e "  ${BOLD}${tag}${NC} ${CYAN}${ver}${NC}"
                fi
            done
        fi
        echo ""

        echo "──────────────────────────────────────────────────────────────────"
        echo -e "${BOLD}Commands:${NC}"
        echo -e "  ${CYAN}update tui <id|version>${NC}       - Install TUI version  (e.g. 'update tui t3' or 'update tui 0.1.3')"
        echo -e "  ${CYAN}update launcher <id|version>${NC}  - Update Horizon Launcher (e.g. 'update launcher l0')"
        echo -e "  ${CYAN}check tui update${NC}              - Refresh TUI release list"
        echo -e "  ${CYAN}check launcher update${NC}         - Refresh launcher update status"
        echo -e "  ${YELLOW}Exit${NC}                          - Return to main menu"
        echo "──────────────────────────────────────────────────────────────────"
        echo -e "${DIM}Note: launcher update installs newer game build + launcher. Restart launcher afterwards.${NC}"
        echo -e "${DIM}      TUI update takes effect on next launch of horizon-cli.sh.${NC}"
        echo -en "${BOLD}${CYAN}update> ${NC}"
        read -r cmd
        [[ -z "$cmd" ]] && continue

        case "$cmd" in
            "check tui update"|"check tui"|"check-update-tui")
                tui_loaded=0
                ;;
            "check launcher update"|"check launcher"|"check-update-launcher")
                launcher_loaded=0
                ;;
            "update tui"|"update tui "*)
                local target="${cmd#update tui}"
                target="${target# }"

                if [[ -z "$target" ]]; then
                    echo -e "${YELLOW}Usage: update tui <id|version>  (e.g. 'update tui t3' or 'update tui 0.1.3')${NC}"
                    sleep 2; continue
                fi

                if [[ ${#tui_versions[@]} -eq 0 ]]; then
                    echo -e "${RED}No TUI releases loaded. Try 'check tui update' first.${NC}"
                    sleep 2; continue
                fi

                local resolved=""
                if [[ "$target" =~ ^[Tt]([0-9]+)$ ]]; then
                    local idx="${BASH_REMATCH[1]}"
                    if (( idx >= 0 && idx < ${#tui_versions[@]} )); then
                        resolved="${tui_versions[$idx]}"
                    fi
                else
                    local v
                    for v in "${tui_versions[@]}"; do
                        [[ "$v" == "$target" ]] && { resolved="$v"; break; }
                    done
                    if [[ -z "$resolved" && "$target" =~ ^[0-9]+\.[0-9]+\.[0-9]+ ]]; then
                        resolved="$target"
                    fi
                fi

                if [[ -z "$resolved" ]]; then
                    echo -e "${RED}Invalid TUI id/version: '$target'${NC}"
                    sleep 2; continue
                fi

                clear_screen
                install_tui_version "$resolved" || true
                echo ""
                read -rp "Press Enter to return..."
                tui_loaded=0
                ;;
            "update launcher"|"update launcher "*)
                local target="${cmd#update launcher}"
                target="${target# }"

                if [[ -z "$l0_version" ]]; then
                    echo -e "${RED}No launcher version available (launcher not runnable?).${NC}"
                    sleep 2; continue
                fi

                local resolved=""
                if [[ -z "$target" ]]; then
                    resolved="$l0_version"
                elif [[ "$target" =~ ^[Ll]0?$ ]]; then
                    resolved="$l0_version"
                elif [[ "$target" == "$l0_version" ]]; then
                    resolved="$l0_version"
                elif [[ -n "$launcher_current" && "$target" == "$launcher_current" ]]; then
                    echo -e "${GREEN}Launcher is already at '$launcher_current'.${NC}"
                    sleep 2; continue
                else
                    echo -e "${RED}Invalid launcher id/version: '$target'${NC}"
                    echo -e "${DIM}Available: [L0] $l0_version${NC}"
                    read -rp "Press Enter..."
                    continue
                fi

                if [[ -z "$launcher_available" && -z "$game_available" ]]; then
                    echo -e "${GREEN}Launcher and game are already up to date.${NC}"
                    sleep 2; continue
                fi

                clear_screen
                force_update_launcher || true
                echo ""
                read -rp "Press Enter to return..."
                launcher_loaded=0
                ;;
            update|"")
                tui_loaded=0
                launcher_loaded=0
                ;;
            Exit|exit|0)
                return 0
                ;;
            *)
                echo -e "${RED}Unknown command: '$cmd'${NC}"
                sleep 1
                ;;
        esac
    done
}

# ─────────────────────────────────────────────────────────────
# Version Selection UI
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
        mapfile -t available_v < <(echo "$all_json" | jq -r '.[]? | .tag' 2>/dev/null)
    else
        mapfile -t installed_v < <(echo "$installed_json" | awk -F'"' '/"installed": \[/ { in_arr=1; next } in_arr && /\]/ { in_arr=0 } in_arr { if ($2 != "") print $2 }')
        mapfile -t available_v < <(echo "$all_json" | awk -F'"' '/"tag":/ { print $4 }')
    fi

    if [[ ${#installed_v[@]} -eq 0 && ${#available_v[@]} -eq 0 ]]; then
        warn "No versions found or failed to parse JSON output."
        echo -e "${DIM}Tip: type 'where' from the login screen to inspect context.${NC}"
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
        [[ -n "$search_filter" ]] && echo -e "${YELLOW}Active Search: $search_filter${NC}"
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
            SELECTED_VERSION=""; break
        elif [[ "$v_cmd" =~ ^sel\ (.*) ]]; then
            local cat=$(echo "${BASH_REMATCH[1]}" | tr '[:upper:]' '[:lower:]')
            if [[ "$cat" == "installed" || "$cat" == "install" ]]; then current_category="installed"
            elif [[ "$cat" == "available" ]]; then current_category="available"
            else echo -e "${RED}Invalid category.${NC}"; sleep 1; continue; fi
            search_filter=""
        elif [[ "$v_cmd" =~ ^search\ (.*) ]]; then
            search_filter="${BASH_REMATCH[1]}"
        elif [[ "$v_cmd" == "clear" ]]; then
            search_filter=""; current_category=""
        elif [[ -n "$current_category" ]]; then
            local -a target_list=()
            if [[ "$current_category" == "installed" ]]; then target_list=("${i_filtered[@]}")
            else target_list=("${a_filtered[@]}")
            fi
            if [[ "$v_cmd" =~ ^[0-9]+$ ]]; then
                local idx=$((v_cmd - 1))
                if (( idx >= 0 && idx < ${#target_list[@]} )); then
                    SELECTED_VERSION="${target_list[$idx]}"; break
                else
                    echo -e "${RED}Invalid number.${NC}"; sleep 1
                fi
            else
                local found=0
                for item in "${target_list[@]}"; do
                    [[ "$item" == "$v_cmd" ]] && { SELECTED_VERSION="$item"; found=1; break; }
                done
                (( found )) && break || { echo -e "${RED}Version not found.${NC}"; sleep 1; }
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
            echo "Name cannot be empty."; sleep 1; continue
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
                echo "Invalid loader."; sleep 1; continue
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
# Versions Page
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
            installed_v=(); available_v=()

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
            [[ -z "$search_filter" || "$v" == *"$search_filter"* ]] && i_filtered+=("$v")
        done
        for v in "${available_v[@]}"; do
            [[ -z "$search_filter" || "$v" == *"$search_filter"* ]] && a_filtered+=("$v")
        done

        echo -e "\n${BOLD}${CYAN}--- Installed ---${NC}"
        if [[ ${#i_filtered[@]} -eq 0 ]]; then echo "  (None)"; else
            for i in "${!i_filtered[@]}"; do
                echo -e "  ${BOLD}[$((i+1))]${NC} ${YELLOW}${i_filtered[$i]}${NC} (Installed)"
            done
        fi

        echo -e "\n${BOLD}${GREEN}--- Available ---${NC}"
        if [[ ${#a_filtered[@]} -eq 0 ]]; then echo "  (None)"; else
            for i in "${!a_filtered[@]}"; do
                echo -e "  ${BOLD}[$((i+1))]${NC} ${YELLOW}${a_filtered[$i]}${NC} (Available)"
            done
        fi

        echo "──────────────────────────────────────────────────────────────────"
        [[ -n "$search_filter" ]] && echo -e "${YELLOW}Active Search: $search_filter${NC}"
        echo -e "${BOLD}Commands:${NC}"
        echo -e "  ${CYAN}prepare <id>${NC}     - Prepare an installed version"
        echo -e "  ${RED}remove -i <id>${NC}   - Remove an installed version"
        echo -e "  ${RED}remove -a <id>${NC}   - Remove an available version"
        echo -e "  ${CYAN}search <term>${NC}    - Filter the list"
        echo -e "  ${CYAN}clear${NC}            - Clear search filter"
        echo -e "  ${CYAN}refresh (r)${NC}      - Re-fetch from launcher"
        echo -e "  ${YELLOW}Exit${NC}             - Return to main menu"

        echo -en "${BOLD}${CYAN}Versions> ${NC}"
        read -r v_cmd
        [[ -z "$v_cmd" ]] && continue

        if [[ "$v_cmd" == "Exit" || "$v_cmd" == "exit" || "$v_cmd" == "0" || "$v_cmd" == "cancel" ]]; then
            break
        elif [[ "$v_cmd" == "clear" ]]; then
            search_filter=""
        elif [[ "$v_cmd" == "refresh" || "$v_cmd" == "r" ]]; then
            need_fetch=1
        elif [[ "$v_cmd" =~ ^search\ (.*) ]]; then
            search_filter="${BASH_REMATCH[1]}"
        elif [[ "$v_cmd" =~ ^prepare\ (.*) ]]; then
            local target="${BASH_REMATCH[1]}"
            local resolved=""
            if [[ "$target" =~ ^[0-9]+$ ]]; then
                local idx=$((target - 1))
                if (( idx >= 0 && idx < ${#i_filtered[@]} )); then resolved="${i_filtered[$idx]}"
                elif (( idx >= 0 && idx < ${#a_filtered[@]} )); then resolved="${a_filtered[$idx]}"
                fi
            else
                for item in "${i_filtered[@]}"; do [[ "$item" == "$target" ]] && { resolved="$item"; break; }; done
                [[ -z "$resolved" ]] && for item in "${a_filtered[@]}"; do [[ "$item" == "$target" ]] && { resolved="$item"; break; }; done
            fi
            if [[ -n "$resolved" ]]; then
                clear_screen
                echo "Preparing version '$resolved'..."
                run_hz prepare --version "$resolved"
                echo "──────────────────────────────────────────────────────────"
                read -rp "Press Enter to return..."
            else
                echo -e "${RED}Version '$target' not found in current list.${NC}"; sleep 2
            fi
        elif [[ "$v_cmd" =~ ^remove\ (.*) ]]; then
            local cmd_args="${BASH_REMATCH[1]}"
            local target=""; local type="installed"
            if [[ "$cmd_args" == -i\ * ]]; then target="${cmd_args#-i }"
            elif [[ "$cmd_args" == --installed\ * ]]; then target="${cmd_args#--installed }"
            elif [[ "$cmd_args" == -a\ * ]]; then target="${cmd_args#-a }"; type="available"
            elif [[ "$cmd_args" == --available\ * ]]; then target="${cmd_args#--available }"; type="available"
            else target="$cmd_args"
            fi

            local resolved=""
            local -a check_list=()
            [[ "$type" == "installed" ]] && check_list=("${i_filtered[@]}") || check_list=("${a_filtered[@]}")

            if [[ "$target" =~ ^[0-9]+$ ]]; then
                local idx=$((target - 1))
                (( idx >= 0 && idx < ${#check_list[@]} )) && resolved="${check_list[$idx]}"
            else
                for item in "${check_list[@]}"; do [[ "$item" == "$target" ]] && { resolved="$item"; break; }; done
            fi

            if [[ -n "$resolved" ]]; then
                clear_screen
                echo "Removing $type version '$resolved'..."
                run_hz remove "$resolved"
                need_fetch=1
                echo "──────────────────────────────────────────────────────────"
                read -rp "Press Enter to return..."
            else
                echo -e "${RED}Version '$target' not found in $type list.${NC}"; sleep 2
            fi
        else
            echo -e "${RED}Unknown command.${NC}"; sleep 1
        fi
    done
}

# ─────────────────────────────────────────────────────────────
# Edit Instance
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
                echo -en "${BOLD}${CYAN}New Name: ${NC}"; read -r new_name
                if [[ -n "$new_name" ]]; then
                    run_hz instance rename "$SELECTED_INSTANCE" "$new_name"
                    SELECTED_INSTANCE="$new_name"
                fi
                read -rp "Press Enter to continue..." ;;
            2)
                echo -en "${BOLD}${CYAN}Group Name (leave empty to clear): ${NC}"; read -r group_name
                run_hz instance group "$SELECTED_INSTANCE" "$group_name"
                read -rp "Press Enter to continue..." ;;
            3)
                echo -en "${BOLD}${CYAN}Icon Path (leave empty to clear): ${NC}"; read -r icon_path
                run_hz instance icon "$SELECTED_INSTANCE" "$icon_path"
                read -rp "Press Enter to continue..." ;;
            4)
                fetch_and_select_version "manage"
                [[ -n "$SELECTED_VERSION" ]] && run_hz instance version "$SELECTED_INSTANCE" "$SELECTED_VERSION"
                read -rp "Press Enter to continue..." ;;
            5)
                echo -en "${BOLD}${CYAN}Launch Command (e.g. --width 1920 --height 1080): ${NC}"; read -r launch_cmd
                run_hz instance launch "$SELECTED_INSTANCE" $launch_cmd
                read -rp "Press Enter to continue..." ;;
            6)
                echo -en "${BOLD}${CYAN}Java Arguments (e.g. -Xmx4G -Xms2G): ${NC}"; read -r java_args
                run_hz instance java "$SELECTED_INSTANCE" $java_args
                read -rp "Press Enter to continue..." ;;
            7)
                run_hz instance select "$SELECTED_INSTANCE"
                read -rp "Press Enter to continue..." ;;
            8)
                local config_file="$HOME/.local/share/horizon-launcher/instances.json"
                if [[ -f "$config_file" ]]; then
                    clear_screen
                    echo "Opening $config_file in editor..."; sleep 1
                    "${EDITOR:-nano}" "$config_file"
                else
                    echo -e "${RED}instances.json not found at $config_file${NC}"
                    read -rp "Press Enter to return..."
                fi
                ;;
            Exit|exit|0) return ;;
            *) echo -e "${RED}Invalid option.${NC}"; sleep 1 ;;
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
            edit|e) page_edit_instance ;;
            duplicate|d)
                echo -en "${BOLD}${CYAN}Enter new name for duplicate: ${NC}"; read -r new_name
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
                    echo -en "${BOLD}${CYAN}format> ${NC}"; read -r format_choice

                    local format="" ext="" filter_label="" filter_pattern=""
                    case "$format_choice" in
                        1) format="mrpack"; ext=".mrpack"; filter_label="Modrinth Pack (*.mrpack)"; filter_pattern="*.mrpack" ;;
                        2) format="zip";    ext=".zip";    filter_label="Zip Archive (*.zip)";       filter_pattern="*.zip" ;;
                        Exit|exit|0) echo "Cancelled."; sleep 1; break ;;
                        *) echo "Invalid choice."; sleep 1; continue ;;
                    esac

                    local start_dir="$HOME"
                    [[ -d "$HOME/Downloads" ]] && start_dir="$HOME/Downloads"
                    local safe_name="${SELECTED_INSTANCE//[^A-Za-z0-9._-]/_}"
                    local default_out="${safe_name}${ext}"

                    echo -e "${CYAN}Opening file dialog — choose where to save...${NC}"
                    local out_file
                    out_file="$(gui_save_file "$default_out" "Export $SELECTED_INSTANCE" "$start_dir" "$filter_label" "$filter_pattern")"

                    if [[ -z "$out_file" ]]; then
                        echo -e "${YELLOW}Export cancelled.${NC}"
                        read -rp "Try a different format? [y/N]: " retry
                        [[ "$retry" =~ ^[Yy]$ ]] && continue || break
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
                    cat > "$desktop_file" <<EOF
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
                echo -en "${BOLD}${RED}Are you sure you want to delete $SELECTED_INSTANCE? [y/N]: ${NC}"; read -r confirm
                if [[ "$confirm" =~ ^[Yy]$ ]]; then
                    run_hz instance delete "$SELECTED_INSTANCE"
                    echo -e "${GREEN}Instance deleted.${NC}"
                    read -rp "Press Enter to return to list..."
                    return 0
                fi
                ;;
            Exit|exit|0) return 0 ;;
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
                                local tmp="${mod_line#*(}"; slug="${tmp%%)*}"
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
                            [[ "$mods_output" != *"$f"* ]] && echo -e "  ${GREEN}$f${NC}"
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
                            read -rp "Press Enter to continue..." ;;
                        update\ all|ua)
                            echo -e "${YELLOW}Updating all mods...${NC}"
                            echo -en "${BOLD}${CYAN}Proceed with update? [y/N]: ${NC}"; read -r u_confirm
                            [[ "$u_confirm" =~ ^[Yy]$ ]] && run_hz mods update --instance "$SELECTED_INSTANCE"
                            read -rp "Press Enter to continue..." ;;
                        update\ *)
                            local target="${m_cmd#update }"; local resolved=""
                            if [[ "$target" =~ ^[0-9]+$ ]]; then
                                local idx=$((target - 1))
                                (( idx >= 0 && idx < ${#mod_slugs[@]} )) && resolved="${mod_slugs[$idx]}"
                            else resolved="$target"; fi
                            if [[ -n "$resolved" ]]; then
                                echo "Updating mod '$resolved'..."
                                run_hz mods update "$resolved" --instance "$SELECTED_INSTANCE"
                            else echo -e "${RED}Invalid mod ID.${NC}"; fi
                            read -rp "Press Enter to continue..." ;;
                        remove\ *)
                            local target="${m_cmd#remove }"; local resolved=""
                            if [[ "$target" =~ ^[0-9]+$ ]]; then
                                local idx=$((target - 1))
                                (( idx >= 0 && idx < ${#mod_slugs[@]} )) && resolved="${mod_slugs[$idx]}"
                            else resolved="$target"; fi
                            if [[ -n "$resolved" ]]; then
                                echo "Removing mod '$resolved'..."
                                run_hz mods remove "$resolved" --instance "$SELECTED_INSTANCE"
                            else echo -e "${RED}Invalid mod ID.${NC}"; fi
                            read -rp "Press Enter to continue..." ;;
                        build|rebuild|r)
                            local b_args=("native-build" "--instance" "$SELECTED_INSTANCE" "--trust-native-code")
                            if [[ "$m_cmd" == "build" ]]; then
                                clear_screen
                                echo -e "${BOLD}Build Options for $SELECTED_INSTANCE:${NC}"
                                echo -e "  ${CYAN}1)${NC} Build on current installed version"
                                echo -e "  ${CYAN}2)${NC} Build on a specific installed version"
                                echo -e "  ${RED}Exit)${NC} Cancel"
                                echo -en "${BOLD}${CYAN}choice> ${NC}"; read -r b_opt
                                [[ "$b_opt" == "Exit" || "$b_opt" == "exit" || "$b_opt" == "0" ]] && continue
                                if [[ "$b_opt" == "2" ]]; then
                                    echo -e "\n${CYAN}Installed base versions:${NC}"
                                    run_hz_silent versions --installed --json | jq -r '.installed[]' | grep -v native- | nl -w2 -s') ' 2>/dev/null
                                    echo -en "${BOLD}${CYAN}Enter base version tag: ${NC}"; read -r base_tag
                                    b_args+=("--version" "$base_tag")
                                fi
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
                            read -rp "Press Enter to continue..." ;;
                        *) echo -e "${RED}Unknown command.${NC}"; sleep 1 ;;
                    esac
                done
                ;;
            2|worlds)
                clear_screen; echo -e "${BOLD}── Worlds ──${NC}"; run_hz worlds list --instance "$SELECTED_INSTANCE"
                echo ""; read -rp "Press Enter to return..." ;;
            3|servers)
                clear_screen; echo -e "${BOLD}── Saved Servers ──${NC}"; run_hz multiplayer list --instance "$SELECTED_INSTANCE"
                echo ""; read -rp "Press Enter to return..." ;;
            4|packs)
                clear_screen; echo -e "${BOLD}── Resource Packs ──${NC}"; run_hz packs list --instance "$SELECTED_INSTANCE"
                echo ""; read -rp "Press Enter to return..." ;;
            5|shaders)
                clear_screen; echo -e "${BOLD}── Shaders ──${NC}"; run_hz packs list --instance "$SELECTED_INSTANCE"
                echo ""; read -rp "Press Enter to return..." ;;
            6|screenshots)
                clear_screen; echo -e "${BOLD}── Screenshots ──${NC}"; run_hz screenshots list --instance "$SELECTED_INSTANCE"
                echo ""; read -rp "Press Enter to return..." ;;
            7|log)
                clear_screen; echo -e "${BOLD}── Log ──${NC}"; run_hz logs "$SELECTED_INSTANCE" 2>/dev/null || run_hz logs
                echo ""; read -rp "Press Enter to return..." ;;
            *) echo "Unknown command."; sleep 1 ;;
        esac
    done
}

# ─────────────────────────────────────────────────────────────
# Instances page
# ─────────────────────────────────────────────────────────────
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
        echo -e "Type '${CYAN}refresh (r)${NC}' to re-fetch."
        echo -e "Type ${YELLOW}Exit${NC} to log out and return to Login Screen."
        echo "──────────────────────────────────────────────────────────────────"

        echo -en "${BOLD}${CYAN}instances> ${NC}"
        read -r cmd
        [[ -z "$cmd" ]] && continue

        if [[ "$cmd" == "Exit" || "$cmd" == "exit" || "$cmd" == "0" ]]; then
            return 0
        elif [[ "$cmd" == "create" ]]; then
            page_create_instance
        elif [[ "$cmd" == "refresh" || "$cmd" == "r" ]]; then
            continue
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
            [[ "${ids[$i]}" == "$target" ]] && { selected_idx=$i; break; }
        done
    fi

    if (( selected_idx != -1 )); then
        SELECTED_INSTANCE="${ids[$selected_idx]}"
        SELECTED_PATH="${paths[$selected_idx]}"
        IS_JAVA_INSTANCE="${javas[$selected_idx]}"
        page_instance_menu
    else
        echo -e "${RED}Instance '$target' not found.${NC}"; sleep 2
    fi
}

# ─────────────────────────────────────────────────────────────
# Servers page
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
                srv_names+=("$name"); srv_running+=("$running")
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
            [[ -z "$raw_out" ]] && echo "No servers found."
        fi

        echo ""
        echo -e "Type '${CYAN}sel <number>${NC}' or '${CYAN}sel <name>${NC}' to select a server."
        echo -e "Type '${CYAN}create${NC}' to open the Create Server wizard."
        echo -e "Type '${CYAN}refresh (r)${NC}' to re-fetch."
        echo -e "Type ${YELLOW}Exit${NC} to return to Main Menu."
        echo "──────────────────────────────────────────────────────────────────"

        echo -en "${BOLD}${CYAN}servers> ${NC}"
        read -r cmd
        [[ -z "$cmd" ]] && continue

        if [[ "$cmd" == "Exit" || "$cmd" == "exit" || "$cmd" == "0" ]]; then
            return 0
        elif [[ "$cmd" == "create" ]]; then
            page_create_server
        elif [[ "$cmd" == "refresh" || "$cmd" == "r" ]]; then
            continue
        elif [[ "$cmd" =~ ^sel\ (.*) ]]; then
            local target="${BASH_REMATCH[1]}"
            local idx=-1
            if [[ "$target" =~ ^[0-9]+$ ]] && (( target >= 1 && target <= ${#srv_names[@]} )); then
                idx=$((target-1))
            else
                for i in "${!srv_names[@]}"; do
                    [[ "${srv_names[$i]}" == "$target" ]] && { idx=$i; break; }
                done
            fi
            if (( idx != -1 )); then
                SELECTED_SERVER="${srv_names[$idx]}"
                page_server_menu
            else
                echo "Server not found."; sleep 2
            fi
        elif [[ "$cmd" =~ ^[0-9]+$ ]] && (( cmd >= 1 && cmd <= ${#srv_names[@]} )); then
            local idx=$((cmd-1))
            SELECTED_SERVER="${srv_names[$idx]}"
            page_server_menu
        else
            echo "Unknown command."; sleep 1
        fi
    done
}

# ─────────────────────────────────────────────────────────────
# Server detail menu
# ─────────────────────────────────────────────────────────────
page_server_menu() {
    while true; do
        clear_screen
        local srv_json=$(run_hz_silent servers list --json 2>/dev/null)
        local is_running="false"
        if command -v jq >/dev/null 2>&1 && [[ -n "$srv_json" && "$srv_json" != *"error"* ]]; then
            local phase=$(echo "$srv_json" | jq -r ".[] | select(.name == \"$SELECTED_SERVER\") | .phase")
            [[ "$phase" == "running" ]] && is_running="true"
        fi

        local status_tag
        [[ "$is_running" == "true" ]] && status_tag="${GREEN}[Running]${NC}" || status_tag="${RED}[Stopped]${NC}"
        echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
        echo -e "${BOLD}${PURPLE}  Server: ${WHITE}$SELECTED_SERVER${NC} $status_tag"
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
                    read -rp "Press Enter to return..."; continue
                fi
                clear_screen
                echo "Opening server in a new terminal window..."

                local srv_script="/tmp/horizon_srv_${SELECTED_SERVER//[^A-Za-z0-9._-]/_}.sh"
                cat > "$srv_script" <<EOF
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
                    command -v "$t" >/dev/null 2>&1 && { term="$t"; break; }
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
                sleep 2 ;;
            start)
                [[ "$is_running" == "true" ]] && { echo -e "${YELLOW}Server is already running.${NC}"; read -rp "Press Enter to return..."; continue; }
                clear_screen; echo "Starting $SELECTED_SERVER in background..."
                run_hz servers run "$SELECTED_SERVER" -- start
                echo "──────────────────────────────────────────────────────────"; read -rp "Press Enter to return..." ;;
            stop)
                [[ "$is_running" == "false" ]] && { echo -e "${YELLOW}Server is not running.${NC}"; read -rp "Press Enter to return..."; continue; }
                clear_screen; echo "Stopping $SELECTED_SERVER..."
                run_hz servers run "$SELECTED_SERVER" -- stop
                echo "──────────────────────────────────────────────────────────"; read -rp "Press Enter to return..." ;;
            restart)
                clear_screen; echo "Restarting $SELECTED_SERVER..."
                run_hz servers run "$SELECTED_SERVER" -- restart
                echo "──────────────────────────────────────────────────────────"; read -rp "Press Enter to return..." ;;
            status)
                clear_screen; echo -e "${BOLD}Status for $SELECTED_SERVER:${NC}"
                run_hz servers run "$SELECTED_SERVER" -- status
                echo "──────────────────────────────────────────────────────────"; read -rp "Press Enter to return..." ;;
            cmd)
                echo -en "${BOLD}${CYAN}Enter console command: ${NC}"; read -r srv_cmd
                [[ -n "$srv_cmd" ]] && run_hz servers run "$SELECTED_SERVER" -- cmd "$srv_cmd"
                read -rp "Press Enter to return..." ;;
            logs)
                clear_screen; echo -e "${BOLD}Logs for $SELECTED_SERVER:${NC}"
                run_hz servers run "$SELECTED_SERVER" -- logs
                echo "──────────────────────────────────────────────────────────"; read -rp "Press Enter to return..." ;;
            "logs -f")
                clear_screen; echo -e "${BOLD}Following logs for $SELECTED_SERVER (Ctrl+C to stop):${NC}"
                run_hz servers run "$SELECTED_SERVER" -- logs -f
                echo "──────────────────────────────────────────────────────────"; read -rp "Press Enter to return..." ;;
            players)
                clear_screen; echo -e "${BOLD}Players online:${NC}"
                run_hz servers run "$SELECTED_SERVER" -- players
                echo "──────────────────────────────────────────────────────────"; read -rp "Press Enter to return..." ;;
            op)
                echo -en "${BOLD}${CYAN}Player name to OP: ${NC}"; read -r p_name
                [[ -n "$p_name" ]] && run_hz servers run "$SELECTED_SERVER" -- op "$p_name"
                read -rp "Press Enter to return..." ;;
            deop)
                echo -en "${BOLD}${CYAN}Player name to DEOP: ${NC}"; read -r p_name
                [[ -n "$p_name" ]] && run_hz servers run "$SELECTED_SERVER" -- deop "$p_name"
                read -rp "Press Enter to return..." ;;
            whitelist)
                clear_screen
                echo -e "${BOLD}Whitelist Management for $SELECTED_SERVER:${NC}"
                echo -e "  ${CYAN}on${NC}        - Enable whitelist"
                echo -e "  ${CYAN}off${NC}       - Disable whitelist"
                echo -e "  ${CYAN}list${NC}      - Show whitelisted players"
                echo -e "  ${CYAN}add${NC} NAME  - Add player to whitelist"
                echo -e "  ${CYAN}remove${NC} NAME - Remove player from whitelist"
                echo -e "  ${RED}Exit${NC}      - Cancel"
                echo -en "${BOLD}${CYAN}whitelist> ${NC}"; read -r wl_cmd
                case "$wl_cmd" in
                    on) run_hz servers run "$SELECTED_SERVER" -- whitelist on ;;
                    off) run_hz servers run "$SELECTED_SERVER" -- whitelist off ;;
                    list) run_hz servers run "$SELECTED_SERVER" -- whitelist list ;;
                    add) echo -en "${BOLD}${CYAN}Player name: ${NC}"; read -r p_name
                         [[ -n "$p_name" ]] && run_hz servers run "$SELECTED_SERVER" -- whitelist add "$p_name" ;;
                    remove) echo -en "${BOLD}${CYAN}Player name: ${NC}"; read -r p_name
                            [[ -n "$p_name" ]] && run_hz servers run "$SELECTED_SERVER" -- whitelist remove "$p_name" ;;
                esac
                read -rp "Press Enter to return..." ;;
            kick) echo -en "${BOLD}${CYAN}Player to kick: ${NC}"; read -r p_name
                  [[ -n "$p_name" ]] && run_hz servers run "$SELECTED_SERVER" -- kick "$p_name"
                  read -rp "Press Enter to return..." ;;
            ban) echo -en "${BOLD}${CYAN}Player to ban: ${NC}"; read -r p_name
                 [[ -n "$p_name" ]] && run_hz servers run "$SELECTED_SERVER" -- ban "$p_name"
                 read -rp "Press Enter to return..." ;;
            pardon) echo -en "${BOLD}${CYAN}Player to pardon: ${NC}"; read -r p_name
                    [[ -n "$p_name" ]] && run_hz servers run "$SELECTED_SERVER" -- pardon "$p_name"
                    read -rp "Press Enter to return..." ;;
            ban-ip) echo -en "${BOLD}${CYAN}IP to ban: ${NC}"; read -r ip_addr
                    [[ -n "$ip_addr" ]] && run_hz servers run "$SELECTED_SERVER" -- ban-ip "$ip_addr"
                    read -rp "Press Enter to return..." ;;
            pardon-ip) echo -en "${BOLD}${CYAN}IP to pardon: ${NC}"; read -r ip_addr
                       [[ -n "$ip_addr" ]] && run_hz servers run "$SELECTED_SERVER" -- pardon-ip "$ip_addr"
                       read -rp "Press Enter to return..." ;;
            backup)
                clear_screen; echo "Creating backup for $SELECTED_SERVER..."
                run_hz servers run "$SELECTED_SERVER" -- backup
                echo "──────────────────────────────────────────────────────────"; read -rp "Press Enter to return..." ;;
            backups)
                clear_screen; echo -e "${BOLD}Backups for $SELECTED_SERVER:${NC}"
                run_hz servers run "$SELECTED_SERVER" -- backups
                echo "──────────────────────────────────────────────────────────"; read -rp "Press Enter to return..." ;;
            restore)
                echo -en "${BOLD}${CYAN}Backup name to restore: ${NC}"; read -r b_name
                [[ -n "$b_name" ]] && run_hz servers run "$SELECTED_SERVER" -- restore "$b_name"
                read -rp "Press Enter to return..." ;;
            config)
                clear_screen; echo -e "${BOLD}Config for $SELECTED_SERVER:${NC}"
                run_hz servers run "$SELECTED_SERVER" -- config
                echo "──────────────────────────────────────────────────────────"; read -rp "Press Enter to return..." ;;
            "config set")
                echo -en "${BOLD}${CYAN}Enter KEY=VALUE: ${NC}"; read -r kv
                [[ -n "$kv" ]] && run_hz servers run "$SELECTED_SERVER" -- config set "$kv"
                read -rp "Press Enter to return..." ;;
            panel)
                clear_screen; echo "Generating panel link for $SELECTED_SERVER..."
                run_hz servers run "$SELECTED_SERVER" -- panel
                echo "──────────────────────────────────────────────────────────"; read -rp "Press Enter to return..." ;;
            update)
                clear_screen; echo "Updating $SELECTED_SERVER..."
                run_hz servers run "$SELECTED_SERVER" -- update
                echo "──────────────────────────────────────────────────────────"; read -rp "Press Enter to return..." ;;
            rollback)
                clear_screen; echo "Rolling back $SELECTED_SERVER..."
                run_hz servers run "$SELECTED_SERVER" -- rollback
                echo "──────────────────────────────────────────────────────────"; read -rp "Press Enter to return..." ;;
            init)
                clear_screen; echo "Initializing server files for $SELECTED_SERVER..."
                run_hz servers run "$SELECTED_SERVER" -- init
                echo "──────────────────────────────────────────────────────────"; read -rp "Press Enter to return..." ;;
            "service install")
                clear_screen; echo "Installing service for $SELECTED_SERVER..."
                run_hz servers run "$SELECTED_SERVER" -- service install
                echo "──────────────────────────────────────────────────────────"; read -rp "Press Enter to return..." ;;
            setup|set-up)
                clear_screen; echo "Setting up server files..."
                run_hz servers set-up
                echo "──────────────────────────────────────────────────────────"; read -rp "Press Enter to return..." ;;
            delete)
                echo -en "${BOLD}${RED}Are you sure you want to delete $SELECTED_SERVER and its files? [y/N]: ${NC}"; read -r confirm
                if [[ "$confirm" =~ ^[Yy]$ ]]; then
                    local srv_dir=$(run_hz_silent servers list --json | jq -r ".[] | select(.name == \"$SELECTED_SERVER\") | .dir")
                    run_hz servers forget "$SELECTED_SERVER"
                    [[ -n "$srv_dir" && "$srv_dir" != "null" ]] && rm -rf "$srv_dir"
                    echo -e "${GREEN}Server deleted.${NC}"
                    read -rp "Press Enter to return..."; return 0
                fi
                read -rp "Press Enter to return..." ;;
            forget)
                echo -en "${BOLD}${RED}Are you sure you want to forget $SELECTED_SERVER? [y/N]: ${NC}"; read -r confirm
                [[ "$confirm" =~ ^[Yy]$ ]] && run_hz servers forget "$SELECTED_SERVER"
                read -rp "Press Enter to return..." ;;
            Exit|exit|0) return 0 ;;
            *) echo "Unknown command."; sleep 1 ;;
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

    echo -en "${BOLD}${CYAN}Server Name: ${NC}"; read -r srv_name
    if [[ -z "$srv_name" ]]; then echo "Name cannot be empty."; sleep 1; return; fi

    local args=("servers" "create" "--name" "$srv_name")

    echo -en "${BOLD}${CYAN}Seed (optional): ${NC}"; read -r seed
    [[ -n "$seed" ]] && args+=("--seed" "$seed")

    echo -en "${BOLD}${CYAN}Mode (survival/creative/adventure/spectator) (optional): ${NC}"; read -r mode
    [[ -n "$mode" ]] && args+=("--mode" "$(echo "$mode" | tr '[:upper:]' '[:lower:]')")

    echo -en "${BOLD}${CYAN}Difficulty (peaceful/easy/normal/hard) (optional): ${NC}"; read -r difficulty
    [[ -n "$difficulty" ]] && args+=("--difficulty" "$(echo "$difficulty" | tr '[:upper:]' '[:lower:]')")

    echo -en "${BOLD}${CYAN}Max Players (optional): ${NC}"; read -r max_players
    if [[ -n "$max_players" ]]; then
        if [[ "$max_players" =~ ^[0-9]+$ ]] && (( max_players <= 4294967295 )); then
            args+=("--max-players" "$max_players")
        else
            echo -e "${RED}Invalid max players. Must be a number between 0 and 4294967295. Using default.${NC}"
            sleep 2
        fi
    fi

    echo -en "${BOLD}${CYAN}Accept EULA? [y/N]: ${NC}"; read -r accept_eula
    [[ "$accept_eula" =~ ^[Yy]$ ]] && args+=("--accept-eula")

    echo -en "${BOLD}${CYAN}Offline Mode? [y/N]: ${NC}"; read -r offline
    [[ "$offline" =~ ^[Yy]$ ]] && args+=("--offline")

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
            if [[ -n "$_tmp_meta" ]]; then _tmp_meta+=$'\n'"$line"; else _tmp_meta="$line"; fi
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
        [[ -n "$everything_flag" ]] && echo -e "  Show All: ${CYAN}Yes${NC}" || echo -e "  Show All: ${CYAN}No${NC}"
        echo "──────────────────────────────────────────────────────────────────"
        echo -e "${BOLD}Commands:${NC}"
        echo "  [Enter]          - Refresh / Load registry"
        echo -e "  search <term>    - Search by name/keyword ${YELLOW}(Max 20, use specific words)${NC}"
        echo "  kind <type>      - mods, modpack, resourcepack, shaderpack"
        echo "  cat <category>   - Filter by category"
        echo "  tag <tag>        - Filter by tag (e.g., #port, #horizon)"
        echo "  sort <method>    - Best match, Downloads, Newest, Updated"
        echo "  all              - Toggle show all versions (--everything)"
        echo "  install <id>     - Install a mod (ID, number, or slug)"
        echo "  clear            - Clear all filters"
        echo -e "  ${YELLOW}Exit${NC}             - Return to Main Menu"
        echo "──────────────────────────────────────────────────────────────────"

        if (( need_fetch )); then
            res_headers=(); res_slugs=(); res_meta=(); res_sources=()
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
        [[ "$kind_filter" == "resourcepack" ]] && echo -e "${DIM}  Horizon: ${hz_count}  |  Modrinth: ${mr_count}${NC}"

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
                [[ -n "${res_meta[$i]}" ]] && output_str+="${res_meta[$i]}\n"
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
        if [[ -z "$cmd" ]]; then need_fetch=1; continue; fi

        case "$cmd" in
            search\ *) search_query="${cmd#search }"; need_fetch=1 ;;
            kind\ *)
                local k="${cmd#kind }"
                if [[ "$k" == "mods" || "$k" == "modpack" || "$k" == "resourcepack" || "$k" == "shaderpack" ]]; then
                    kind_filter="$k"; need_fetch=1
                else echo "Invalid kind. Use: mods, modpack, resourcepack, shaderpack"; sleep 2; fi
                ;;
            cat\ *) category_filter="${cmd#cat }"; need_fetch=1 ;;
            tag\ *) tag_filter="${cmd#tag }"; need_fetch=1 ;;
            sort\ *) sort_filter="${cmd#sort }" ;;
            all) [[ -n "$everything_flag" ]] && everything_flag="" || everything_flag="--everything"; need_fetch=1 ;;
            clear) kind_filter="mods"; category_filter=""; tag_filter=""; everything_flag=""; sort_filter="Best match"; search_query=""; need_fetch=1 ;;
            install\ *)
                local mod_input="${cmd#install }"
                if [[ -z "$mod_input" ]]; then
                    echo -en "${BOLD}${CYAN}Enter mod ID, number, or slug to install: ${NC}"; read -r mod_input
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
                        echo -e "${RED}Invalid number '$mod_input'. Not in current list.${NC}"; sleep 2; continue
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
                    read -rp "Press Enter to continue..."; continue
                fi

                clear_screen
                echo -e "${BOLD}Select an instance to install '$target_slug' into:${NC}"
                for i in "${!inst_names[@]}"; do echo "  $((i+1))) ${inst_names[$i]}"; done
                echo -e "  ${RED}Exit)${NC} Cancel"
                echo -en "${BOLD}${CYAN}select instance> ${NC}"; read -r sel_idx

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
                            echo -en "${BOLD}${CYAN}choice> ${NC}"; read -r b_opt

                            local b_args=("native-build" "--instance" "$target_inst" "--trust-native-code")
                            if [[ "$b_opt" == "2" ]]; then
                                echo -e "\n${CYAN}Installed base versions:${NC}"
                                run_hz_silent versions --installed --json | jq -r '.installed[]' | grep -v native- | nl -w2 -s') ' 2>/dev/null
                                echo -en "${BOLD}${CYAN}Enter base version tag: ${NC}"; read -r base_tag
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
                    echo "Cancelled."; sleep 1
                fi
                ;;
            Exit|exit|0) return 0 ;;
            *) echo "Unknown command."; sleep 1 ;;
        esac
    done
}

# ─────────────────────────────────────────────────────────────
# Main menu
# ─────────────────────────────────────────────────────────────
page_main_menu() {
    while true; do
        clear_screen
        echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
        if [[ -n "$CLI_VERSION" ]]; then
            echo -e "${BOLD}${PURPLE}  Horizon Launcher Cli (${CLI_VERSION}) -- Main Menu${NC}"
        else
            echo -e "${BOLD}${PURPLE}  Horizon Launcher Cli -- Main Menu${NC}"
        fi
        [[ -n "$LAUNCHER_VERSION" ]] && echo -e "${DIM}  Launcher: $LAUNCHER_VERSION${NC}"
        write_launcher_context "true"
        echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
        echo -e "${BOLD}Tabs:${NC}"
        echo -e "  ${CYAN}1) Instances${NC}"
        echo -e "  ${CYAN}2) Mods${NC}"
        echo -e "  ${CYAN}3) Servers${NC}"
        echo -e "  ${CYAN}4) Skins${NC}"
        echo -e "  ${CYAN}5) Versions${NC}"
        echo -e "  ${CYAN}update${NC} - Update Manager (TUI + Launcher)"
        echo -e "  ${CYAN}logs${NC}   - View launcher execution log"
        echo -e "  ${CYAN}where${NC}  - Show launcher context (exe/cwd/log)"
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
                read -rp "Press Enter to return..." ;;
            5|versions|Versions) page_versions ;;
            update|checkupdate|CheckUpdate|updates) page_check_update ;;
            logs|log) page_logs ;;
            where|ctx|context)
                clear_screen
                write_launcher_context
                echo ""
                read -rp "Press Enter to return..." ;;
            Exit|exit|0) return 0 ;;
            *) echo "Invalid tab."; sleep 1 ;;
        esac
    done
}

# ─────────────────────────────────────────────────────────────
# Account detection
# ─────────────────────────────────────────────────────────────
account_list_json() {
    local raw
    raw=$(run_hz_silent account list --json 2>/dev/null)
    if [[ -z "$raw" ]]; then printf '[]\n'; return; fi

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
        if [[ -n "$parsed" ]]; then printf '%s\n' "$parsed"; return; fi
    fi

    local plain
    plain=$(run_hz_silent account list 2>/dev/null)
    if [[ -z "$plain" ]]; then printf '[]\n'; return; fi
    if [[ "$plain" =~ [Nn]ot\ signed\ in ]] || [[ "$plain" =~ [Nn]o\ accounts ]]; then
        printf '[]\n'; return
    fi

    local name=""
    while IFS= read -r line; do
        if [[ "$line" =~ Signed\ in\ as\ (.+)$ ]]; then
            name="${BASH_REMATCH[1]}"
            name="${name%"${name##*[![:space:]]}"}"
            break
        fi
    done <<< "$plain"

    if [[ -n "$name" ]]; then
        if command -v jq >/dev/null 2>&1; then
            jq -n --arg n "$name" '[{name: $n}]'
        else
            printf '[{"name":"%s"}]\n' "$name"
        fi
        return
    fi

    if [[ "$plain" =~ (^|[^A-Za-z])Ready([^A-Za-z]|$) ]]; then
        if command -v jq >/dev/null 2>&1; then
            jq -n '[{name: "(signed in)"}]'
        else
            printf '[{"name":"(signed in)"}]\n'
        fi
        return
    fi

    printf '[]\n'
}

has_account() {
    local list
    list=$(account_list_json)
    [[ "$list" != "[]" && -n "$list" ]]
}

show_sign_in_failure_help() {
    local out="${1:-$LAST_HZ_OUTPUT}"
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
        local ans; read -r ans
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
            $all_ok && echo -e "${YELLOW}Network OK but sign-in failed — check system clock / AV / firewall.${NC}" \
                     || echo -e "${YELLOW}Fix DNS/network/proxy for the FAILing hosts, then retry.${NC}"
        fi
    elif [[ -n "$out" ]]; then
        echo -e "${DIM}Last launcher output:${NC}"
        echo "$out"
    fi
}

# ─────────────────────────────────────────────────────────────
# Login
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
        [[ "$account_json" != "[]" && -n "$account_json" ]] && has=true

        if [[ "$has" == "true" ]]; then
            echo -e "${BOLD}Signed-in account(s):${NC}"
            if command -v jq >/dev/null 2>&1; then
                echo "$account_json" | jq -r '.[] | "  " + (.name // .username // .email // "(unknown)") + (if .selected then " (selected)" else "" end) + (if .authentication.state then " [" + .authentication.state + "]" else "" end)'
                if echo "$account_json" | jq -e '.[] | select(.authentication.state == "needs_refresh")' >/dev/null 2>&1; then
                    echo -e "\n${YELLOW}[WARN] Your session needs a refresh. Use 'switch' to re-authenticate.${NC}"
                fi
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
            echo -e "  ${CYAN}update${NC}   - Update Manager (TUI + Launcher)"
            echo -e "  ${CYAN}logs${NC}     - View execution log"
            echo -e "  ${CYAN}where${NC}    - Show launcher context (exe/cwd/log)"
            echo -e "  ${YELLOW}Exit${NC}     - Quit program"
            echo -en "${BOLD}${CYAN}> ${NC}"
            read -r ans

            if [[ -z "$ans" ]]; then
                return 0
            elif [[ "$ans" == "switch" ]]; then
                clear_screen
                echo -e "${CYAN}Starting sign-in process... Complete the login in your browser.${NC}"
                run_hz_interactive account sign-in
                echo ""
                if [[ "$LAST_HZ_OUTPUT" == *"Signed in as"* ]] || [[ "$LAST_HZ_OUTPUT" == *"Success"* ]]; then
                    echo -e "${GREEN}Sign-in successful.${NC}"
                    sleep 1
                else
                    show_sign_in_failure_help
                    read -rp "Press Enter after you have finished logging in..."
                fi
                return 0
            elif [[ "$ans" == "list" ]]; then
                continue
            elif [[ "$ans" == "update" || "$ans" == "checkupdate" || "$ans" == "CheckUpdate" ]]; then
                page_check_update
            elif [[ "$ans" == "logs" || "$ans" == "log" ]]; then
                page_logs
            elif [[ "$ans" == "where" || "$ans" == "ctx" ]]; then
                clear_screen; write_launcher_context; echo ""
                read -rp "Press Enter to return..."
            elif [[ "$ans" == "Exit" || "$ans" == "exit" || "$ans" == "0" ]]; then
                clear_screen; exit 0
            fi
        else
            echo -e "${YELLOW}No account is signed in for this user on this machine.${NC}"
            echo -e "${CYAN}Starting sign-in process... Complete the login in your browser.${NC}"
            run_hz_interactive account sign-in
            echo ""

            if [[ "$LAST_HZ_OUTPUT" == *"Signed in as"* ]] || [[ "$LAST_HZ_OUTPUT" == *"Success"* ]]; then
                echo -e "${GREEN}Sign-in successful.${NC}"
                sleep 1
                return 0
            fi

            if has_account; then
                echo -e "${GREEN}Sign-in successful.${NC}"
                sleep 1
                return 0
            fi

            show_sign_in_failure_help
            local ans
            read -rp "Press Enter to retry, 'list' to refresh, 'update' for Update Manager, 'logs' for log, 'where' for context, or 'Exit' to quit: " ans
            if [[ "$ans" == "Exit" || "$ans" == "exit" || "$ans" == "0" ]]; then
                clear_screen; exit 0
            fi
            if [[ "$ans" == "update" || "$ans" == "checkupdate" || "$ans" == "CheckUpdate" ]]; then
                page_check_update
            fi
            if [[ "$ans" == "logs" || "$ans" == "log" ]]; then
                page_logs
            fi
            if [[ "$ans" == "where" || "$ans" == "ctx" ]]; then
                clear_screen; write_launcher_context; echo ""
                read -rp "Press Enter to return..."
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
    get_launcher_version

    clear_screen
    echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
    echo -e "${BOLD}${PURPLE}  Horizon CLI${NC}"
    echo -e "${BOLD}${PURPLE}══════════════════════════════════════════════════════════════════${NC}"
    write_launcher_context
    echo -e "${DIM}  (type 'where' from any prompt to see this again; 'update' to open Update Manager)${NC}"
    echo ""
    sleep 1.2

    if [[ ! -f "$VERSION_FILE" ]]; then
        echo -e "${CYAN}First run – checking for updates...${NC}"
        update_launcher "true"
    elif [[ "${HORIZON_FORCE_TUI_UPDATE:-false}" == "true" ]]; then
        update_launcher "true"
    else
        update_launcher "false"
    fi

    update_horizon_launcher
    get_launcher_version

    while true; do
        page_login
        page_main_menu
    done
}

main "$@"