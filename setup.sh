#!/usr/bin/env bash
# setup.sh v3 — SH-ONLY mode. No pwsh. Ever.
set -euo pipefail

echo "========================================================"
echo "  HorizonCLI Setup (Linux) — SH MODE v3"
echo "========================================================"

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
LINUX_DIR="$SCRIPT_DIR/linux"
WIN_DIR="$SCRIPT_DIR/windows"

XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
XDG_BIN_HOME="$HOME/.local/bin"
CONF_DIR="$XDG_CONFIG_HOME/horizon-cli"
CONF_FILE="$CONF_DIR/path.conf"
PROG="horizon-launcher"

# ---------- 0. Find the .sh (refuse to continue without it) ----------
SCRIPT_SRC=""
for c in "$LINUX_DIR/horizon-cli.sh" "$SCRIPT_DIR/horizon-cli.sh"; do
    [ -f "$c" ] && { SCRIPT_SRC="$c"; break; }
done
if [ -z "$SCRIPT_SRC" ]; then
    echo "[FAIL] linux/horizon-cli.sh not found."
    echo "       Looked in: $LINUX_DIR/horizon-cli.sh"
    echo "                 $SCRIPT_DIR/horizon-cli.sh"
    exit 1
fi
echo "[ OK ] Script source: $SCRIPT_SRC"

ICON_SRC="$SCRIPT_DIR/icon/horizontui.png"
[ -f "$ICON_SRC" ] || ICON_SRC="$WIN_DIR/icon/horizontui.png"

# ---------- 1. Nuke old installs (this is what keeps biting you) ----------
echo "[..] Cleaning old HorizonCLI leftovers..."

clean_rc() {
    local rc="$1" tmp
    [ -f "$rc" ] || return 0
    tmp="$(mktemp)"
    awk '
        BEGIN{skip=0;infn=0;inbsh=0}
        /# >>> horizon-cli setup >>>/ {skip=1;next}
        /# <<< horizon-cli setup <<</ {skip=0;next}
        skip {next}
        /^[[:space:]]*function[[:space:]]+(horizon-cli|HorizonCli|horizonlauncher)[[:space:]]*$/ {infn=1;next}
        infn { if ($0 ~ /^[[:space:]]*end[[:space:]]*$/) infn=0; next }
        /^(horizon-cli|HorizonCli|horizonlauncher)[[:space:]]*\(\)[[:space:]]*\{/ {inbsh=1;next}
        inbsh { if ($0 ~ /^}/) inbsh=0; next }
        /pwsh.*horizon-cli\.ps1/ {next}
        /^[[:space:]]*alias[[:space:]]+(horizon-cli|HorizonCli|horizonlauncher)=/ {next}
        {print}
    ' "$rc" > "$tmp"
    if ! cmp -s "$rc" "$tmp"; then
        mv "$tmp" "$rc"
        echo "  [OK] Cleaned $rc"
    else
        rm -f "$tmp"
    fi
}
clean_rc "$XDG_CONFIG_HOME/fish/config.fish"
clean_rc "$HOME/.zshrc"
clean_rc "$HOME/.bashrc"

rm -f "$XDG_BIN_HOME/horizon-cli" "$XDG_BIN_HOME/HorizonCli" 2>/dev/null \
    && echo "  [OK] Removed old ~/.local/bin launchers" || true
rm -f "$XDG_DATA_HOME/applications/HorizonCLI.desktop" \
      "$XDG_DATA_HOME/applications/HorizonCli.desktop" 2>/dev/null || true
rm -f "$HOME/Desktop/HorizonCLI.desktop" \
      "$HOME/Desktop/HorizonCli.desktop" 2>/dev/null || true

# ---------- 2. Locate horizon-launcher ----------
find_prog() {
    local dir="$1" ext
    [ -d "$dir" ] || return 1
    for ext in "" ".sh" ".exe" ".cmd" ".bat" ".ps1"; do
        [ -f "$dir/$PROG$ext" ] && { printf '%s' "$dir"; return 0; }
    done
    return 1
}

HORIZON_DIR=""
echo "[..] Searching for horizon-launcher..."

