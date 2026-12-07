#!/usr/bin/env bash
# setup.sh — HorizonCLI Installer (Linux, .sh-only, no pwsh)
set -euo pipefail

echo "========================================================"
echo "  HorizonCLI Setup (Linux)"
echo "========================================================"

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
LINUX_DIR="$SCRIPT_DIR/linux"

XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
XDG_BIN_HOME="$HOME/.local/bin"
CONF_DIR="$XDG_CONFIG_HOME/horizon-cli"
CONF_FILE="$CONF_DIR/path.conf"
FISH_DIR="$XDG_CONFIG_HOME/fish"
PROG="horizon-launcher"

# ---------- 0. Find the .sh (mandatory) ----------
SCRIPT_SRC=""
for c in "$LINUX_DIR/horizon-cli.sh" "$SCRIPT_DIR/horizon-cli.sh"; do
    [ -f "$c" ] && { SCRIPT_SRC="$c"; break; }
done
[ -z "$SCRIPT_SRC" ] && { echo "[FAIL] linux/horizon-cli.sh not found"; exit 1; }
echo "[ OK ] Script source: $SCRIPT_SRC"

# Version file — prefer next to the .sh, fall back to repo root
VERSION_SRC=""
for c in "$LINUX_DIR/.version.txt" "$SCRIPT_DIR/.version.txt"; do
    [ -f "$c" ] && { VERSION_SRC="$c"; break; }
done

# Source file — prefer next to the .sh, fall back to repo root
SOURCE_SRC=""
for c in "$LINUX_DIR/.source.txt" "$SCRIPT_DIR/.source.txt"; do
    [ -f "$c" ] && { SOURCE_SRC="$c"; break; }
done

ICON_SRC="$SCRIPT_DIR/icon/horizontui.png"
[ -f "$ICON_SRC" ] || ICON_SRC="$SCRIPT_DIR/windows/icon/horizontui.png"

# ---------- 1. Nuke EVERY possible old install ----------
echo "[..] Cleaning old installs..."

clean_rc() {
    local rc="$1" tmp
    [ -f "$rc" ] || return 0
    tmp="$(mktemp)"
    awk '
        BEGIN{skip=0;infn=0;inbsh=0}
        /# >>> horizon-cli setup >>>/ {skip=1;next}
        /# <<< horizon-cli setup <<</ {skip=0;next}
        skip{next}
        /^[[:space:]]*function[[:space:]]+(horizon-cli|HorizonCli|horizonlauncher)([[:space:]]|$)/ {infn=1;next}
        infn{if($0~/^[[:space:]]*end[[:space:]]*$/){infn=0};next}
        /^(horizon-cli|HorizonCli|horizonlauncher)[[:space:]]*\(\)[[:space:]]*\{/{inbsh=1;next}
        inbsh{if($0~/^}/){inbsh=0};next}
        /pwsh.*horizon-cli\.ps1/{next}
        /^[[:space:]]*(alias|abbr)[[:space:]]+(horizon-cli|HorizonCli|horizonlauncher)([[:space:]]|=)/ {next}
        {print}
    ' "$rc" > "$tmp"
    if ! cmp -s "$rc" "$tmp"; then mv "$tmp" "$rc"; echo "  [OK] Cleaned $rc"
    else rm -f "$tmp"; fi
}

