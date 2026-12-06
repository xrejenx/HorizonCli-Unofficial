#!/usr/bin/env bash
# setup.sh — HorizonCLI Installer for Linux
set -euo pipefail

# ---------- Configuration ----------
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
WIN_DIR="$SCRIPT_DIR/windows"

SCRIPT_SRC="$WIN_DIR/horizon-cli.ps1"
[ -f "$SCRIPT_SRC" ] || SCRIPT_SRC="$WIN_DIR/horizon-cli_BXE38Z.ps1"

ICON_SRC="$SCRIPT_DIR/icon/horizontui.png"
[ -f "$ICON_SRC" ] || ICON_SRC="$WIN_DIR/icon/horizontui.png"

if [ ! -f "$SCRIPT_SRC" ]; then
    echo "[FAIL] Could not find horizon-cli.ps1 inside \"$WIN_DIR/\"!"
    exit 1
fi

XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
XDG_BIN_HOME="$HOME/.local/bin"

CONF_DIR="$XDG_CONFIG_HOME/horizon-cli"
CONF_FILE="$CONF_DIR/path.conf"

PROG="horizon-launcher"

echo "========================================================"
echo "  HorizonCLI Setup (Linux)"
echo "========================================================"
echo "Searching for horizon-launcher..."

# ---------- Helper ----------
find_prog() {
    local dir="$1" ext
    [ -d "$dir" ] || return 1
    for ext in "" ".sh" ".exe" ".cmd" ".bat" ".ps1"; do
        if [ -f "$dir/$PROG$ext" ]; then
            printf '%s' "$dir"
            return 0
        fi
    done
    return 1
}

HORIZON_DIR=""

# ---------- 1. Cached config ----------
if [ -f "$CONF_FILE" ]; then
    cached="$(tr -d '\r\n' < "$CONF_FILE")"
    if [ -n "$cached" ]; then
        if d="$(find_prog "$cached")"; then
            HORIZON_DIR="$d"
        fi
    fi
fi

# ---------- 2. Search common locations ----------
if [ -z "$HORIZON_DIR" ]; then
    search_paths=(
        "$HOME"
        "$HOME/Downloads"
        "$HOME/Desktop"
        "$HOME/Documents"
        "$HOME/Applications"
        "$HOME/.local/bin"
        "/opt"
        "/usr/local/bin"
    )
    found=()
    for base in "${search_paths[@]}"; do
        [ -d "$base" ] || continue
        count=0
        while IFS= read -r hit; do
            found+=("$hit")
            count=$((count + 1))
            if [ "$count" -ge 5 ]; then break; fi
        done < <(find "$base" -maxdepth 5 -type f \
            \( -name 'horizon-launcher' -o -name 'horizon-launcher.sh' \
               -o -name 'horizon-launcher.exe' -o -name 'horizon-launcher.cmd' \
               -o -name 'horizon-launcher.bat' -o -name 'horizon-launcher.ps1' \) \
            2>/dev/null)
        if [ "${#found[@]}" -gt 0 ]; then break; fi
    done

    if [ "${#found[@]}" -eq 1 ]; then
        HORIZON_DIR="$(dirname -- "${found[0]}")"
    elif [ "${#found[@]}" -gt 1 ]; then
        echo "Multiple horizon-launcher executables found:"
        for i in "${!found[@]}"; do
            echo "  [$((i+1))] ${found[$i]}"
        done
        read -r -p "Select [1-${#found[@]}] or 0 to enter manually: " choice
        if [[ "$choice" =~ ^[0-9]+$ ]] && [ "$choice" -ge 1 ] && [ "$choice" -le "${#found[@]}" ]; then
            HORIZON_DIR="$(dirname -- "${found[$((choice-1))]}")"
        fi
    fi
fi

# ---------- 3. Manual fallback ----------
while [ -z "$HORIZON_DIR" ]; do
    read -r -p "Could not auto-locate. Enter path to horizon-launcher or its folder: " inp || exit 1
    [ -z "$inp" ] && exit 1
    inp="${inp%\"}"; inp="${inp#\"}"
    inp="${inp%\'}"; inp="${inp#\'}"
    case "$inp" in
        "~") inp="$HOME" ;;
        "~/"*) inp="$HOME/${inp#\~/}" ;;
    esac
    if [ -f "$inp" ]; then
        case "$(basename -- "$inp")" in
            horizon-launcher*)
                HORIZON_DIR="$(dirname -- "$(realpath -- "$inp")")"
                ;;
        esac
    elif [ -d "$inp" ]; then
        if d="$(find_prog "$inp")"; then
            HORIZON_DIR="$d"
        fi
    fi
    [ -z "$HORIZON_DIR" ] && echo "[FAIL] Invalid path."
done

echo "[ OK ] Target Horizon folder: $HORIZON_DIR"

# ---------- Save cached path ----------
mkdir -p "$CONF_DIR"
printf '%s' "$HORIZON_DIR" > "$CONF_FILE"

# ---------- 4. Copy script ----------
DEST_DIR="$HORIZON_DIR/xrejenx/horizon/tui"
mkdir -p "$DEST_DIR"
DEST_PS1="$DEST_DIR/horizon-cli.ps1"
cp -f -- "$SCRIPT_SRC" "$DEST_PS1"
echo "[ OK ] Copied script to: $DEST_PS1"

# ---------- 5. Copy icon ----------
ICON_PATH=""
if [ -f "$ICON_SRC" ]; then
    cp -f -- "$ICON_SRC" "$DEST_DIR/horizontui.png"
    ICON_PATH="$DEST_DIR/horizontui.png"
    echo "[ OK ] Copied icon to: $ICON_PATH"