if [ -f "$CONF_FILE" ]; then
    cached="$(tr -d '\r\n' < "$CONF_FILE")"
    [ -n "$cached" ] && HORIZON_DIR="$(find_prog "$cached" || true)"
fi

if [ -z "$HORIZON_DIR" ]; then
    search_paths=(
        "$HOME" "$HOME/Downloads" "$HOME/Desktop" "$HOME/Documents"
        "$HOME/Applications" "$HOME/.local/bin" "/opt" "/usr/local/bin"
    )
    found=()
    for base in "${search_paths[@]}"; do
        [ -d "$base" ] || continue
        count=0
        while IFS= read -r hit; do
            found+=("$hit"); count=$((count + 1))
            [ "$count" -ge 5 ] && break
        done < <(find "$base" -maxdepth 5 -type f \
            \( -name 'horizon-launcher' -o -name 'horizon-launcher.sh' \
               -o -name 'horizon-launcher.exe' -o -name 'horizon-launcher.cmd' \
               -o -name 'horizon-launcher.bat' -o -name 'horizon-launcher.ps1' \) 2>/dev/null)
        [ "${#found[@]}" -gt 0 ] && break
    done

    if   [ "${#found[@]}" -eq 1 ]; then HORIZON_DIR="$(dirname -- "${found[0]}")"
    elif [ "${#found[@]}" -gt 1 ]; then
        echo "Multiple found:"
        for i in "${!found[@]}"; do echo "  [$((i+1))] ${found[$i]}"; done
        read -r -p "Select [1-${#found[@]}] or 0 manual: " choice
        if [[ "$choice" =~ ^[0-9]+$ ]] && [ "$choice" -ge 1 ] && [ "$choice" -le "${#found[@]}" ]; then
            HORIZON_DIR="$(dirname -- "${found[$((choice-1))]}")"
        fi
    fi
fi

while [ -z "$HORIZON_DIR" ]; do
    read -r -p "Enter path to horizon-launcher or its folder: " inp || exit 1
    [ -z "$inp" ] && exit 1
    inp="${inp%\"}"; inp="${inp#\"}"; inp="${inp%\'}"; inp="${inp#\'}"
    case "$inp" in
        "~")   inp="$HOME" ;;
        "~/"*) inp="$HOME/${inp#\~/}" ;;
    esac
    if [ -f "$inp" ]; then
        case "$(basename -- "$inp")" in
            horizon-launcher*) HORIZON_DIR="$(dirname -- "$(realpath -- "$inp")")" ;;
        esac
    elif [ -d "$inp" ] && d="$(find_prog "$inp")"; then
        HORIZON_DIR="$d"
    fi
    [ -z "$HORIZON_DIR" ] && echo "[FAIL] Invalid path."
done

echo "[ OK ] Target Horizon folder: $HORIZON_DIR"
mkdir -p "$CONF_DIR"
printf '%s' "$HORIZON_DIR" > "$CONF_FILE"

# ---------- 3. Install the .sh ----------
DEST_DIR="$HORIZON_DIR/xrejenx/horizon/tui"
mkdir -p "$DEST_DIR"
DEST_SCRIPT="$DEST_DIR/horizon-cli.sh"
cp -f -- "$SCRIPT_SRC" "$DEST_SCRIPT"
head -1 "$DEST_SCRIPT" | grep -q '^#!' || sed -i '1i #!/usr/bin/env bash' "$DEST_SCRIPT"
chmod +x "$DEST_SCRIPT"
echo "[ OK ] Installed: $DEST_SCRIPT"

# ---------- 4. Icon ----------
ICON_PATH=""
if [ -f "$ICON_SRC" ]; then
    cp -f -- "$ICON_SRC" "$DEST_DIR/horizontui.png"
    ICON_PATH="$DEST_DIR/horizontui.png"
    echo "[ OK ] Icon: $ICON_PATH"
fi

# ---------- 5. Wrapper at ~/.local/bin/HorizonCli ----------
mkdir -p "$XDG_BIN_HOME"
WRAPPER="$XDG_BIN_HOME/HorizonCli"
cat > "$WRAPPER" <<EOF
#!/usr/bin/env bash
exec "$DEST_SCRIPT" "\$@"
EOF
chmod +x "$WRAPPER"
ln -sf HorizonCli "$XDG_BIN_HOME/horizon-cli"
echo "[ OK ] Launcher: $WRAPPER  (+ horizon-cli symlink)"