clean_rc "$FISH_DIR/config.fish"
[ -d "$FISH_DIR/conf.d" ] && for f in "$FISH_DIR"/conf.d/*.fish; do [ -f "$f" ] && clean_rc "$f"; done

# Kill autoload function files (these are the sneaky ones that shadow bins)
rm -f "$FISH_DIR/functions/horizon-cli.fish" \
      "$FISH_DIR/functions/HorizonCli.fish" \
      "$FISH_DIR/functions/horizonlauncher.fish" 2>/dev/null \
    && echo "  [OK] Removed stale fish autoload functions" || true

clean_rc "$HOME/.zshrc"
clean_rc "$HOME/.bashrc"

rm -f "$XDG_BIN_HOME/horizon-cli" "$XDG_BIN_HOME/HorizonCli" 2>/dev/null && \
    echo "  [OK] Removed old ~/.local/bin entries" || true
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
            found+=("$hit"); count=$((count+1))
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
    case "$inp" in "~") inp="$HOME" ;; "~/"*) inp="$HOME/${inp#\~/}" ;; esac
    if [ -f "$inp" ]; then
        case "$(basename -- "$inp")" in horizon-launcher*) HORIZON_DIR="$(dirname -- "$(realpath -- "$inp")")" ;; esac
    elif [ -d "$inp" ] && d="$(find_prog "$inp")"; then HORIZON_DIR="$d"; fi
    [ -z "$HORIZON_DIR" ] && echo "[FAIL] Invalid path."
done

echo "[ OK ] Target: $HORIZON_DIR"
mkdir -p "$CONF_DIR"; printf '%s' "$HORIZON_DIR" > "$CONF_FILE"

# ---------- 3. Install .sh ----------
DEST_DIR="$HORIZON_DIR/xrejenx/horizon/tui"
mkdir -p "$DEST_DIR"
DEST_SCRIPT="$DEST_DIR/horizon-cli.sh"
cp -f -- "$SCRIPT_SRC" "$DEST_SCRIPT"
head -1 "$DEST_SCRIPT" | grep -q '^#!' || sed -i '1i #!/usr/bin/env bash' "$DEST_SCRIPT"
chmod +x "$DEST_SCRIPT"
echo "[ OK ] Installed: $DEST_SCRIPT"

# ---------- 3b. Copy .version.txt & .source.txt next to the installed script ----------
DEST_VER="$DEST_DIR/.version.txt"
if [ -n "$VERSION_SRC" ] && [ -f "$VERSION_SRC" ]; then
    cp -f -- "$VERSION_SRC" "$DEST_VER"
    VER_VAL="$(tr -d '\r\n[:space:]' < "$DEST_VER")"
    echo "[ OK ] Copied version file ($VER_VAL) to: $DEST_VER"
else
    echo "[WARN] .version.txt not found — TUI will start at v0.0.0 and self-update on first run."
fi

DEST_SOURCE="$DEST_DIR/.source.txt"
if [ -n "$SOURCE_SRC" ] && [ -f "$SOURCE_SRC" ]; then
    cp -f -- "$SOURCE_SRC" "$DEST_SOURCE"
    echo "[ OK ] Copied source file to: $DEST_SOURCE"
else
    cat > "$DEST_SOURCE" <<EOF
TUI_SOURCE="https://github.com/xrejenx/HorizonCli-Unofficial"
LAUNCHER_SOURCE="https://gitlab.com/horizon-rust/horizon"
LAUNCHER_MIRROR="https://dl.playhorizon.dev"
EOF
    echo "[ OK ] Created default source file at: $DEST_SOURCE"
fi

# ---------- 4. Icon ----------
ICON_PATH=""
if [ -f "$ICON_SRC" ]; then
    cp -f -- "$ICON_SRC" "$DEST_DIR/horizontui.png"
    ICON_PATH="$DEST_DIR/horizontui.png"
    echo "[ OK ] Icon: $ICON_PATH"
fi

# ---------- 5. Bin wrappers (THE ONLY entry points) ----------
mkdir -p "$XDG_BIN_HOME"
WRAPPER="$XDG_BIN_HOME/horizon-cli"
cat > "$WRAPPER" <<EOF
#!/usr/bin/env bash
# HorizonCli wrapper — installed by setup.sh
exec "$DEST_SCRIPT" "\$@"
EOF
chmod +x "$WRAPPER"
ln -sf horizon-cli "$XDG_BIN_HOME/HorizonCli"
echo "[ OK ] Binaries: $WRAPPER (+ HorizonCli symlink)"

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

# ---------- 8. Ensure ~/.local/bin is on PATH for the chosen shell ----------
chosen=""
command -v fish >/dev/null 2>&1 && chosen="fish"
[ -z "$chosen" ] && command -v zsh >/dev/null 2>&1 && chosen="zsh"
[ -z "$chosen" ] && command -v bash >/dev/null 2>&1 && chosen="bash"

if [ -z "$chosen" ]; then
    echo "No shell detected. Which do you use?"
    echo "  [1] bash  [2] fish  [3] zsh  [4] skip"
    read -r -p "Select [1-4, default=1]: " sc || sc=1
    case "${sc:-1}" in
        1) chosen="bash" ;; 2) chosen="fish" ;; 3) chosen="zsh" ;; *) chosen="" ;;
    esac
fi

if [ -n "$chosen" ]; then
    echo "[ OK ] Shell detected: $chosen"
    case "$chosen" in
        fish)
            FISH_CONF="$FISH_DIR/config.fish"
            mkdir -p "$(dirname -- "$FISH_CONF")"
            touch "$FISH_CONF"
            if ! grep -qF 'fish_add_path "$HOME/.local/bin"' "$FISH_CONF" 2>/dev/null \
               && ! grep -qF '.local/bin' "$FISH_CONF" 2>/dev/null; then
                {
                    echo ""
                    echo "# >>> horizon-cli setup >>>"
                    echo "# Ensure ~/.local/bin is on PATH (HorizonCli lives there)"
                    echo 'fish_add_path "$HOME/.local/bin"'
                    echo "# <<< horizon-cli setup <<<"
                } >> "$FISH_CONF"
                echo "      Added ~/.local/bin to fish PATH"
            else
                echo "      ~/.local/bin already reachable in fish"
            fi
            ;;
        zsh)
            if ! grep -qF '.local/bin' "$HOME/.zshrc" 2>/dev/null; then
                {
                    echo ""
                    echo "# >>> horizon-cli setup >>>"
                    echo 'export PATH="$HOME/.local/bin:$PATH"'
                    echo "# <<< horizon-cli setup <<<"
                } >> "$HOME/.zshrc"
                echo "      Added ~/.local/bin to ~/.zshrc"
            fi
            ;;
        bash)
            if ! grep -qF '.local/bin' "$HOME/.bashrc" 2>/dev/null; then
                {
                    echo ""
                    echo "# >>> horizon-cli setup >>>"
                    echo 'export PATH="$HOME/.local/bin:$PATH"'
                    echo "# <<< horizon-cli setup <<<"
                } >> "$HOME/.bashrc"
                echo "      Added ~/.local/bin to ~/.bashrc"
            fi
            ;;
    esac
fi

# ---------- 9. Final verification ----------
echo ""
echo "[..] Verification:"
grep -c 'pwsh' "$FISH_DIR/config.fish" 2>/dev/null | \
    awk '{print "      fish config pwsh refs: " $1}'
[ -f "$FISH_DIR/functions/horizon-cli.fish" ] && \
    echo "      [WARN] functions/horizon-cli.fish still exists!" || \
    echo "      no stale fish autoload function"
[ -x "$WRAPPER" ] && echo "      wrapper executable:   yes" || echo "      wrapper executable:   NO"
[ -f "$DEST_SCRIPT" ] && echo "      script installed:     yes" || echo "      script installed:     NO"
[ -f "$DEST_VER" ] && \
    echo "      version file:         yes ($(tr -d '\r\n[:space:]' < "$DEST_VER"))" || \
    echo "      version file:         NO (TUI will self-update)"
[ -f "$DEST_SOURCE" ] && \
    echo "      source file:          yes" || \
    echo "      source file:          NO"

echo ""
echo "========================================================"
echo "  HorizonCLI installed successfully!"
echo "========================================================"
echo ""
echo "⚠  IMPORTANT — your CURRENT shell still has the OLD"
echo "   cached function in memory. Fix it with ONE of these:"
echo ""
case "$chosen" in
    fish)
        echo "   fish  →  functions -e horizon-cli; functions -e HorizonCli"
        echo "            (no restart needed, works immediately)"
        echo "   or    →  exec fish"
        ;;
    zsh)  echo "   zsh   →  source ~/.zshrc    (or exec zsh)" ;;
    bash) echo "   bash  →  source ~/.bashrc   (or exec bash)" ;;
esac
echo ""
echo "   Then run:   horizon-cli    or    HorizonCli"
echo ""