else
    echo "[WARN] icon/horizontui.png not found, using default icon." >&2
fi

# ---------- 6. Check pwsh ----------
if ! command -v pwsh >/dev/null 2>&1; then
    echo "[WARN] pwsh (PowerShell 7+) not found. HorizonCLI needs it to run." >&2
    echo "       Install: https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-linux" >&2
fi

# ---------- 7. Create CLI wrapper in ~/.local/bin ----------
mkdir -p "$XDG_BIN_HOME"
WRAPPER="$XDG_BIN_HOME/horizon-cli"
cat > "$WRAPPER" <<EOF
#!/usr/bin/env bash
exec pwsh -NoProfile -ExecutionPolicy Bypass -File "$DEST_PS1" "\$@"
EOF
chmod +x "$WRAPPER"
echo "[ OK ] Created launcher: $WRAPPER"

# ---------- 8. App-menu entry (.desktop) ----------
APPS_DIR="$XDG_DATA_HOME/applications"
mkdir -p "$APPS_DIR"
DESKTOP_FILE="$APPS_DIR/HorizonCLI.desktop"
{
    echo "[Desktop Entry]"
    echo "Version=1.0"
    echo "Type=Application"
    echo "Name=HorizonCLI"
    echo "Comment=HorizonCLI Terminal"
    echo "Exec=$WRAPPER"
    echo "Path=$DEST_DIR"
    echo "Terminal=true"
    echo "Categories=Utility;TerminalEmulator;"
    echo "StartupNotify=true"
    [ -n "$ICON_PATH" ] && echo "Icon=$ICON_PATH"
} > "$DESKTOP_FILE"
chmod +x "$DESKTOP_FILE"
echo "[ OK ] Created app menu entry: $DESKTOP_FILE"

if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$APPS_DIR" 2>/dev/null || true
fi

# ---------- 9. Desktop shortcut ----------
DESKTOP_DIR="$HOME/Desktop"
if [ -d "$DESKTOP_DIR" ]; then
    DESKTOP_SHORTCUT="$DESKTOP_DIR/HorizonCLI.desktop"
    cp -f -- "$DESKTOP_FILE" "$DESKTOP_SHORTCUT"
    chmod +x "$DESKTOP_SHORTCUT"
    if command -v gio >/dev/null 2>&1; then
        gio set "$DESKTOP_SHORTCUT" metadata::trusted true 2>/dev/null || true
    fi
    echo "[ OK ] Created desktop shortcut: $DESKTOP_SHORTCUT"
fi

# ---------- 10. Shell integration ----------
# Priority: fish > zsh > bash; ask only if none of them is installed.
chosen_shell=""
if command -v fish >/dev/null 2>&1; then
    chosen_shell="fish"
elif command -v zsh >/dev/null 2>&1; then
    chosen_shell="zsh"
elif command -v bash >/dev/null 2>&1; then
    chosen_shell="bash"
fi

if [ -z "$chosen_shell" ]; then
    echo ""
    echo "No supported shell (bash / fish / zsh) detected."
    echo "Which shell do you use?"
    echo "  [1] bash   (default)"
    echo "  [2] fish"
    echo "  [3] zsh"
    echo "  [4] skip shell integration"
    read -r -p "Select [1-4, default=1]: " sc || sc=1
    case "${sc:-1}" in
        1) chosen_shell="bash" ;;
        2) chosen_shell="fish" ;;
        3) chosen_shell="zsh" ;;
        *) chosen_shell="" ;;
    esac
fi

BLOCK_START="# >>> horizon-cli setup >>>"
BLOCK_END="# <<< horizon-cli setup <<<"

add_block() {
    local rc="$1" content="$2"
    touch "$rc"
    if grep -qF "$BLOCK_START" "$rc"; then
        sed -i "\|$BLOCK_START|,\|$BLOCK_END|d" "$rc"
    fi
    {
        echo ""
        echo "$BLOCK_START"
        printf '%s\n' "$content"
        echo "$BLOCK_END"
    } >> "$rc"
}

if [ -n "$chosen_shell" ]; then
    echo "[ OK ] Setting up shell integration for: $chosen_shell"
    case "$chosen_shell" in
        fish)
            FISH_RC="$XDG_CONFIG_HOME/fish/config.fish"
            mkdir -p "$(dirname -- "$FISH_RC")"
            add_block "$FISH_RC" "function horizon-cli
    pwsh -NoProfile -ExecutionPolicy Bypass -File \"$DEST_PS1\" \$argv
end
alias horizonlauncher='horizon-cli'"
            echo "[ OK ] Added to $FISH_RC"
            ;;
        zsh)
            ZSH_RC="$HOME/.zshrc"
            add_block "$ZSH_RC" "horizon-cli() {
    pwsh -NoProfile -ExecutionPolicy Bypass -File \"$DEST_PS1\" \"\$@\"
}
alias horizonlauncher='horizon-cli'"
            echo "[ OK ] Added to $ZSH_RC"
            ;;
        bash)
            BASH_RC="$HOME/.bashrc"
            add_block "$BASH_RC" "horizon-cli() {
    pwsh -NoProfile -ExecutionPolicy Bypass -File \"$DEST_PS1\" \"\$@\"
}
alias horizonlauncher='horizon-cli'"
            echo "[ OK ] Added to $BASH_RC"
            ;;
    esac
else
    echo "[SKIP] Shell integration skipped."
fi

echo ""
echo "========================================================"
echo "  HorizonCLI installed successfully!"
echo "========================================================"