# ---------- 6. App menu ----------
APPS_DIR="$XDG_DATA_HOME/applications"
mkdir -p "$APPS_DIR"
DESKTOP_FILE="$APPS_DIR/HorizonCli.desktop"
{
    echo "[Desktop Entry]"
    echo "Version=1.0"
    echo "Type=Application"
    echo "Name=HorizonCli"
    echo "Comment=Unofficial Cli for Horizon"
    echo "Exec=$WRAPPER"
    echo "Path=$DEST_DIR"
    echo "Terminal=true"
    echo "Categories=Utility;TerminalEmulator;"
    echo "StartupNotify=true"
    [ -n "$ICON_PATH" ] && echo "Icon=$ICON_PATH"
} > "$DESKTOP_FILE"
chmod +x "$DESKTOP_FILE"
command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$APPS_DIR" 2>/dev/null || true
echo "[ OK ] App menu: $DESKTOP_FILE"

# ---------- 7. Desktop shortcut ----------
if [ -d "$HOME/Desktop" ]; then
    DS="$HOME/Desktop/HorizonCli.desktop"
    cp -f -- "$DESKTOP_FILE" "$DS"; chmod +x "$DS"
    command -v gio >/dev/null 2>&1 && gio set "$DS" metadata::trusted true 2>/dev/null || true
    echo "[ OK ] Desktop: $DS"
fi

# ---------- 8. Shell integration ----------
chosen=""
command -v fish >/dev/null 2>&1 && chosen="fish"
[ -z "$chosen" ] && command -v zsh >/dev/null 2>&1 && chosen="zsh"
[ -z "$chosen" ] && command -v bash >/dev/null 2>&1 && chosen="bash"

if [ -z "$chosen" ]; then
    echo "No shell detected. Use which?"
    echo "  [1] bash  [2] fish  [3] zsh  [4] skip"
    read -r -p "Select [1-4, default=1]: " sc || sc=1
    case "${sc:-1}" in
        1) chosen="bash" ;; 2) chosen="fish" ;; 3) chosen="zsh" ;; *) chosen="" ;;
    esac
fi

append_block() {
    local rc="$1" body="$2"
    touch "$rc"
    {
        echo ""
        echo "# >>> horizon-cli setup >>>"
        printf '%s\n' "$body"
        echo "# <<< horizon-cli setup <<<"
    } >> "$rc"
}

if [ -n "$chosen" ]; then
    echo "[ OK ] Shell integration: $chosen"
    case "$chosen" in
        fish)
            FISH_RC="$XDG_CONFIG_HOME/fish/config.fish"
            mkdir -p "$(dirname -- "$FISH_RC")"
            append_block "$FISH_RC" "function HorizonCli
    $WRAPPER \$argv
end
alias horizon-cli='HorizonCli'"
            echo "      → source $FISH_RC"
            ;;
        zsh)
            append_block "$HOME/.zshrc" "HorizonCli() {
    \"$WRAPPER\" \"\$@\"
}
alias horizon-cli='HorizonCli'"
            echo "      → source ~/.zshrc"
            ;;
        bash)
            append_block "$HOME/.bashrc" "HorizonCli() {
    \"$WRAPPER\" \"\$@\"
}
alias horizon-cli='HorizonCli'"
            echo "      → source ~/.bashrc"
            ;;
    esac
fi

# ---------- 9. Verify ----------
echo ""
echo "[..] Verification:"
grep -c 'pwsh' "$XDG_CONFIG_HOME/fish/config.fish" 2>/dev/null | \
    awk '{print "      fish config pwsh references: " $1}'
[ -x "$WRAPPER" ] && echo "      wrapper executable: yes" || echo "      wrapper executable: NO"
[ -f "$DEST_SCRIPT" ] && echo "      script installed:   yes" || echo "      script installed:   NO"

echo ""
echo "========================================================"
echo "  Done. Activate NOW in your current terminal:"
echo "    source ~/.config/fish/config.fish"
echo "  Then run:  HorizonCli    (or: horizon-cli)"
echo "========================================================"