#!/usr/bin/env pwsh
# horizon-cli.ps1 - Interactive TUI for horizon-launcher (PowerShell)

param(
    [switch]$NoAutoInstall
)

# ─────────────────────────────────────────────────────────────
# BOOTSTRAP: Auto-Install and Switch to PowerShell 7
# ─────────────────────────────────────────────────────────────
if ($PSVersionTable.PSVersion.Major -lt 7) {
    if (-not $env:HORIZON_PS7_UPGRADE_ATTEMPTED) {
        Write-Host "Checking for PowerShell 7..." -ForegroundColor Cyan

        $pwshPath = (Get-Command pwsh -ErrorAction SilentlyContinue).Source
        if (-not $pwshPath) {
            Write-Host "PowerShell 7 not found. Attempting to install via winget..." -ForegroundColor Yellow
            if (Get-Command winget -ErrorAction SilentlyContinue) {
                Write-Host "Installing Microsoft.PowerShell... This may take a moment." -ForegroundColor Cyan
                winget install --id Microsoft.PowerShell --source winget --accept-source-agreements --accept-package-agreements

                $env:Path = [System.Environment]::GetEnvironmentVariable("Path","Machine") + ";" + [System.Environment]::GetEnvironmentVariable("Path","User")
                $pwshPath = (Get-Command pwsh -ErrorAction SilentlyContinue).Source
            }
        }

        if ($pwshPath) {
            Write-Host "Launching script in PowerShell 7..." -ForegroundColor Green
            $env:HORIZON_PS7_UPGRADE_ATTEMPTED = "1"
            & $pwshPath -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath @args
            exit $LASTEXITCODE
        } else {
            Write-Host "Could not install PowerShell 7. Falling back to PowerShell 5.1." -ForegroundColor Red
            Write-Host "The script will run, but some text formatting/colors may look different." -ForegroundColor Yellow
            Start-Sleep -Seconds 3
        }
    }
}

$ErrorActionPreference = 'Continue'

# ─────────────────────────────────────────────────────────────
# Global state
# ─────────────────────────────────────────────────────────────
$script:PROGRAM_NAME      = "horizon-launcher"
$script:CONFIG_FILE       = Join-Path $env:APPDATA "horizon-cli\path.conf"
$script:SELECTED_INSTANCE = ""
$script:SELECTED_PATH     = ""
$script:SELECTED_SERVER   = ""
$script:SELECTED_VERSION  = ""
$script:IS_JAVA_INSTANCE  = $false
$script:HORIZON_DIR       = ""
$script:HORIZON_EXE       = ""
$script:HORIZON_LOG       = ""
$script:LAST_HZ_OUTPUT    = ""

# ── Version state ─────────────────────────────────────────────
$script:VERSION_FILE      = if ($PSScriptRoot) { Join-Path $PSScriptRoot ".version.txt" } else { Join-Path (Get-Location) ".version.txt" }
$script:CLI_VERSION       = if (Test-Path -LiteralPath $script:VERSION_FILE) { (Get-Content -LiteralPath $script:VERSION_FILE -Raw).Trim() } else { "" }
$script:LAUNCHER_VERSION  = ""

$script:CLI_REPO          = "xrejenx/HorizonCli-Unofficial"
$script:UPDATE_API        = "https://api.github.com/repos/$($script:CLI_REPO)"
$script:HORIZON_DL_URL    = "https://playhorizon.dev/download"

# ─────────────────────────────────────────────────────────────
# Colors (ASCII safe, works in PS 5.1 and 7)
# ─────────────────────────────────────────────────────────────
$esc = [char]27
$script:RED    = "$esc[0;31m"
$script:GREEN  = "$esc[0;32m"
$script:YELLOW = "$esc[1;33m"
$script:BLUE   = "$esc[0;34m"
$script:PURPLE = "$esc[0;35m"
$script:CYAN   = "$esc[0;36m"
$script:WHITE  = "$esc[0;37m"
$script:DIM    = "$esc[2;37m"
$script:BOLD   = "$esc[1m"
$script:NC     = "$esc[0m"

function Info { param([string]$Message) Write-Host "${script:CYAN}[INFO]${script:NC} $Message" }
function Ok   { param([string]$Message) Write-Host "${script:GREEN}[ OK ]${script:NC} $Message" }
function Warn { param([string]$Message) Write-Host "${script:YELLOW}[WARN]${script:NC} $Message" }
function Fail { param([string]$Message) Write-Host "${script:RED}[FAIL]${script:NC} $Message" -ForegroundColor Red }

# ─────────────────────────────────────────────────────────────
# Screen clear
# ─────────────────────────────────────────────────────────────
function Clear-Screen {
    try { [Console]::Write("$esc[3J$esc[H$esc[2J") }
    catch { [Console]::Clear() }
}

# ─────────────────────────────────────────────────────────────
# Dependencies
# ─────────────────────────────────────────────────────────────
function Test-Dependencies {
    return $true
}

# ─────────────────────────────────────────────────────────────
# GUI save-as dialog
# ─────────────────────────────────────────────────────────────
function Show-GuiSaveFile {
    param(
        [string]$DefaultName,
        [string]$Title = "Save File",
        [string]$StartDir = $env:USERPROFILE,
        [string]$FilterLabel = "Archives (*.zip, *.mrpack)",
        [string]$FilterPattern = "*.zip;*.mrpack"
    )
    try {
        Add-Type -AssemblyName System.Windows.Forms | Out-Null
        $dlg = New-Object System.Windows.Forms.SaveFileDialog
        $dlg.Title            = $Title
        $dlg.InitialDirectory = $StartDir
        $dlg.FileName         = $DefaultName
        $dlg.Filter           = "$FilterLabel|$FilterPattern"
        $dlg.OverwritePrompt  = $true
        if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            return $dlg.FileName
        }
        return ""
    } catch {
        Write-Host "${script:YELLOW}No GUI file dialog available.${script:NC}"
        Write-Host "${script:YELLOW}  Press Enter to accept the default, or type 'exit' to cancel.${script:NC}"
        $initial = Join-Path $StartDir $DefaultName
        Write-Host "${script:BOLD}${script:CYAN}Save path (default: $initial): ${script:NC}" -NoNewline
        $ans = Read-Host
        if ($null -eq $ans) { return "" }
        if ($ans -eq "exit" -or $ans -eq "Exit") { return "" }
        if ([string]::IsNullOrEmpty($ans)) { return $initial }
        return $ans
    }
}

# ─────────────────────────────────────────────────────────────
# Locate horizon-launcher
# ─────────────────────────────────────────────────────────────
function Test-IsProgramFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    $name = Split-Path -Leaf $Path
    return $name -match '^horizon-launcher(\.exe|\.cmd|\.bat|\.ps1)?$'
}

function Find-ProgramInDir {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return $null }
    foreach ($ext in @('', '.exe', '.cmd', '.bat', '.ps1')) {
        $candidate = Join-Path $Path "$($script:PROGRAM_NAME)$ext"
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    }
    return $null
}

function Search-CommonLocations {
    Info "Searching for '$($script:PROGRAM_NAME)' in common locations..."
    $searchPaths = @(
        $env:USERPROFILE,
        (Join-Path $env:USERPROFILE "Downloads"),
        (Join-Path $env:USERPROFILE "Desktop"),
        (Join-Path $env:USERPROFILE "Documents"),
        $env:PROGRAMFILES,
        ${env:ProgramFiles(x86)},
        $env:LOCALAPPDATA,
        $env:APPDATA
    ) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Container) }

    $found = @()
    foreach ($base in $searchPaths) {
        $hits = Get-ChildItem -LiteralPath $base -Recurse -Depth 4 -File -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match '^horizon-launcher(\.exe|\.cmd|\.bat|\.ps1)?$' } |
                Select-Object -First 5
        if ($hits) { $found = @($hits); break }
    }

    if ($found.Count -eq 0) { return $false }

    if ($found.Count -eq 1) {
        $script:HORIZON_EXE = $found[0].FullName
        $script:HORIZON_DIR = $found[0].DirectoryName
        Ok "Found executable: $($script:HORIZON_EXE)"
        return $true
    }

    Write-Host "Multiple '$($script:PROGRAM_NAME)' executables found:"
    for ($i = 0; $i -lt $found.Count; $i++) {
        Write-Host "  [$($i+1)] $($found[$i].FullName)"
    }
    Write-Host "  [0] None of these - enter manually"
    $choice = Read-Host "Select [1-$($found.Count)] or 0"
    if ($choice -match '^\d+$' -and [int]$choice -ge 1 -and [int]$choice -le $found.Count) {
        $p = $found[[int]$choice - 1]
        $script:HORIZON_EXE = $p.FullName
        $script:HORIZON_DIR = $p.DirectoryName
        Ok "Found executable: $($script:HORIZON_EXE)"
        return $true
    }
    return $false
}

function Prompt-ForPath {
    Warn "Could not locate '$($script:PROGRAM_NAME)' automatically."
    while ($true) {
        $input = Read-Host "Enter path to $($script:PROGRAM_NAME) or its folder"
        if ([string]::IsNullOrWhiteSpace($input)) { return $false }
        $input = [Environment]::ExpandEnvironmentVariables($input)
        if (Test-IsProgramFile $input) {
            $script:HORIZON_EXE = (Resolve-Path -LiteralPath $input).Path
            $script:HORIZON_DIR = Split-Path -Parent $script:HORIZON_EXE
            return $true
        }
        $exe = Find-ProgramInDir $input
        if ($exe) {
            $script:HORIZON_EXE = (Resolve-Path -LiteralPath $exe).Path
            $script:HORIZON_DIR = (Resolve-Path -LiteralPath $input).Path
            return $true
        }
        Fail "Invalid path."
        $retry = Read-Host "Try again? [Y/n]"
        if ($retry -match '^[Nn]$') { return $false }
    }
}

function Save-Path {
    $dir = Split-Path -Parent $script:CONFIG_FILE
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    Set-Content -LiteralPath $script:CONFIG_FILE -Value $script:HORIZON_DIR -Encoding UTF8
}

function Find-Launcher {
    $script:HORIZON_DIR = ""
    $script:HORIZON_EXE = ""

    if (Test-Path -LiteralPath $script:CONFIG_FILE -PathType Leaf) {
        $cached = (Get-Content -LiteralPath $script:CONFIG_FILE -Raw).Trim()
        $exe = Find-ProgramInDir $cached
        if ($exe) {
            $script:HORIZON_DIR = $cached
            $script:HORIZON_EXE = $exe
        }
    }

    if (-not $script:HORIZON_DIR) {
        if (Search-CommonLocations) { Save-Path }
        elseif (Prompt-ForPath)     { Save-Path }
        else { exit 1 }
    }

    $script:HORIZON_LOG = Join-Path $script:HORIZON_DIR "horizoncli_log.txt"
    if (-not (Test-Path -LiteralPath $script:HORIZON_LOG)) {
        Set-Content -LiteralPath $script:HORIZON_LOG -Value "=== Horizon CLI Execution Log ==="
    }
}

# ─────────────────────────────────────────────────────────────
# Launcher context display
# ─────────────────────────────────────────────────────────────
function Write-LauncherContext {
    param([switch]$Compact)
    if ($Compact) {
        Write-Host "${script:DIM}  exe: $($script:HORIZON_EXE)${script:NC}"
        Write-Host "${script:DIM}  cwd: $($script:HORIZON_DIR)${script:NC}"
        return
    }
    Write-Host "${script:BOLD}Launcher context:${script:NC}"
    Write-Host "  ${script:CYAN}Executable:${script:NC}  $($script:HORIZON_EXE)"
    Write-Host "  ${script:CYAN}Working dir:${script:NC} $($script:HORIZON_DIR)"
    Write-Host "  ${script:CYAN}Log file:${script:NC}    $($script:HORIZON_LOG)"
    Write-Host "  ${script:CYAN}Config:${script:NC}      $($script:CONFIG_FILE)"
    if ($script:LAUNCHER_VERSION) {
        Write-Host "  ${script:CYAN}Launcher:${script:NC}    $($script:LAUNCHER_VERSION)"
    }
    if ($script:CLI_VERSION) {
        Write-Host "  ${script:CYAN}TUI:${script:NC}         $($script:CLI_VERSION)"
    }
}

# ─────────────────────────────────────────────────────────────
# Launcher version (from horizon-launcher --version / -V)
# ─────────────────────────────────────────────────────────────
function Get-LauncherVersion {
    $script:LAUNCHER_VERSION = ""
    if (-not $script:HORIZON_EXE -or -not (Test-Path -LiteralPath $script:HORIZON_EXE -PathType Leaf)) {
        return ""
    }
    Push-Location $script:HORIZON_DIR
    try {
        foreach ($flag in @('--version', '-V')) {
            try {
                $lines = @(& $script:HORIZON_EXE $flag 2>&1 | ForEach-Object { "$_" })
                if ($lines.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace($lines[0])) {
                    $script:LAUNCHER_VERSION = $lines[0].Trim()
                    return $script:LAUNCHER_VERSION
                }
            } catch { }
        }
        return ""
    } finally {
        Pop-Location
    }
}

# ─────────────────────────────────────────────────────────────
# Version helpers
# ─────────────────────────────────────────────────────────────
function Compare-Versions {
    param([string]$Current, [string]$Remote)
    try {
        $v1 = [semver]$Current
        $v2 = [semver]$Remote
        return $v1.CompareTo($v2)
    } catch {
        try {
            $v1 = [version]$Current
            $v2 = [version]$Remote
            return $v1.CompareTo($v2)
        } catch { return 0 }
    }
}

function Get-RemoteTuiVersion {
    try {
        $r = Invoke-WebRequest -Uri "$($script:UPDATE_API)/releases/latest" `
            -UseBasicParsing -Headers @{ "User-Agent" = "horizon-cli" } -ErrorAction Stop
        $json = $r.Content | ConvertFrom-Json
        if ($json -and $json.tag_name) {
            return ($json.tag_name -replace '^v', '')
        }
    } catch { }
    try {
        $r = Invoke-WebRequest -Uri "$($script:UPDATE_API)/tags" `
            -UseBasicParsing -Headers @{ "User-Agent" = "horizon-cli" } -ErrorAction Stop
        $json = $r.Content | ConvertFrom-Json
        if ($json -and $json.Count -gt 0) {
            return ($json[0].name -replace '^v', '')
        }
    } catch { }
    return $null
}

# ─────────────────────────────────────────────────────────────
# TUI auto-update (GitHub releases / tags)
# ─────────────────────────────────────────────────────────────
function Test-TuiUpdate {
    param([switch]$Force)

    $remote = Get-RemoteTuiVersion
    if (-not $remote) {
        Write-Host "${script:YELLOW}No releases/tags found for $($script:CLI_REPO). Skipping TUI update.${script:NC}"
        return $false
    }

    $cmp = Compare-Versions -Current $script:CLI_VERSION -Remote $remote
    if (-not $Force -and $cmp -ge 0) { return $false }

    Write-Host "${script:CYAN}Updating Horizon TUI from '$($script:CLI_VERSION)' -> '$remote'...${script:NC}"

    $zipUrl = "https://github.com/$($script:CLI_REPO)/releases/download/v$remote/horizon-tui-$remote.zip"
    $tmp = Join-Path $env:TEMP "horizon-tui-update-$(Get-Random)"
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null

    try {
        $zipPath = Join-Path $tmp "tui.zip"
        Invoke-WebRequest -Uri $zipUrl -OutFile $zipPath -UseBasicParsing
        Expand-Archive -LiteralPath $zipPath -DestinationPath $tmp -Force

        $ps1 = Get-ChildItem -Path $tmp -Filter "*.ps1" -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
        $bat = Get-ChildItem -Path $tmp -Filter "*.bat" -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1

        if ($ps1) {
            Copy-Item -LiteralPath $ps1.FullName -Destination $PSCommandPath -Force
            Write-Host "${script:GREEN}TUI updated (.ps1).${script:NC}"
        } elseif ($bat) {
            $batDest = Join-Path (Split-Path -Parent $PSCommandPath) "horizon-cli.bat"
            Copy-Item -LiteralPath $bat.FullName -Destination $batDest -Force
            Write-Host "${script:YELLOW}Zip had no .ps1 — wrote new .bat to $batDest.${script:NC}"
        } else {
            Write-Host "${script:RED}No .ps1 or .bat found in TUI zip.${script:NC}"
            return $false
        }

        Set-Content -LiteralPath $script:VERSION_FILE -Value $remote -Encoding UTF8
        $script:CLI_VERSION = $remote
        Write-Host "${script:GREEN}TUI updated to $remote.${script:NC}"
        return $true
    } catch {
        Write-Host "${script:RED}TUI update failed: $_${script:NC}"
        return $false
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# ─────────────────────────────────────────────────────────────
# Horizon launcher auto-update (playhorizon.dev/download)
# ─────────────────────────────────────────────────────────────
function Update-HorizonLauncher {
    Write-Host "${script:CYAN}Checking for Horizon launcher update...${script:NC}"

    $tmp = Join-Path $env:TEMP "horizon-launcher-dl-$(Get-Random)"
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null

    try {
        $dl = Join-Path $tmp "horizon-dl"
        try {
            Invoke-WebRequest -Uri $script:HORIZON_DL_URL -OutFile $dl -UseBasicParsing -ErrorAction Stop
        } catch {
            Write-Host "${script:YELLOW}Could not download Horizon launcher.${script:NC}"
            return
        }

        $bytes = [System.IO.File]::ReadAllBytes($dl)
        $isGzip = ($bytes.Length -ge 2 -and $bytes[0] -eq 0x1F -and $bytes[1] -eq 0x8B)
        $isZip  = ($bytes.Length -ge 4 -and $bytes[0] -eq 0x50 -and $bytes[1] -eq 0x4B)
        $isExe  = ($bytes.Length -ge 2 -and $bytes[0] -eq 0x4D -and $bytes[1] -eq 0x5A)

        if ($isGzip) {
            $tarPath = Join-Path $tmp "horizon.tar.gz"
            Move-Item -LiteralPath $dl -Destination $tarPath -Force
            & tar -xzf $tarPath -C $tmp
            $newBin = Get-ChildItem -Path $tmp -Filter "horizon-launcher*" -File -Recurse |
                      Where-Object { $_.Extension -notin '.gz', '.tar' } | Select-Object -First 1
            if ($newBin) {
                Copy-Item -LiteralPath $newBin.FullName -Destination $script:HORIZON_EXE -Force
                Write-Host "${script:GREEN}Horizon launcher updated.${script:NC}"
            } else {
                Write-Host "${script:YELLOW}Could not find horizon-launcher inside tar.${script:NC}"
            }
        } elseif ($isZip) {
            $zipPath = Join-Path $tmp "horizon.zip"
            Move-Item -LiteralPath $dl -Destination $zipPath -Force
            Expand-Archive -LiteralPath $zipPath -DestinationPath $tmp -Force
            $newExe = Get-ChildItem -Path $tmp -Filter "horizon-launcher*" -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($newExe) {
                Copy-Item -LiteralPath $newExe.FullName -Destination $script:HORIZON_EXE -Force
                Write-Host "${script:GREEN}Horizon launcher updated.${script:NC}"
            } else {
                Write-Host "${script:YELLOW}Could not find horizon-launcher inside zip.${script:NC}"
            }
        } elseif ($isExe) {
            Write-Host "${script:CYAN}Running Horizon launcher installer...${script:NC}"
            $exePath = Join-Path $tmp "horizon-installer.exe"
            Move-Item -LiteralPath $dl -Destination $exePath -Force
            Start-Process -FilePath $exePath -Wait
            Write-Host "${script:GREEN}Horizon launcher installer completed. Return to terminal.${script:NC}"
        } else {
            Write-Host "${script:YELLOW}Unknown launcher file type. Skipping.${script:NC}"
        }
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# ─────────────────────────────────────────────────────────────
# Execution Functions
#
# horizon-launcher.exe is a Windows GUI-subsystem binary. When invoked
# with plain `& $exe args` (or `$out = & $exe args 2>&1`), PowerShell
# can return immediately without waiting and without capturing stdout.
# Two reliable patterns:
#   * Invoke-Hz       → pipeline (`| ForEach-Object { ... }`) so PowerShell
#                       waits and streams stdout live (works for play/sign-in).
#   * Invoke-HzSilent → System.Diagnostics.Process with RedirectStandardOutput
#                       = $true (a real OS pipe, waits for EOF, always captures).
# ─────────────────────────────────────────────────────────────

function Format-HzArgs {
    param([string[]]$HzArgs)
    if ($null -eq $HzArgs -or $HzArgs.Count -eq 0) { return "" }
    $quoted = foreach ($a in $HzArgs) {
        if ($a -match '[\s"]') { '"' + ($a -replace '"','\"') + '"' } else { $a }
    }
    return ($quoted -join ' ')
}

function Write-HzLogHeader {
    param([string[]]$HzArgs)
    $ts  = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $cmd = Format-HzArgs $HzArgs
    $sep = "════════════════════════════════════════════════════════════"
    $hdr = "`n$sep"
    $hdr += "`n[$ts]"
    $hdr += "`n  EXE: $($script:HORIZON_EXE)"
    $hdr += "`n  CWD: $($script:HORIZON_DIR)"
    $hdr += "`n  CMD: $($script:PROGRAM_NAME) $cmd"
    $hdr += "`n────────────────────────────────────────────────────────────"
    Add-Content -LiteralPath $script:HORIZON_LOG -Value $hdr -Encoding UTF8
}

function Invoke-Hz {
    param([Parameter(ValueFromRemainingArguments=$true)][string[]]$HzArgs)
    if ($null -eq $HzArgs) { $HzArgs = @() }

    Write-HzLogHeader $HzArgs
    $script:LAST_HZ_OUTPUT = ""
    Push-Location $script:HORIZON_DIR
    try {
        $captured = New-Object System.Collections.ArrayList
        # Pipeline forces PS to wait for GUI-subsystem apps and stream stdout live.
        & $script:HORIZON_EXE @HzArgs 2>&1 | ForEach-Object {
            $line = "$_"
            Write-Host $line
            [void]$captured.Add($line)
            Add-Content -LiteralPath $script:HORIZON_LOG -Value $line -Encoding UTF8
            if ($line -match 'https://\S+') {
                $url = $Matches[0] -replace '[\.,]$', ''
                try { Start-Process $url } catch { }
            }
        }
        $exit = $LASTEXITCODE
        $script:LAST_HZ_OUTPUT = ($captured -join "`n")
        Add-Content -LiteralPath $script:HORIZON_LOG -Value "────────────────────────────────────────────────────────────`nEXIT: $exit`n" -Encoding UTF8
        return $exit
    } finally {
        Pop-Location
    }
}

function Invoke-HzSilent {
    param([Parameter(ValueFromRemainingArguments=$true)][string[]]$HzArgs)
    if ($null -eq $HzArgs) { $HzArgs = @() }

    Write-HzLogHeader $HzArgs

    # ── Robust capture for GUI-subsystem binaries ──────────────
    # Use System.Diagnostics.Process with explicit redirection. This creates
    # a real OS pipe; PowerShell has no choice but to wait for EOF. The
    # async ReadToEnd calls prevent stdout/stderr deadlocks.
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName               = $script:HORIZON_EXE
    $psi.WorkingDirectory       = $script:HORIZON_DIR
    $psi.UseShellExecute        = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError  = $true
    $psi.CreateNoWindow         = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding  = [System.Text.Encoding]::UTF8
    $psi.Arguments              = Format-HzArgs $HzArgs

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi

    try {
        [void]$proc.Start()
        $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
        $stderrTask = $proc.StandardError.ReadToEndAsync()
        $proc.WaitForExit()
        $exit   = $proc.ExitCode
        $stdout = $stdoutTask.Result
        $stderr = $stderrTask.Result

        $outStr = ""
        if ($stdout) { $outStr = $stdout }
        if ($stderr) {
            if ($outStr -and -not $outStr.EndsWith("`n")) { $outStr += "`n" }
            $outStr += $stderr
        }

        if ($outStr) {
            Add-Content -LiteralPath $script:HORIZON_LOG -Value $outStr -Encoding UTF8
        } else {
            Add-Content -LiteralPath $script:HORIZON_LOG -Value "(no output)" -Encoding UTF8
        }
        Add-Content -LiteralPath $script:HORIZON_LOG -Value "────────────────────────────────────────────────────────────`nEXIT: $exit`n" -Encoding UTF8
        return $outStr
    } catch {
        Add-Content -LiteralPath $script:HORIZON_LOG -Value "SPAWN ERROR: $_" -Encoding UTF8
        return ""
    }
}

# ─────────────────────────────────────────────────────────────
# Version Selection UI
# ─────────────────────────────────────────────────────────────
function Fetch-AndSelectVersion {
    param([string]$Context = "manage")

    $installedJson = Invoke-HzSilent versions --installed --json
    $allJson       = Invoke-HzSilent versions --json

    $installedV = @()
    $availableV = @()

    try {
        $parsed = $installedJson | ConvertFrom-Json -ErrorAction Stop
        if ($parsed -and $parsed.PSObject.Properties.Name -contains 'installed' -and $parsed.installed) {
            $installedV = @($parsed.installed)
        }
    } catch { }

    try {
        $parsed = $allJson | ConvertFrom-Json -ErrorAction Stop
        if ($null -ne $parsed) {
            $availableV = @($parsed | Where-Object { $_.tag } | ForEach-Object { $_.tag })
        }
    } catch { }

    if ($installedV.Count -eq 0 -and $availableV.Count -eq 0) {
        Write-Host "${script:YELLOW}No versions found or failed to parse JSON output.${script:NC}"
        Write-Host "${script:DIM}Tip: type 'where' from the login screen to check the exe/cwd and inspect $($script:HORIZON_LOG).${script:NC}"
        Start-Sleep -Seconds 2
        return $false
    }

    $currentCategory = ""
    $searchFilter    = ""
    $script:SELECTED_VERSION = ""

    while ($true) {
        Clear-Screen
        Write-Host "${script:BOLD}Fetching available Horizon versions...${script:NC}"

        Write-Host "`n${script:BOLD}${script:CYAN}--- Installed ---${script:NC}"
        $iFiltered = @($installedV | Where-Object { [string]::IsNullOrEmpty($searchFilter) -or $_ -like "*$searchFilter*" })
        if ($iFiltered.Count -eq 0) {
            Write-Host "  (None)"
        } else {
            for ($i = 0; $i -lt $iFiltered.Count; $i++) {
                $tag = $iFiltered[$i]
                if ($Context -eq "create" -and $tag -like 'native-*') {
                    Write-Host "  [$($i+1)] ${script:DIM}$tag${script:NC} (Installed)"
                } else {
                    Write-Host "  [$($i+1)] $tag (Installed)"
                }
            }
        }

        Write-Host "`n${script:BOLD}--- Available ---${script:NC}"
        $aFiltered = @($availableV | Where-Object { [string]::IsNullOrEmpty($searchFilter) -or $_ -like "*$searchFilter*" })
        if ($aFiltered.Count -eq 0) {
            Write-Host "  (None)"
        } else {
            for ($i = 0; $i -lt $aFiltered.Count; $i++) {
                $tag = $aFiltered[$i]
                if ($Context -eq "create" -and $tag -like 'native-*') {
                    Write-Host "  [$($i+1)] ${script:DIM}$tag${script:NC} (Available)"
                } else {
                    Write-Host "  [$($i+1)] $tag (Available)"
                }
            }
        }

        Write-Host "------------------------------------------------------------------"
        if ($searchFilter) { Write-Host "${script:YELLOW}Active Search: $searchFilter${script:NC}" }
        Write-Host "${script:BOLD}Commands:${script:NC}"
        Write-Host "  sel installed | sel available"
        Write-Host "  search <term> | clear | Exit"

        $promptSuffix = if ($currentCategory) { " ($currentCategory)" } else { "" }
        Write-Host "${script:BOLD}${script:CYAN}Select Version$promptSuffix> ${script:NC}" -NoNewline
        $vCmd = Read-Host
        if ([string]::IsNullOrEmpty($vCmd)) { continue }

        if ($vCmd -eq 'Exit' -or $vCmd -eq 'exit' -or $vCmd -eq '0' -or $vCmd -eq 'cancel') {
            $script:SELECTED_VERSION = ""
            break
        } elseif ($vCmd -match '^sel\s+(.*)') {
            $cat = $Matches[1].ToLower()
            if ($cat -eq 'installed' -or $cat -eq 'install') { $currentCategory = 'installed' }
            elseif ($cat -eq 'available') { $currentCategory = 'available' }
            else { Write-Host "${script:RED}Invalid category.${script:NC}"; Start-Sleep -Seconds 1; continue }
            $searchFilter = ""
        } elseif ($vCmd -match '^search\s+(.*)') {
            $searchFilter = $Matches[1]
        } elseif ($vCmd -eq 'clear') {
            $searchFilter = ""
            $currentCategory = ""
        } elseif ($currentCategory) {
            $targetList = if ($currentCategory -eq 'installed') { $iFiltered } else { $aFiltered }
            if ($vCmd -match '^\d+$') {
                $idx = [int]$vCmd - 1
                if ($idx -ge 0 -and $idx -lt $targetList.Count) {
                    $script:SELECTED_VERSION = $targetList[$idx]
                    break
                } else {
                    Write-Host "${script:RED}Invalid number.${script:NC}"; Start-Sleep -Seconds 1
                }
            } else {
                if ($targetList -contains $vCmd) {
                    $script:SELECTED_VERSION = $vCmd
                    break
                } else {
                    Write-Host "${script:RED}Version not found.${script:NC}"; Start-Sleep -Seconds 1
                }
            }
        } else {
            Write-Host "${script:RED}Please select a category first (e.g., 'sel installed').${script:NC}"
            Start-Sleep -Seconds 1
        }
    }
    return $true
}

# ─────────────────────────────────────────────────────────────
# Create Instance Wizard
# ─────────────────────────────────────────────────────────────
function Page-CreateInstance {
    while ($true) {
        Clear-Screen
        Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"
        Write-Host "${script:BOLD}${script:PURPLE}  Create a new instance${script:NC}"
        Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"
        Write-Host "Select instance type:"
        Write-Host "  ${script:GREEN}1)${script:NC} Horizon (Minecraft rebuilt in Rust, with Horizon mods)"
        Write-Host "  ${script:CYAN}2)${script:NC} Vanilla (Minecraft as Mojang ships it)"
        Write-Host "  ${script:YELLOW}3)${script:NC} Modded  (Fabric, Quilt, NeoForge, Forge)"
        Write-Host "  ${script:RED}Exit)${script:NC} Cancel"
        Write-Host "------------------------------------------------------------------"
        Write-Host "${script:BOLD}${script:CYAN}type> ${script:NC}" -NoNewline
        $typeChoice = Read-Host

        switch ($typeChoice) {
            { $_ -in '1','2','3' } { }
            { $_ -in 'Exit','exit','0' } { return }
            default { continue }
        }

        Write-Host "${script:BOLD}${script:CYAN}Instance Name: ${script:NC}" -NoNewline
        $instName = Read-Host
        if ([string]::IsNullOrWhiteSpace($instName)) {
            Write-Host "Name cannot be empty."
            Start-Sleep -Seconds 1
            continue
        }

        $cliArgs = @("instance", "create", $instName)

        if ($typeChoice -eq '1') {
            Fetch-AndSelectVersion "create" | Out-Null
            Clear-Screen
        } elseif ($typeChoice -eq '2') {
            Write-Host "${script:BOLD}${script:CYAN}Minecraft version (default: latest): ${script:NC}" -NoNewline
            $mcVer = Read-Host
            if ([string]::IsNullOrEmpty($mcVer)) { $mcVer = "latest" }
            $cliArgs += @("--minecraft", $mcVer)
        } elseif ($typeChoice -eq '3') {
            Write-Host "Select modloader:"
            Write-Host "  ${script:GREEN}1)${script:NC} Fabric"
            Write-Host "  ${script:CYAN}2)${script:NC} Quilt"
            Write-Host "  ${script:PURPLE}3)${script:NC} NeoForge"
            Write-Host "  ${script:YELLOW}4)${script:NC} Forge"
            Write-Host "${script:BOLD}${script:CYAN}loader> ${script:NC}" -NoNewline
            $loaderChoice = Read-Host

            $loader = switch ($loaderChoice) {
                '1' { 'fabric'   }
                '2' { 'quilt'    }
                '3' { 'neoforge' }
                '4' { 'forge'    }
                default { ''     }
            }

            if ($loader) {
                Write-Host "${script:BOLD}${script:CYAN}Minecraft version (default: latest): ${script:NC}" -NoNewline
                $mcVer = Read-Host
                if ([string]::IsNullOrEmpty($mcVer)) { $mcVer = "latest" }
                $cliArgs += @("--minecraft", $mcVer, "--loader", $loader)
            } else {
                Write-Host "Invalid loader."
                Start-Sleep -Seconds 1
                continue
            }
        }

        Clear-Screen
        Write-Host "Creating instance '$instName'..."
        Invoke-Hz @cliArgs

        if ($typeChoice -eq '1' -and $script:SELECTED_VERSION) {
            Write-Host "${script:CYAN}Installing engine version '$($script:SELECTED_VERSION)' (if necessary)...${script:NC}"
            Invoke-Hz install $script:SELECTED_VERSION

            Write-Host "${script:CYAN}Setting instance '$instName' to version '$($script:SELECTED_VERSION)'...${script:NC}"
            Invoke-Hz instance version $instName $script:SELECTED_VERSION
        }

        Write-Host "----------------------------------------------------------"
        Read-Host "Press Enter to return to instance list..." | Out-Null
        return
    }
}

# ─────────────────────────────────────────────────────────────
# Versions Page (Management)
# ─────────────────────────────────────────────────────────────
function Page-Versions {
    $installedV = @()
    $availableV = @()
    $needFetch  = $true
    $searchFilter = ""

    while ($true) {
        if ($needFetch) {
            $installedJson = Invoke-HzSilent versions --installed --json
            $allJson       = Invoke-HzSilent versions --json
            $installedV = @()
            $availableV = @()

            try {
                $p = $installedJson | ConvertFrom-Json -ErrorAction Stop
                if ($p -and $p.PSObject.Properties.Name -contains 'installed' -and $p.installed) {
                    $installedV = @($p.installed)
                }
            } catch { }

            try {
                $p = $allJson | ConvertFrom-Json -ErrorAction Stop
                if ($null -ne $p) {
                    $availableV = @($p | Where-Object { $_.tag } | ForEach-Object { $_.tag })
                }
            } catch { }

            $needFetch = $false
        }

        Clear-Screen
        Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"
        Write-Host "${script:BOLD}${script:PURPLE}  Horizon Versions${script:NC}"
        Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"

        $iFiltered = @($installedV | Where-Object { [string]::IsNullOrEmpty($searchFilter) -or $_ -like "*$searchFilter*" })
        $aFiltered = @($availableV | Where-Object { [string]::IsNullOrEmpty($searchFilter) -or $_ -like "*$searchFilter*" })

        Write-Host "`n${script:BOLD}${script:CYAN}--- Installed ---${script:NC}"
        if ($iFiltered.Count -eq 0) {
            Write-Host "  (None)"
        } else {
            for ($i = 0; $i -lt $iFiltered.Count; $i++) {
                Write-Host "  ${script:BOLD}[$($i+1)]${script:NC} ${script:YELLOW}$($iFiltered[$i])${script:NC} (Installed)"
            }
        }

        Write-Host "`n${script:BOLD}${script:GREEN}--- Available ---${script:NC}"
        if ($aFiltered.Count -eq 0) {
            Write-Host "  (None)"
        } else {
            for ($i = 0; $i -lt $aFiltered.Count; $i++) {
                Write-Host "  ${script:BOLD}[$($i+1)]${script:NC} ${script:YELLOW}$($aFiltered[$i])${script:NC} (Available)"
            }
        }

        Write-Host "------------------------------------------------------------------"
        if ($searchFilter) { Write-Host "${script:YELLOW}Active Search: $searchFilter${script:NC}" }
        Write-Host "${script:BOLD}Commands:${script:NC}"
        Write-Host "  ${script:CYAN}prepare <id>${script:NC}     - Prepare an installed version"
        Write-Host "  ${script:RED}remove -i <id>${script:NC}   - Remove an installed version"
        Write-Host "  ${script:RED}remove -a <id>${script:NC}   - Remove an available version"
        Write-Host "  ${script:CYAN}search <term>${script:NC}    - Filter the list"
        Write-Host "  ${script:CYAN}clear${script:NC}            - Clear search filter"
        Write-Host "  ${script:CYAN}refresh (r)${script:NC}      - Re-fetch from launcher"
        Write-Host "  ${script:YELLOW}Exit${script:NC}             - Return to main menu"

        Write-Host "${script:BOLD}${script:CYAN}Versions> ${script:NC}" -NoNewline
        $vCmd = Read-Host
        if ([string]::IsNullOrEmpty($vCmd)) { continue }

        if ($vCmd -eq 'Exit' -or $vCmd -eq 'exit' -or $vCmd -eq '0' -or $vCmd -eq 'cancel') {
            break
        } elseif ($vCmd -eq 'clear') {
            $searchFilter = ""
        } elseif ($vCmd -eq 'refresh' -or $vCmd -eq 'r') {
            $needFetch = $true
        } elseif ($vCmd -match '^search\s+(.*)') {
            $searchFilter = $Matches[1]
        } elseif ($vCmd -match '^prepare\s+(.*)') {
            $target = $Matches[1]
            $resolved = ""
            if ($target -match '^\d+$') {
                $idx = [int]$target - 1
                if ($idx -ge 0 -and $idx -lt $iFiltered.Count) { $resolved = $iFiltered[$idx] }
                elseif ($idx -ge 0 -and $idx -lt $aFiltered.Count) { $resolved = $aFiltered[$idx] }
            } else {
                if ($iFiltered -contains $target) { $resolved = $target }
                elseif ($aFiltered -contains $target) { $resolved = $target }
            }
            if ($resolved) {
                Clear-Screen
                Write-Host "Preparing version '$resolved'..."
                Invoke-Hz prepare --version $resolved
                Write-Host "----------------------------------------------------------"
                Read-Host "Press Enter to return..." | Out-Null
            } else {
                Write-Host "${script:RED}Version '$target' not found in current list.${script:NC}"
                Start-Sleep -Seconds 2
            }
        } elseif ($vCmd -match '^remove\s+(.*)') {
            $cmdArgs = $Matches[1]
            $target = ""
            $type = "installed"
            if ($cmdArgs -match '^-i\s+(.*)')          { $target = $Matches[1] }
            elseif ($cmdArgs -match '^--installed\s+(.*)') { $target = $Matches[1] }
            elseif ($cmdArgs -match '^-a\s+(.*)')      { $target = $Matches[1]; $type = "available" }
            elseif ($cmdArgs -match '^--available\s+(.*)') { $target = $Matches[1]; $type = "available" }
            else { $target = $cmdArgs }

            $checkList = if ($type -eq 'installed') { $iFiltered } else { $aFiltered }
            $resolved = ""
            if ($target -match '^\d+$') {
                $idx = [int]$target - 1
                if ($idx -ge 0 -and $idx -lt $checkList.Count) { $resolved = $checkList[$idx] }
            } else {
                if ($checkList -contains $target) { $resolved = $target }
            }

            if ($resolved) {
                Clear-Screen
                Write-Host "Removing $type version '$resolved'..."
                Invoke-Hz remove $resolved
                $needFetch = $true
                Write-Host "----------------------------------------------------------"
                Read-Host "Press Enter to return..." | Out-Null
            } else {
                Write-Host "${script:RED}Version '$target' not found in $type list.${script:NC}"
                Start-Sleep -Seconds 2
            }
        } else {
            Write-Host "${script:RED}Unknown command.${script:NC}"
            Start-Sleep -Seconds 1
        }
    }
}

# ─────────────────────────────────────────────────────────────
# Edit Instance Menu
# ─────────────────────────────────────────────────────────────
function Page-EditInstance {
    while ($true) {
        Clear-Screen
        Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"
        Write-Host "${script:BOLD}${script:PURPLE}  Edit Instance: ${script:WHITE}$($script:SELECTED_INSTANCE)${script:NC}"
        Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"

        $instanceJson = Invoke-HzSilent instance list --json
        if ($instanceJson -and $instanceJson -notmatch 'error') {
            try {
                $parsed = $instanceJson | ConvertFrom-Json -ErrorAction Stop
                $instInfo = $parsed | Where-Object { $_.name -eq $script:SELECTED_INSTANCE -or $_.id -eq $script:SELECTED_INSTANCE }
                if ($instInfo) {
                    Write-Host "${script:BOLD}Current Instance Details ($($script:SELECTED_INSTANCE)):${script:NC}"
                    $instInfo.PSObject.Properties | ForEach-Object {
                        Write-Host "  ${script:CYAN}$($_.Name): $($_.Value)${script:NC}"
                    }
                    Write-Host ""
                }
            } catch { }
        }

        Write-Host "------------------------------------------------------------------"
        Write-Host "${script:BOLD}Instance Options:${script:NC}"
        Write-Host "  ${script:CYAN}1)${script:NC} Rename Instance"
        Write-Host "  ${script:CYAN}2)${script:NC} Change Group"
        Write-Host "  ${script:CYAN}3)${script:NC} Change Icon"
        Write-Host "  ${script:CYAN}4)${script:NC} Change Version"
        Write-Host "  ${script:CYAN}5)${script:NC} Edit Launch Commands"
        Write-Host "  ${script:CYAN}6)${script:NC} Edit Java Arguments"
        Write-Host "  ${script:CYAN}7)${script:NC} Make Default (Select)"
        Write-Host "  ${script:CYAN}8)${script:NC} Edit instances.json (Raw)"
        Write-Host "  ${script:RED}Exit)${script:NC} Cancel"
        Write-Host "------------------------------------------------------------------"
        Write-Host "${script:BOLD}${script:CYAN}edit> ${script:NC}" -NoNewline
        $eCmd = Read-Host
        if ([string]::IsNullOrEmpty($eCmd)) { continue }

        switch ($eCmd) {
            '1' {
                Write-Host "${script:BOLD}${script:CYAN}New Name: ${script:NC}" -NoNewline
                $newName = Read-Host
                if ($newName) {
                    Invoke-Hz instance rename $script:SELECTED_INSTANCE $newName
                    $script:SELECTED_INSTANCE = $newName
                }
                Read-Host "Press Enter to continue..." | Out-Null
            }
            '2' {
                Write-Host "${script:BOLD}${script:CYAN}Group Name (leave empty to clear): ${script:NC}" -NoNewline
                $groupName = Read-Host
                Invoke-Hz instance group $script:SELECTED_INSTANCE $groupName
                Read-Host "Press Enter to continue..." | Out-Null
            }
            '3' {
                Write-Host "${script:BOLD}${script:CYAN}Icon Path (leave empty to clear): ${script:NC}" -NoNewline
                $iconPath = Read-Host
                Invoke-Hz instance icon $script:SELECTED_INSTANCE $iconPath
                Read-Host "Press Enter to continue..." | Out-Null
            }
            '4' {
                Fetch-AndSelectVersion "manage" | Out-Null
                if ($script:SELECTED_VERSION) {
                    Invoke-Hz instance version $script:SELECTED_INSTANCE $script:SELECTED_VERSION
                }
                Read-Host "Press Enter to continue..." | Out-Null
            }
            '5' {
                Write-Host "${script:BOLD}${script:CYAN}Launch Command (e.g. --width 1920 --height 1080): ${script:NC}" -NoNewline
                $launchCmd = Read-Host
                Invoke-Hz instance launch $script:SELECTED_INSTANCE @($launchCmd -split ' ' | Where-Object { $_ })
                Read-Host "Press Enter to continue..." | Out-Null
            }
            '6' {
                Write-Host "${script:BOLD}${script:CYAN}Java Arguments (e.g. -Xmx4G -Xms2G): ${script:NC}" -NoNewline
                $javaArgs = Read-Host
                Invoke-Hz instance java $script:SELECTED_INSTANCE @($javaArgs -split ' ' | Where-Object { $_ })
                Read-Host "Press Enter to continue..." | Out-Null
            }
            '7' {
                Invoke-Hz instance select $script:SELECTED_INSTANCE
                Read-Host "Press Enter to continue..." | Out-Null
            }
            '8' {
                $configFile = Join-Path $env:LOCALAPPDATA "horizon-launcher\instances.json"
                if (Test-Path -LiteralPath $configFile -PathType Leaf) {
                    Clear-Screen
                    Write-Host "Opening $configFile in editor..."
                    Start-Sleep -Seconds 1
                    $editor = if ($env:EDITOR) { $env:EDITOR } else { "notepad" }
                    & $editor $configFile
                } else {
                    Write-Host "${script:RED}instances.json not found at $configFile${script:NC}"
                    Read-Host "Press Enter to return..." | Out-Null
                }
            }
            { $_ -in 'Exit','exit','0' } { return }
            default {
                Write-Host "${script:RED}Invalid option.${script:NC}"
                Start-Sleep -Seconds 1
            }
        }
    }
}

# ─────────────────────────────────────────────────────────────
# Instance Menu
# ─────────────────────────────────────────────────────────────
function Page-InstanceMenu {
    while ($true) {
        Clear-Screen
        Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"
        Write-Host "${script:BOLD}${script:PURPLE}  Instance: ${script:WHITE}$($script:SELECTED_INSTANCE)${script:NC}"
        Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"
        Write-Host "${script:BOLD}Options (Type the command or shortcut):${script:NC}"
        Write-Host "  ${script:GREEN}launch (l)${script:NC}       - Start the game"
        if ($script:IS_JAVA_INSTANCE) {
            Write-Host "  ${script:DIM}prepare (p)      - (Not available for Java)${script:NC}"
        } else {
            Write-Host "  ${script:CYAN}prepare (p)${script:NC}      - Prepare instance resources (using Vanilla 26.3)"
        }
        Write-Host "  ${script:CYAN}edit (e)${script:NC}         - Edit instance settings"
        Write-Host "  ${script:CYAN}duplicate (d)${script:NC}    - Duplicate this instance"
        Write-Host "  ${script:CYAN}open (o)${script:NC}         - Open instance folder"
        Write-Host "  ${script:CYAN}export (x)${script:NC}       - Export this instance"
        Write-Host "  ${script:CYAN}shortcut (s)${script:NC}     - Create a desktop shortcut"
        Write-Host "  ${script:RED}delete (del)${script:NC}     - Delete this instance"
        Write-Host "  ${script:YELLOW}Exit (e)${script:NC}         - Return to main menu"
        Write-Host "------------------------------------------------------------------"
        Write-Host "${script:BOLD}Tabs:${script:NC}"
        if ($script:IS_JAVA_INSTANCE) {
            Write-Host "  ${script:DIM}1) Installed mods${script:NC}"
        } else {
            Write-Host "  ${script:CYAN}1) Installed mods${script:NC}"
        }
        Write-Host "  ${script:CYAN}2) Worlds${script:NC}"
        Write-Host "  ${script:CYAN}3) Saved servers${script:NC}"
        Write-Host "  ${script:CYAN}4) Resource packs${script:NC}"
        Write-Host "  ${script:CYAN}5) Shaders${script:NC}"
        Write-Host "  ${script:CYAN}6) Screenshots${script:NC}"
        Write-Host "  ${script:CYAN}7) Log${script:NC}"
        Write-Host "------------------------------------------------------------------"
        Write-Host "${script:BOLD}${script:CYAN}[$($script:SELECTED_INSTANCE)]> ${script:NC}" -NoNewline
        $cmd = Read-Host
        if ([string]::IsNullOrEmpty($cmd)) { continue }

        switch -regex ($cmd) {
            '^(launch|l)$' {
                Clear-Screen
                Write-Host "Launching $($script:SELECTED_INSTANCE)..."
                Invoke-Hz play --instance $script:SELECTED_INSTANCE
                Clear-Screen
                Read-Host "Game exited. Press Enter to return to the menu..." | Out-Null
            }
            '^(prepare|p)$' {
                if ($script:IS_JAVA_INSTANCE) { Write-Host "Not available for Java instances."; Start-Sleep -Seconds 1; continue }
                Clear-Screen
                Write-Host "${script:BOLD}Prepare Instance: $($script:SELECTED_INSTANCE)${script:NC}"

                $javaInstId = "vanilla-26-3"
                $instOutput = Invoke-HzSilent instance list

                if ($instOutput -notmatch [regex]::Escape("($javaInstId)")) {
                    Write-Host "${script:YELLOW}Vanilla 26.3 (Java) instance not found. Creating it now...${script:NC}"
                    Invoke-Hz instance create "Vanilla 26.3" --minecraft "26.3"
                    Write-Host "${script:GREEN}Instance created successfully.${script:NC}"
                } else {
                    Write-Host "${script:GREEN}Found existing Vanilla 26.3 (Java) instance.${script:NC}"
                }

                $javaPath = Join-Path $env:LOCALAPPDATA "horizon\instances\$javaInstId"

                $instLine = ($instOutput -split "`n" | Where-Object { $_ -like "*($($script:SELECTED_INSTANCE))*" }) -join "`n"
                $instVersion = ""
                if ($instLine -match '\b(v[0-9]+\.|nightly-|native-)\S+') {
                    $instVersion = $Matches[0]
                }

                if (Test-Path -LiteralPath $javaPath -PathType Container) {
                    Write-Host "${script:CYAN}Preparing engine assets using assets from $javaPath...${script:NC}"
                    if ($instVersion) {
                        Invoke-Hz prepare --version $instVersion --minecraft $javaPath
                    } else {
                        Invoke-Hz prepare --minecraft $javaPath
                    }
                } else {
                    Write-Host "${script:RED}Warning: Instance folder at $javaPath not found. Falling back to Mojang download.${script:NC}"
                    if ($instVersion) {
                        Invoke-Hz prepare --version $instVersion --download
                    } else {
                        Invoke-Hz prepare --download
                    }
                }

                Write-Host "----------------------------------------------------------"
                Read-Host "Press Enter to return to the menu..." | Out-Null
            }
            '^(edit|e)$' {
                Page-EditInstance
            }
            '^(duplicate|d)$' {
                Write-Host "${script:BOLD}${script:CYAN}Enter new name for duplicate: ${script:NC}" -NoNewline
                $newName = Read-Host
                if ($newName) {
                    Write-Host "${script:CYAN}Duplicating...${script:NC}"
                    Invoke-Hz instance create $newName --copy $script:SELECTED_INSTANCE
                    Write-Host "----------------------------------------------------------"
                    Read-Host "Press Enter to return..." | Out-Null
                }
            }
            '^(open|o)$' {
                if (Test-Path -LiteralPath $script:SELECTED_PATH -PathType Container) {
                    try { Invoke-Item -LiteralPath $script:SELECTED_PATH } catch { Write-Host "Folder: $($script:SELECTED_PATH)" }
                } else {
                    Write-Host "${script:RED}Folder not found: $($script:SELECTED_PATH)${script:NC}"
                }
                Start-Sleep -Seconds 1
            }
            '^(export|x)$' {
                $doExport = $true
                while ($doExport) {
                    Clear-Screen
                    Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"
                    Write-Host "${script:BOLD}${script:PURPLE}  Export Instance: $($script:SELECTED_INSTANCE)${script:NC}"
                    Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"
                    Write-Host "Select export format:"
                    Write-Host "  ${script:CYAN}1)${script:NC} Modrinth Pack (.mrpack) - for sharing on Modrinth"
                    Write-Host "  ${script:CYAN}2)${script:NC} Zip Archive (.zip)      - plain archive of the instance folder"
                    Write-Host "  ${script:RED}Exit)${script:NC} Cancel"
                    Write-Host "${script:BOLD}${script:CYAN}format> ${script:NC}" -NoNewline
                    $fc = Read-Host

                    $ext = ""
                    $filterLabel = ""
                    $filterPattern = ""
                    switch ($fc) {
                        '1' { $ext = ".mrpack"; $filterLabel = "Modrinth Pack (*.mrpack)"; $filterPattern = "*.mrpack" }
                        '2' { $ext = ".zip";    $filterLabel = "Zip Archive (*.zip)";       $filterPattern = "*.zip" }
                        { $_ -in 'Exit','exit','0' } { $doExport = $false; break }
                        default { $doExport = $true; break }
                    }
                    if (-not $doExport) { break }
                    if ([string]::IsNullOrEmpty($ext)) { Write-Host "Invalid choice."; Start-Sleep -Seconds 1; continue }

                    $startDir = $env:USERPROFILE
                    $downloads = Join-Path $env:USERPROFILE "Downloads"
                    if (Test-Path -LiteralPath $downloads -PathType Container) { $startDir = $downloads }
                    elseif ($env:XDG_DOWNLOAD_DIR -and (Test-Path -LiteralPath $env:XDG_DOWNLOAD_DIR -PathType Container)) { $startDir = $env:XDG_DOWNLOAD_DIR }

                    $safeName = $script:SELECTED_INSTANCE -replace '[^A-Za-z0-9._-]', '_'
                    $defaultOut = "$safeName$ext"

                    Write-Host "${script:CYAN}Opening file dialog - choose where to save...${script:NC}"
                    $outFile = Show-GuiSaveFile -DefaultName $defaultOut -Title "Export $($script:SELECTED_INSTANCE)" -StartDir $startDir -FilterLabel $filterLabel -FilterPattern $filterPattern

                    if ([string]::IsNullOrEmpty($outFile)) {
                        Write-Host "${script:YELLOW}Export cancelled.${script:NC}"
                        $retry = Read-Host "Try a different format? [y/N]"
                        if ($retry -match '^[Yy]$') { continue }
                        break
                    }

                    if ($outFile -notmatch [regex]::Escape($ext) + '$') {
                        if ($outFile -match '\.(zip|mrpack)$') {
                            $outFile = [System.IO.Path]::ChangeExtension($outFile, $ext)
                        } else {
                            $outFile += $ext
                        }
                    }

                    $fmt = $ext.TrimStart('.')
                    Write-Host "${script:CYAN}Exporting $($script:SELECTED_INSTANCE) -> $outFile (format: $fmt)...${script:NC}"
                    Invoke-Hz instance export $script:SELECTED_INSTANCE --format $fmt --out $outFile
                    Write-Host "----------------------------------------------------------"
                    Read-Host "Press Enter to return..." | Out-Null
                    break
                }
            }
            '^(shortcut|s)$' {
                $desktop = Join-Path $env:USERPROFILE "Desktop"
                $desktopFile = Join-Path $desktop "$($script:SELECTED_INSTANCE).lnk"
                if (Test-Path -LiteralPath $desktop -PathType Container) {
                    try {
                        $ws = New-Object -ComObject WScript.Shell
                        $sc = $ws.CreateShortcut($desktopFile)
                        $sc.TargetPath = $script:HORIZON_EXE
                        $sc.Arguments  = "play --instance `"$($script:SELECTED_INSTANCE)`""
                        $sc.WorkingDirectory = $script:HORIZON_DIR
                        $sc.Save()
                        Write-Host "${script:GREEN}Shortcut created at $desktopFile${script:NC}"
                    } catch {
                        Write-Host "${script:RED}Could not create shortcut: $_${script:NC}"
                    }
                } else {
                    Write-Host "${script:RED}Desktop folder not found.${script:NC}"
                }
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^(delete|del|rm)$' {
                Write-Host "${script:BOLD}${script:RED}Are you sure you want to delete $($script:SELECTED_INSTANCE)? [y/N]: ${script:NC}" -NoNewline
                $confirm = Read-Host
                if ($confirm -match '^[Yy]$') {
                    Invoke-Hz instance delete $script:SELECTED_INSTANCE
                    Write-Host "${script:GREEN}Instance deleted.${script:NC}"
                    Read-Host "Press Enter to return to list..." | Out-Null
                    return
                }
            }
            { $_ -in 'Exit','exit','0' } { return }
            '^(1|mods)$' {
                if ($script:IS_JAVA_INSTANCE) { Write-Host "Not available for Java instances."; Start-Sleep -Seconds 1; continue }
                while ($true) {
                    Clear-Screen
                    Write-Host "${script:BOLD}-- Installed Mods ($($script:SELECTED_INSTANCE)) --${script:NC}"

                    $modsOutput = Invoke-HzSilent mods list --instance $script:SELECTED_INSTANCE
                    $modLines = @()
                    $modSlugs = @()

                    foreach ($line in ($modsOutput -split "`n")) {
                        if ($line -and $line -notmatch '^\s' -and $line -notmatch '^No mods' -and $line -notmatch '^error') {
                            $modLines += $line
                        }
                    }

                    if ($modLines.Count -eq 0) {
                        Write-Host "  (No mods installed)"
                    } else {
                        for ($i = 0; $i -lt $modLines.Count; $i++) {
                            $line = $modLines[$i]
                            if ($line -match '\((.*)\)') { $modSlugs += $Matches[1] }
                            else { $modSlugs += ($line -split '\s+')[0] }
                            Write-Host "  ${script:BOLD}[$($i+1)]${script:NC} $line"
                        }
                    }

                    $localFiles = @()
                    if (Test-Path -LiteralPath $script:SELECTED_PATH -PathType Container) {
                        $localFiles = @(Get-ChildItem -LiteralPath $script:SELECTED_PATH -Recurse -File -ErrorAction SilentlyContinue |
                            Where-Object { $_.Extension -in '.hmod', '.hnmod', '.jar', '.wasm' } |
                            ForEach-Object { $_.FullName.Substring($script:SELECTED_PATH.Length).TrimStart('\','/') })
                    }

                    if ($localFiles.Count -gt 0) {
                        Write-Host "`n${script:YELLOW}Files in instance folder:${script:NC}"
                        foreach ($f in $localFiles) {
                            if ($modsOutput -notmatch [regex]::Escape($f)) {
                                Write-Host "  ${script:GREEN}$f${script:NC}"
                            }
                        }
                    }
                    Write-Host ""

                    Write-Host "------------------------------------------------------------------"
                    Write-Host "${script:BOLD}Commands:${script:NC}"
                    Write-Host "  ${script:CYAN}check (c)${script:NC}     - Check for updates for all mods"
                    Write-Host "  ${script:CYAN}update all (ua)${script:NC}- Update all mods"
                    Write-Host "  ${script:CYAN}update <id>${script:NC}   - Update a specific mod"
                    Write-Host "  ${script:RED}remove <id>${script:NC}   - Remove a mod"
                    Write-Host "  ${script:PURPLE}build${script:NC}         - Compile native mods against a specific version"
                    Write-Host "  ${script:PURPLE}rebuild (r)${script:NC}   - Compile native mods against current version"
                    Write-Host "  ${script:YELLOW}Exit${script:NC}          - Return to instance menu"
                    Write-Host "${script:BOLD}${script:CYAN}mods> ${script:NC}" -NoNewline
                    $mCmd = Read-Host
                    if ([string]::IsNullOrEmpty($mCmd)) { continue }

                    if ($mCmd -in 'Exit','exit','q','0') { break }
                    elseif ($mCmd -in 'check','c') {
                        Write-Host "${script:YELLOW}Checking for updates...${script:NC}"
                        Invoke-Hz mods update --check --instance $script:SELECTED_INSTANCE
                        Read-Host "Press Enter to continue..." | Out-Null
                    }
                    elseif ($mCmd -in 'update all','ua') {
                        Write-Host "${script:YELLOW}Updating all mods...${script:NC}"
                        Write-Host "${script:BOLD}${script:CYAN}Proceed with update? [y/N]: ${script:NC}" -NoNewline
                        $uc = Read-Host
                        if ($uc -match '^[Yy]$') {
                            Invoke-Hz mods update --instance $script:SELECTED_INSTANCE
                        }
                        Read-Host "Press Enter to continue..." | Out-Null
                    }
                    elseif ($mCmd -match '^update\s+(.*)') {
                        $target = $Matches[1]
                        $resolved = ""
                        if ($target -match '^\d+$') {
                            $idx = [int]$target - 1
                            if ($idx -ge 0 -and $idx -lt $modSlugs.Count) { $resolved = $modSlugs[$idx] }
                        } else { $resolved = $target }
                        if ($resolved) {
                            Write-Host "Updating mod '$resolved'..."
                            Invoke-Hz mods update $resolved --instance $script:SELECTED_INSTANCE
                        } else { Write-Host "${script:RED}Invalid mod ID.${script:NC}" }
                        Read-Host "Press Enter to continue..." | Out-Null
                    }
                    elseif ($mCmd -match '^remove\s+(.*)') {
                        $target = $Matches[1]
                        $resolved = ""
                        if ($target -match '^\d+$') {
                            $idx = [int]$target - 1
                            if ($idx -ge 0 -and $idx -lt $modSlugs.Count) { $resolved = $modSlugs[$idx] }
                        } else { $resolved = $target }
                        if ($resolved) {
                            Write-Host "Removing mod '$resolved'..."
                            Invoke-Hz mods remove $resolved --instance $script:SELECTED_INSTANCE
                        } else { Write-Host "${script:RED}Invalid mod ID.${script:NC}" }
                        Read-Host "Press Enter to continue..." | Out-Null
                    }
                    elseif ($mCmd -eq 'build' -or $mCmd -eq 'rebuild' -or $mCmd -eq 'r') {
                        $bArgs = @("native-build", "--instance", $script:SELECTED_INSTANCE, "--trust-native-code")
                        if ($mCmd -eq 'build') {
                            Clear-Screen
                            Write-Host "${script:BOLD}Build Options for $($script:SELECTED_INSTANCE):${script:NC}"
                            Write-Host "  ${script:CYAN}1)${script:NC} Build on current installed version"
                            Write-Host "  ${script:CYAN}2)${script:NC} Build on a specific installed version"
                            Write-Host "  ${script:RED}Exit)${script:NC} Cancel"
                            Write-Host "${script:BOLD}${script:CYAN}choice> ${script:NC}" -NoNewline
                            $bOpt = Read-Host
                            if ($bOpt -in 'Exit','exit','0') { continue }
                            if ($bOpt -eq '2') {
                                Write-Host "`n${script:CYAN}Installed base versions:${script:NC}"
                                try {
                                    $parsed = (Invoke-HzSilent versions --installed --json) | ConvertFrom-Json
                                    @($parsed.installed) | Where-Object { $_ -notlike 'native-*' } | ForEach-Object -Begin { $n = 1 } -Process { Write-Host "  $n) $_"; $n++ }
                                } catch { }
                                Write-Host "${script:BOLD}${script:CYAN}Enter base version tag: ${script:NC}" -NoNewline
                                $baseTag = Read-Host
                                if ($baseTag) { $bArgs += @("--version", $baseTag) }
                            }
                        }
                        Write-Host "${script:CYAN}Building native mods...${script:NC}"
                        $buildOut = Invoke-HzSilent @bArgs
                        Write-Host $buildOut
                        if ($buildOut -match '(native-[A-Za-z0-9-]+)') {
                            $newNativeTag = $Matches[1]
                            Write-Host "${script:CYAN}Setting instance '$($script:SELECTED_INSTANCE)' to use the new build '$newNativeTag'...${script:NC}"
                            Invoke-Hz instance version $script:SELECTED_INSTANCE $newNativeTag
                            Write-Host "${script:GREEN}Successfully built and selected native version '$newNativeTag'.${script:NC}"
                        } else {
                            Write-Host "${script:YELLOW}Build finished. (Launcher should have auto-selected the new version)${script:NC}"
                        }
                        Read-Host "Press Enter to continue..." | Out-Null
                    }
                    else {
                        Write-Host "${script:RED}Unknown command.${script:NC}"
                        Start-Sleep -Seconds 1
                    }
                }
            }
            '^(2|worlds)$' {
                Clear-Screen; Write-Host "${script:BOLD}-- Worlds --${script:NC}"; Invoke-Hz worlds list --instance $script:SELECTED_INSTANCE
                Write-Host ""; Read-Host "Press Enter to return..." | Out-Null
            }
            '^(3|servers)$' {
                Clear-Screen; Write-Host "${script:BOLD}-- Saved Servers --${script:NC}"; Invoke-Hz multiplayer list --instance $script:SELECTED_INSTANCE
                Write-Host ""; Read-Host "Press Enter to return..." | Out-Null
            }
            '^(4|packs)$' {
                Clear-Screen; Write-Host "${script:BOLD}-- Resource Packs --${script:NC}"; Invoke-Hz packs list --instance $script:SELECTED_INSTANCE
                Write-Host ""; Read-Host "Press Enter to return..." | Out-Null
            }
            '^(5|shaders)$' {
                Clear-Screen; Write-Host "${script:BOLD}-- Shaders --${script:NC}"; Invoke-Hz packs list --instance $script:SELECTED_INSTANCE
                Write-Host ""; Read-Host "Press Enter to return..." | Out-Null
            }
            '^(6|screenshots)$' {
                Clear-Screen; Write-Host "${script:BOLD}-- Screenshots --${script:NC}"; Invoke-Hz screenshots list --instance $script:SELECTED_INSTANCE
                Write-Host ""; Read-Host "Press Enter to return..." | Out-Null
            }
            '^(7|log)$' {
                Clear-Screen; Write-Host "${script:BOLD}-- Log --${script:NC}"
                Invoke-Hz logs $script:SELECTED_INSTANCE
                if ($LASTEXITCODE -ne 0) { Invoke-Hz logs }
                Write-Host ""; Read-Host "Press Enter to return..." | Out-Null
            }
            default {
                Write-Host "Unknown command."
                Start-Sleep -Seconds 1
            }
        }
    }
}

function Page-Instances {
    while ($true) {
        Clear-Screen
        Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"
        Write-Host "${script:BOLD}${script:PURPLE}  Horizon Launcher - Instances${script:NC}"
        Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"

        $instancesRaw = Invoke-HzSilent instance list
        if ([string]::IsNullOrEmpty($instancesRaw)) { $instancesRaw = Invoke-HzSilent instance }

        $displayLines = @()
        $instIds      = @()
        $instPaths    = @()
        $instJava     = @()

        foreach ($line in ($instancesRaw -split "`n")) {
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            if ($line -notmatch '^\s+(/|[A-Za-z]:[\\/])') {
                $displayLines += $line
                if ($line -match '\[Java\]' -or $line -match 'Java Edition') { $instJava += $true }
                else { $instJava += $false }
            } else {
                $p = $line.TrimStart()
                $instPaths += $p
                $instIds += (Split-Path -Leaf $p)
            }
        }

        if ($displayLines.Count -eq 0) {
            Write-Host "No instances found."
        } else {
            for ($i = 0; $i -lt $displayLines.Count; $i++) {
                $line = $displayLines[$i].TrimStart()
                Write-Host "  ${script:BOLD}${script:CYAN}$($i+1))${script:NC} $line"
            }
        }

        Write-Host ""
        Write-Host "Type '${script:CYAN}sel <number>${script:NC}' or '${script:CYAN}sel <instance_name>${script:NC}' to select an instance."
        Write-Host "Type '${script:CYAN}create${script:NC}' to open the Create Instance wizard."
        Write-Host "Type '${script:CYAN}refresh (r)${script:NC}' to re-fetch."
        Write-Host "Type ${script:YELLOW}Exit${script:NC} to log out and return to Login Screen."
        Write-Host "------------------------------------------------------------------"
        Write-Host "${script:BOLD}${script:CYAN}instances> ${script:NC}" -NoNewline
        $cmd = Read-Host
        if ([string]::IsNullOrEmpty($cmd)) { continue }

        if ($cmd -in 'Exit','exit','0') { return }
        elseif ($cmd -eq 'create') { Page-CreateInstance }
        elseif ($cmd -in 'refresh','r') { continue }
        elseif ($cmd -match '^sel\s+(.*)') { Select-Instance -Target $Matches[1] -Ids $instIds -Paths $instPaths -Javas $instJava }
        elseif ($cmd -match '^\d+$') { Select-Instance -Target $cmd -Ids $instIds -Paths $instPaths -Javas $instJava }
        else {
            Write-Host "${script:RED}Unknown command. Use 'sel <number>', 'create', or 'Exit'.${script:NC}"
            Start-Sleep -Seconds 1
        }
    }
}

function Select-Instance {
    param(
        [string]$Target,
        [string[]]$Ids,
        [string[]]$Paths,
        [bool[]]$Javas
    )
    $selectedIdx = -1
    if ($Target -match '^\d+$') {
        $n = [int]$Target
        if ($n -ge 1 -and $n -le $Ids.Count) { $selectedIdx = $n - 1 }
    } else {
        for ($i = 0; $i -lt $Ids.Count; $i++) {
            if ($Ids[$i] -eq $Target) { $selectedIdx = $i; break }
        }
    }

    if ($selectedIdx -ge 0) {
        $script:SELECTED_INSTANCE = $Ids[$selectedIdx]
        $script:SELECTED_PATH     = $Paths[$selectedIdx]
        $script:IS_JAVA_INSTANCE  = $Javas[$selectedIdx]
        Page-InstanceMenu
    } else {
        Write-Host "${script:RED}Instance '$Target' not found.${script:NC}"
        Start-Sleep -Seconds 2
    }
}

# ─────────────────────────────────────────────────────────────
# Server List Menu
# ─────────────────────────────────────────────────────────────
function Page-Servers {
    while ($true) {
        Clear-Screen
        Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"
        Write-Host "${script:BOLD}${script:PURPLE}  Horizon Launcher - Servers${script:NC}"
        Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"

        $serversJson = Invoke-HzSilent servers list --json

        $srvNames   = @()
        $srvRunning = @()
        $parsed = $false

        if ($serversJson -and $serversJson -notmatch 'error') {
            try {
                $data = $serversJson | ConvertFrom-Json -ErrorAction Stop
                if ($data) {
                    $srvNames   = @($data | ForEach-Object { $_.name })
                    $srvRunning = @($data | ForEach-Object { $_.running })
                    $parsed = $true
                }
            } catch { }
        }

        if ($parsed -and $srvNames.Count -gt 0) {
            for ($i = 0; $i -lt $srvNames.Count; $i++) {
                if ($srvRunning[$i] -eq $true -or $srvRunning[$i] -eq 'true') {
                    Write-Host "  ${script:BOLD}${script:CYAN}$($i+1))${script:NC} $($srvNames[$i]) ${script:GREEN}[Running]${script:NC}"
                } else {
                    Write-Host "  ${script:BOLD}${script:CYAN}$($i+1))${script:NC} $($srvNames[$i]) ${script:RED}[Stopped]${script:NC}"
                }
            }
        } else {
            Write-Host "Fetching servers..."
            $raw = Invoke-HzSilent servers list
            if ([string]::IsNullOrEmpty($raw)) { $raw = Invoke-HzSilent servers }
            Write-Host $raw
            if ([string]::IsNullOrEmpty($raw)) { Write-Host "No servers found." }
        }

        Write-Host ""
        Write-Host "Type '${script:CYAN}sel <number>${script:NC}' or '${script:CYAN}sel <name>${script:NC}' to select a server."
        Write-Host "Type '${script:CYAN}create${script:NC}' to open the Create Server wizard."
        Write-Host "Type '${script:CYAN}refresh (r)${script:NC}' to re-fetch."
        Write-Host "Type ${script:YELLOW}Exit${script:NC} to return to Main Menu."
        Write-Host "------------------------------------------------------------------"
        Write-Host "${script:BOLD}${script:CYAN}servers> ${script:NC}" -NoNewline
        $cmd = Read-Host
        if ([string]::IsNullOrEmpty($cmd)) { continue }

        if ($cmd -in 'Exit','exit','0') { return }
        elseif ($cmd -eq 'create') { Page-CreateServer }
        elseif ($cmd -in 'refresh','r') { continue }
        elseif ($cmd -match '^sel\s+(.*)') {
            $target = $Matches[1]
            $idx = -1
            if ($target -match '^\d+$' -and [int]$target -ge 1 -and [int]$target -le $srvNames.Count) {
                $idx = [int]$target - 1
            } else {
                for ($i = 0; $i -lt $srvNames.Count; $i++) {
                    if ($srvNames[$i] -eq $target) { $idx = $i; break }
                }
            }
            if ($idx -ge 0) {
                $script:SELECTED_SERVER = $srvNames[$idx]
                Page-ServerMenu
            } else {
                Write-Host "Server not found."
                Start-Sleep -Seconds 2
            }
        }
        elseif ($cmd -match '^\d+$' -and [int]$cmd -ge 1 -and [int]$cmd -le $srvNames.Count) {
            $script:SELECTED_SERVER = $srvNames[[int]$cmd - 1]
            Page-ServerMenu
        } else {
            Write-Host "Unknown command."
            Start-Sleep -Seconds 1
        }
    }
}

# ─────────────────────────────────────────────────────────────
# Server Detail Menu
# ─────────────────────────────────────────────────────────────
function Page-ServerMenu {
    while ($true) {
        Clear-Screen

        $srvJson = Invoke-HzSilent servers list --json
        $isRunning = $false
        if ($srvJson -and $srvJson -notmatch 'error') {
            try {
                $data = $srvJson | ConvertFrom-Json -ErrorAction Stop
                $entry = $data | Where-Object { $_.name -eq $script:SELECTED_SERVER }
                if ($entry -and $entry.phase -eq 'running') { $isRunning = $true }
            } catch { }
        }

        $statusTag = if ($isRunning) { "${script:GREEN}[Running]${script:NC}" } else { "${script:RED}[Stopped]${script:NC}" }
        Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"
        Write-Host "${script:BOLD}${script:PURPLE}  Server: ${script:WHITE}$($script:SELECTED_SERVER)${script:NC} $statusTag"
        Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"
        Write-Host "${script:BOLD}Lifecycle:${script:NC}"
        Write-Host "  ${script:CYAN}console${script:NC}       - Start in a new terminal (closing stops)"
        Write-Host "  ${script:GREEN}start${script:NC}         - Start in the background"
        Write-Host "  ${script:RED}stop${script:NC}          - Stop the server"
        Write-Host "  ${script:YELLOW}restart${script:NC}       - Restart the server"
        Write-Host ""
        Write-Host "${script:BOLD}Info & Console:${script:NC}"
        Write-Host "  ${script:CYAN}status${script:NC}        - Show server status (TPS, players, RAM)"
        Write-Host "  ${script:CYAN}cmd${script:NC}           - Send a single console command"
        Write-Host "  ${script:CYAN}logs${script:NC}          - View logs"
        Write-Host "  ${script:CYAN}logs -f${script:NC}       - Follow logs"
        Write-Host "  ${script:CYAN}players${script:NC}       - List online players"
        Write-Host ""
        Write-Host "${script:BOLD}Player Management:${script:NC}"
        Write-Host "  ${script:CYAN}op${script:NC} / ${script:CYAN}deop${script:NC}       - Grant/revoke operator status"
        Write-Host "  ${script:CYAN}whitelist${script:NC}     - Manage whitelist (on/off/list/add/remove)"
        Write-Host "  ${script:RED}kick${script:NC} / ${script:RED}ban${script:NC}        - Kick or ban a player"
        Write-Host "  ${script:GREEN}pardon${script:NC}        - Pardon a banned player"
        Write-Host "  ${script:RED}ban-ip${script:NC} / ${script:GREEN}pardon-ip${script:NC} - IP ban management"
        Write-Host ""
        Write-Host "${script:BOLD}Backups:${script:NC}"
        Write-Host "  ${script:CYAN}backup${script:NC}        - Create a backup"
        Write-Host "  ${script:CYAN}backups${script:NC}       - List backups"
        Write-Host "  ${script:GREEN}restore${script:NC}       - Restore from a backup"
        Write-Host ""
        Write-Host "${script:BOLD}Config & Management:${script:NC}"
        Write-Host "  ${script:CYAN}config${script:NC}        - View server config"
        Write-Host "  ${script:CYAN}config set${script:NC}    - Set a config value"
        Write-Host "  ${script:CYAN}panel${script:NC}         - Get a web panel login link"
        Write-Host "  ${script:CYAN}update${script:NC}        - Update to latest release"
        Write-Host "  ${script:YELLOW}rollback${script:NC}      - Roll back to previous release"
        Write-Host "  ${script:CYAN}init${script:NC}          - Initialize server files"
        Write-Host "  ${script:CYAN}service install${script:NC}- Start with computer boot"
        Write-Host "  ${script:CYAN}setup${script:NC}         - Setup assets for servers"
        Write-Host ""
        Write-Host "${script:BOLD}Other:${script:NC}"
        Write-Host "  ${script:RED}delete${script:NC}        - Delete server completely (removes files)"
        Write-Host "  ${script:YELLOW}forget${script:NC}        - Remove from list (folder stays)"
        Write-Host "  ${script:YELLOW}Exit${script:NC}          - Return to server list"
        Write-Host "------------------------------------------------------------------"
        Write-Host "${script:DIM}Full docs: https://playhorizon.dev/docs/hosting (section 5)${script:NC}"
        Write-Host "${script:BOLD}${script:CYAN}[$($script:SELECTED_SERVER)]> ${script:NC}" -NoNewline
        $cmd = Read-Host
        if ([string]::IsNullOrEmpty($cmd)) { continue }

        switch -regex ($cmd) {
            '^console$' {
                if ($isRunning) {
                    Write-Host "${script:RED}Server is already running in the background!${script:NC}"
                    Write-Host "Use 'cmd' to send commands, or 'logs -f' to view console output."
                    Read-Host "Press Enter to return..." | Out-Null
                    continue
                }
                Clear-Screen
                Write-Host "Opening server in a new terminal window..."

                $safeName = $script:SELECTED_SERVER -replace '[^A-Za-z0-9._-]', '_'
                $srvScript = Join-Path $env:TEMP "horizon_srv_$safeName.ps1"
                @"
Set-Location '$($script:HORIZON_DIR)'
Write-Host 'Starting $($script:SELECTED_SERVER)...'
& '$($script:HORIZON_EXE)' servers run '$($script:SELECTED_SERVER)' -- run
Write-Host ''
Write-Host 'Server stopped or terminal closed. Press Enter to close...'
Read-Host | Out-Null
"@ | Set-Content -LiteralPath $srvScript -Encoding UTF8

                $launched = $false
                try {
                    if (Get-Command wt.exe -ErrorAction SilentlyContinue) {
                        Start-Process wt -ArgumentList "pwsh", "-NoExit", "-File", $srvScript
                        $launched = $true
                    }
                } catch { }
                if (-not $launched) {
                    try {
                        if (Get-Command pwsh -ErrorAction SilentlyContinue) {
                            Start-Process pwsh -ArgumentList "-NoExit", "-File", $srvScript
                            $launched = $true
                        }
                    } catch { }
                }
                if (-not $launched) {
                    try {
                        if (Get-Command powershell -ErrorAction SilentlyContinue) {
                            Start-Process powershell -ArgumentList "-NoExit", "-File", $srvScript
                            $launched = $true
                        }
                    } catch { }
                }
                if (-not $launched) {
                    Write-Host "${script:RED}No terminal emulator found. Falling back to background.${script:NC}"
                    Invoke-Hz servers run $script:SELECTED_SERVER -- start
                } else {
                    Write-Host "Terminal launched."
                }
                Start-Sleep -Seconds 2
            }
            '^start$' {
                if ($isRunning) {
                    Write-Host "${script:YELLOW}Server is already running.${script:NC}"
                    Read-Host "Press Enter to return..." | Out-Null
                    continue
                }
                Clear-Screen
                Write-Host "Starting $($script:SELECTED_SERVER) in background..."
                Invoke-Hz servers run $script:SELECTED_SERVER -- start
                Write-Host "----------------------------------------------------------"
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^stop$' {
                if (-not $isRunning) {
                    Write-Host "${script:YELLOW}Server is not running.${script:NC}"
                    Read-Host "Press Enter to return..." | Out-Null
                    continue
                }
                Clear-Screen
                Write-Host "Stopping $($script:SELECTED_SERVER)..."
                Invoke-Hz servers run $script:SELECTED_SERVER -- stop
                Write-Host "----------------------------------------------------------"
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^restart$' {
                Clear-Screen
                Write-Host "Restarting $($script:SELECTED_SERVER)..."
                Invoke-Hz servers run $script:SELECTED_SERVER -- restart
                Write-Host "----------------------------------------------------------"
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^status$' {
                Clear-Screen
                Write-Host "${script:BOLD}Status for $($script:SELECTED_SERVER):${script:NC}"
                Invoke-Hz servers run $script:SELECTED_SERVER -- status
                Write-Host "----------------------------------------------------------"
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^cmd$' {
                Write-Host "${script:BOLD}${script:CYAN}Enter console command: ${script:NC}" -NoNewline
                $srvCmd = Read-Host
                if ($srvCmd) { Invoke-Hz servers run $script:SELECTED_SERVER -- cmd $srvCmd }
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^logs$' {
                Clear-Screen
                Write-Host "${script:BOLD}Logs for $($script:SELECTED_SERVER):${script:NC}"
                Invoke-Hz servers run $script:SELECTED_SERVER -- logs
                Write-Host "----------------------------------------------------------"
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^logs -f$' {
                Clear-Screen
                Write-Host "${script:BOLD}Following logs for $($script:SELECTED_SERVER) (Press Ctrl+C to stop):${script:NC}"
                Invoke-Hz servers run $script:SELECTED_SERVER -- logs -f
                Write-Host "----------------------------------------------------------"
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^players$' {
                Clear-Screen
                Write-Host "${script:BOLD}Players online:${script:NC}"
                Invoke-Hz servers run $script:SELECTED_SERVER -- players
                Write-Host "----------------------------------------------------------"
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^op$' {
                Write-Host "${script:BOLD}${script:CYAN}Player name to OP: ${script:NC}" -NoNewline
                $p = Read-Host
                if ($p) { Invoke-Hz servers run $script:SELECTED_SERVER -- op $p }
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^deop$' {
                Write-Host "${script:BOLD}${script:CYAN}Player name to DEOP: ${script:NC}" -NoNewline
                $p = Read-Host
                if ($p) { Invoke-Hz servers run $script:SELECTED_SERVER -- deop $p }
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^whitelist$' {
                Clear-Screen
                Write-Host "${script:BOLD}Whitelist Management for $($script:SELECTED_SERVER):${script:NC}"
                Write-Host "  ${script:CYAN}on${script:NC}        - Enable whitelist"
                Write-Host "  ${script:CYAN}off${script:NC}       - Disable whitelist"
                Write-Host "  ${script:CYAN}list${script:NC}      - Show whitelisted players"
                Write-Host "  ${script:CYAN}add${script:NC} NAME  - Add player to whitelist"
                Write-Host "  ${script:CYAN}remove${script:NC} NAME - Remove player from whitelist"
                Write-Host "  ${script:RED}Exit${script:NC}      - Cancel"
                Write-Host "${script:BOLD}${script:CYAN}whitelist> ${script:NC}" -NoNewline
                $wl = Read-Host
                switch -regex ($wl) {
                    '^on$'     { Invoke-Hz servers run $script:SELECTED_SERVER -- whitelist on     }
                    '^off$'    { Invoke-Hz servers run $script:SELECTED_SERVER -- whitelist off    }
                    '^list$'   { Invoke-Hz servers run $script:SELECTED_SERVER -- whitelist list   }
                    '^add' {
                        Write-Host "${script:BOLD}${script:CYAN}Player name: ${script:NC}" -NoNewline
                        $p = Read-Host
                        if ($p) { Invoke-Hz servers run $script:SELECTED_SERVER -- whitelist add $p }
                    }
                    '^remove' {
                        Write-Host "${script:BOLD}${script:CYAN}Player name: ${script:NC}" -NoNewline
                        $p = Read-Host
                        if ($p) { Invoke-Hz servers run $script:SELECTED_SERVER -- whitelist remove $p }
                    }
                }
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^kick$' {
                Write-Host "${script:BOLD}${script:CYAN}Player to kick: ${script:NC}" -NoNewline
                $p = Read-Host
                if ($p) { Invoke-Hz servers run $script:SELECTED_SERVER -- kick $p }
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^ban$' {
                Write-Host "${script:BOLD}${script:CYAN}Player to ban: ${script:NC}" -NoNewline
                $p = Read-Host
                if ($p) { Invoke-Hz servers run $script:SELECTED_SERVER -- ban $p }
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^pardon$' {
                Write-Host "${script:BOLD}${script:CYAN}Player to pardon: ${script:NC}" -NoNewline
                $p = Read-Host
                if ($p) { Invoke-Hz servers run $script:SELECTED_SERVER -- pardon $p }
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^ban-ip$' {
                Write-Host "${script:BOLD}${script:CYAN}IP to ban: ${script:NC}" -NoNewline
                $ip = Read-Host
                if ($ip) { Invoke-Hz servers run $script:SELECTED_SERVER -- ban-ip $ip }
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^pardon-ip$' {
                Write-Host "${script:BOLD}${script:CYAN}IP to pardon: ${script:NC}" -NoNewline
                $ip = Read-Host
                if ($ip) { Invoke-Hz servers run $script:SELECTED_SERVER -- pardon-ip $ip }
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^backup$' {
                Clear-Screen
                Write-Host "Creating backup for $($script:SELECTED_SERVER)..."
                Invoke-Hz servers run $script:SELECTED_SERVER -- backup
                Write-Host "----------------------------------------------------------"
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^backups$' {
                Clear-Screen
                Write-Host "${script:BOLD}Backups for $($script:SELECTED_SERVER):${script:NC}"
                Invoke-Hz servers run $script:SELECTED_SERVER -- backups
                Write-Host "----------------------------------------------------------"
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^restore$' {
                Write-Host "${script:BOLD}${script:CYAN}Backup name to restore: ${script:NC}" -NoNewline
                $b = Read-Host
                if ($b) { Invoke-Hz servers run $script:SELECTED_SERVER -- restore $b }
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^config$' {
                Clear-Screen
                Write-Host "${script:BOLD}Config for $($script:SELECTED_SERVER):${script:NC}"
                Invoke-Hz servers run $script:SELECTED_SERVER -- config
                Write-Host "----------------------------------------------------------"
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^config set$' {
                Write-Host "${script:BOLD}${script:CYAN}Enter KEY=VALUE: ${script:NC}" -NoNewline
                $kv = Read-Host
                if ($kv) { Invoke-Hz servers run $script:SELECTED_SERVER -- config set $kv }
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^panel$' {
                Clear-Screen
                Write-Host "Generating panel link for $($script:SELECTED_SERVER)..."
                Invoke-Hz servers run $script:SELECTED_SERVER -- panel
                Write-Host "----------------------------------------------------------"
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^update$' {
                Clear-Screen
                Write-Host "Updating $($script:SELECTED_SERVER)..."
                Invoke-Hz servers run $script:SELECTED_SERVER -- update
                Write-Host "----------------------------------------------------------"
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^rollback$' {
                Clear-Screen
                Write-Host "Rolling back $($script:SELECTED_SERVER)..."
                Invoke-Hz servers run $script:SELECTED_SERVER -- rollback
                Write-Host "----------------------------------------------------------"
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^init$' {
                Clear-Screen
                Write-Host "Initializing server files for $($script:SELECTED_SERVER)..."
                Invoke-Hz servers run $script:SELECTED_SERVER -- init
                Write-Host "----------------------------------------------------------"
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^service install$' {
                Clear-Screen
                Write-Host "Installing service for $($script:SELECTED_SERVER)..."
                Invoke-Hz servers run $script:SELECTED_SERVER -- service install
                Write-Host "----------------------------------------------------------"
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^(setup|set-up)$' {
                Clear-Screen
                Write-Host "Setting up server files..."
                Invoke-Hz servers set-up
                Write-Host "----------------------------------------------------------"
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^delete$' {
                Write-Host "${script:BOLD}${script:RED}Are you sure you want to delete $($script:SELECTED_SERVER) and its files? [y/N]: ${script:NC}" -NoNewline
                $confirm = Read-Host
                if ($confirm -match '^[Yy]$') {
                    $srvDir = ""
                    try {
                        $data = (Invoke-HzSilent servers list --json) | ConvertFrom-Json
                        $entry = $data | Where-Object { $_.name -eq $script:SELECTED_SERVER }
                        if ($entry) { $srvDir = $entry.dir }
                    } catch { }
                    Invoke-Hz servers forget $script:SELECTED_SERVER
                    if ($srvDir -and $srvDir -ne 'null') { Remove-Item -LiteralPath $srvDir -Recurse -Force -ErrorAction SilentlyContinue }
                    Write-Host "${script:GREEN}Server deleted.${script:NC}"
                    Read-Host "Press Enter to return..." | Out-Null
                    return
                }
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^forget$' {
                Write-Host "${script:BOLD}${script:RED}Are you sure you want to forget $($script:SELECTED_SERVER)? [y/N]: ${script:NC}" -NoNewline
                $confirm = Read-Host
                if ($confirm -match '^[Yy]$') { Invoke-Hz servers forget $script:SELECTED_SERVER }
                Read-Host "Press Enter to return..." | Out-Null
            }
            { $_ -in 'Exit','exit','0' } { return }
            default {
                Write-Host "Unknown command."
                Start-Sleep -Seconds 1
            }
        }
    }
}

# ─────────────────────────────────────────────────────────────
# Create Server Wizard
# ─────────────────────────────────────────────────────────────
function Page-CreateServer {
    Clear-Screen
    Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"
    Write-Host "${script:BOLD}${script:PURPLE}  Create a new Server${script:NC}"
    Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"

    Write-Host "${script:BOLD}${script:CYAN}Server Name: ${script:NC}" -NoNewline
    $srvName = Read-Host
    if ([string]::IsNullOrWhiteSpace($srvName)) {
        Write-Host "Name cannot be empty."
        Start-Sleep -Seconds 1
        return
    }

    $cliArgs = @("servers", "create", "--name", $srvName)

    Write-Host "${script:BOLD}${script:CYAN}Seed (optional): ${script:NC}" -NoNewline
    $seed = Read-Host
    if ($seed) { $cliArgs += @("--seed", $seed) }

    Write-Host "${script:BOLD}${script:CYAN}Mode (survival/creative/adventure/spectator) (optional): ${script:NC}" -NoNewline
    $mode = Read-Host
    if ($mode) { $cliArgs += @("--mode", $mode.ToLower()) }

    Write-Host "${script:BOLD}${script:CYAN}Difficulty (peaceful/easy/normal/hard) (optional): ${script:NC}" -NoNewline
    $difficulty = Read-Host
    if ($difficulty) { $cliArgs += @("--difficulty", $difficulty.ToLower()) }

    Write-Host "${script:BOLD}${script:CYAN}Max Players (optional): ${script:NC}" -NoNewline
    $maxPlayers = Read-Host
    if ($maxPlayers) {
        if ($maxPlayers -match '^\d+$' -and [long]$maxPlayers -le 4294967295) {
            $cliArgs += @("--max-players", $maxPlayers)
        } else {
            Write-Host "${script:RED}Invalid max players. Must be a number between 0 and 4294967295. Using default.${script:NC}"
            Start-Sleep -Seconds 2
        }
    }

    Write-Host "${script:BOLD}${script:CYAN}Accept EULA? [y/N]: ${script:NC}" -NoNewline
    $eula = Read-Host
    if ($eula -match '^[Yy]$') { $cliArgs += "--accept-eula" }

    Write-Host "${script:BOLD}${script:CYAN}Offline Mode? [y/N]: ${script:NC}" -NoNewline
    $offline = Read-Host
    if ($offline -match '^[Yy]$') { $cliArgs += "--offline" }

    Clear-Screen
    Write-Host "Creating server '$srvName'..."
    Invoke-Hz @cliArgs
    Write-Host "----------------------------------------------------------"
    Read-Host "Press Enter to return to server list..." | Out-Null
}

# ─────────────────────────────────────────────────────────────
# Mod Browser
# ─────────────────────────────────────────────────────────────
function Add-ParsedModResults {
    param(
        [string]$Raw,
        [string]$Source,
        [System.Collections.Generic.List[string]]$Headers,
        [System.Collections.Generic.List[string]]$Slugs,
        [System.Collections.Generic.List[string]]$Metas,
        [System.Collections.Generic.List[string]]$Sources
    )
    if ([string]::IsNullOrWhiteSpace($Raw)) { return }
    if ($Raw -match '^(Error|error)(:|\s)' -or
        $Raw -match 'connection refused' -or
        $Raw -match 'Failed to connect' -or
        $Raw -match 'failed to connect') {
        return
    }

    $pendingHeader = ""
    $pendingSlug   = ""
    $tmpMeta       = ""

    foreach ($line in ($Raw -split "`n")) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        if ($line -match 'horizon-launcher mods check') { continue }

        if ($line -notmatch '^\s') {
            if ($pendingHeader) {
                $Headers.Add($pendingHeader)
                $Slugs.Add($pendingSlug)
                $Metas.Add($tmpMeta)
                $Sources.Add($Source)
                $tmpMeta = ""
            }
            if ($line -match '^(.*)\ \((.*)\)\ (.*)$') {
                $pendingHeader = "${script:GREEN}$($Matches[1])${script:NC} ${script:CYAN}($($Matches[2]))${script:NC} ${script:YELLOW}$($Matches[3])${script:NC}"
                $pendingSlug   = $Matches[2]
            } else {
                $pendingHeader = "${script:GREEN}$line${script:NC}"
                $pendingSlug   = $line
            }
        } else {
            if ($tmpMeta) { $tmpMeta += "`n$line" } else { $tmpMeta = $line }
        }
    }
    if ($pendingHeader) {
        $Headers.Add($pendingHeader)
        $Slugs.Add($pendingSlug)
        $Metas.Add($tmpMeta)
        $Sources.Add($Source)
    }
}

function Page-ModBrowser {
    $kindFilter      = "mods"
    $categoryFilter  = ""
    $tagFilter       = ""
    $sortFilter      = "Best match"
    $everythingFlag  = ""
    $searchQuery     = ""
    $needFetch       = $true

    $resHeaders = [System.Collections.Generic.List[string]]::new()
    $resSlugs   = [System.Collections.Generic.List[string]]::new()
    $resMeta    = [System.Collections.Generic.List[string]]::new()
    $resSources = [System.Collections.Generic.List[string]]::new()

    while ($true) {
        Clear-Screen
        Write-Host "${script:BOLD}==================================================================${script:NC}"
        Write-Host "${script:BOLD}  Horizon Mod Browser${script:NC}"
        Write-Host "${script:BOLD}==================================================================${script:NC}"
        Write-Host "${script:BOLD}Active Filters:${script:NC}"
        Write-Host "  Kind:     ${script:CYAN}$kindFilter${script:NC}"

        $catDisplay = "None"
        if ($categoryFilter) { $catDisplay = $categoryFilter }
        $tagDisplay = "None"
        if ($tagFilter) { $tagDisplay = $tagFilter }
        $searchDisplay = "None"
        if ($searchQuery) { $searchDisplay = $searchQuery }
        $allDisplay = "No"
        if ($everythingFlag) { $allDisplay = "Yes" }

        Write-Host "  Category: ${script:CYAN}$catDisplay${script:NC}"
        Write-Host "  Tag:      ${script:CYAN}$tagDisplay${script:NC}"
        Write-Host "  Search:   ${script:CYAN}$searchDisplay${script:NC}"
        Write-Host "  Sort:     ${script:CYAN}$sortFilter${script:NC}"
        Write-Host "  Show All: ${script:CYAN}$allDisplay${script:NC}"
        Write-Host "------------------------------------------------------------------"
        Write-Host "${script:BOLD}Commands:${script:NC}"
        Write-Host "  [Enter]          - Refresh / Load registry"
        Write-Host "  search <term>    - Search for mods by name/keyword ${script:YELLOW}(Max 20 results, use specific words to narrow down)${script:NC}"
        Write-Host "  kind <type>      - Filter by mods, modpack, resourcepack, shaderpack"
        Write-Host "  cat <category>   - Filter by category (e.g., Adventure, Tech)"
        Write-Host "  tag <tag>        - Filter by tag (e.g., #port, #horizon)"
        Write-Host "  sort <method>    - Sort by Best match, Downloads, Newest, Updated"
        Write-Host "  all              - Toggle show all versions (--everything)"
        Write-Host "  install <id>     - Install a mod to an instance (ID, number, or slug)"
        Write-Host "  clear            - Clear all filters"
        Write-Host "  ${script:YELLOW}Exit${script:NC}             - Return to Main Menu"
        Write-Host "------------------------------------------------------------------"

        if ($needFetch) {
            $resHeaders.Clear(); $resSlugs.Clear(); $resMeta.Clear(); $resSources.Clear()
            $needFetch = $false

            $cliKind = switch ($kindFilter) {
                'mods'         { 'mod' }
                'shaderpack'   { 'shader' }
                'resourcepack' { 'resource' }
                'modpack'      { 'modpack' }
                default        { $kindFilter }
            }

            Write-Host "${script:CYAN}Loading from Horizon registry...${script:NC}"
            $hzArgs = @("mods", "search", $searchQuery)
            if ($cliKind)         { $hzArgs += @("--kind", $cliKind) }
            if ($categoryFilter)  { $hzArgs += $categoryFilter }
            if ($tagFilter)       { $hzArgs += $tagFilter }
            if ($everythingFlag)  { $hzArgs += $everythingFlag }
            $hzArgs += @("--source", "horizon")
            $rawHz = Invoke-HzSilent @hzArgs

            $beforeHz = $resHeaders.Count
            Add-ParsedModResults -Raw $rawHz -Source "horizon" -Headers $resHeaders -Slugs $resSlugs -Metas $resMeta -Sources $resSources
            $hzCount = $resHeaders.Count - $beforeHz

            $mrCount = 0
            if ($kindFilter -eq 'resourcepack') {
                Write-Host "${script:CYAN}Loading from Modrinth...${script:NC}"
                $mrArgs = @("mods", "search", $searchQuery)
                if ($cliKind)         { $mrArgs += @("--kind", $cliKind) }
                if ($categoryFilter)  { $mrArgs += $categoryFilter }
                if ($tagFilter)       { $mrArgs += $tagFilter }
                if ($everythingFlag)  { $mrArgs += $everythingFlag }
                $mrArgs += @("--source", "modrinth")
                $rawMr = Invoke-HzSilent @mrArgs

                $beforeMr = $resHeaders.Count
                Add-ParsedModResults -Raw $rawMr -Source "modrinth" -Headers $resHeaders -Slugs $resSlugs -Metas $resMeta -Sources $resSources
                $mrCount = $resHeaders.Count - $beforeMr
            }
        }

        $total = $resHeaders.Count

        Write-Host "${script:BOLD}=== Results ===${script:NC}"
        if ($kindFilter -eq 'resourcepack') {
            Write-Host "${script:DIM}  Horizon: $hzCount  |  Modrinth: $mrCount${script:NC}"
        }

        if ($total -eq 0) {
            Write-Host "No mods found."
        } else {
            $outputStr = ""
            for ($i = 0; $i -lt $total; $i++) {
                $num = $i + 1
                $srcTag = switch ($resSources[$i]) {
                    'horizon'  { "${script:DIM}[HZN]${script:NC} " }
                    'modrinth' { "${script:DIM}[MR ]${script:NC} " }
                    default    { "" }
                }
                $outputStr += "${script:BOLD}${script:YELLOW}[$num]${script:NC} $srcTag$($resHeaders[$i])`n"
                if ($resMeta[$i]) { $outputStr += "$($resMeta[$i])`n" }
            }
            Write-Host $outputStr
            Write-Host "${script:DIM}-- End of results ($total total) --${script:NC}"
        }

        Write-Host "${script:BOLD}[End]${script:NC}"
        Write-Host "------------------------------------------------------------------"
        Write-Host "${script:BOLD}${script:CYAN}mod-browser> ${script:NC}" -NoNewline
        $cmd = Read-Host
        if ([string]::IsNullOrEmpty($cmd)) { $needFetch = $true; continue }

        if ($cmd -match '^search\s+(.*)') {
            $searchQuery = $Matches[1]; $needFetch = $true
        }
        elseif ($cmd -match '^kind\s+(.*)') {
            $k = $Matches[1]
            if ($k -in 'mods','modpack','resourcepack','shaderpack') { $kindFilter = $k; $needFetch = $true }
            else { Write-Host "Invalid kind. Use: mods, modpack, resourcepack, shaderpack"; Start-Sleep -Seconds 2 }
        }
        elseif ($cmd -match '^cat\s+(.*)')   { $categoryFilter = $Matches[1]; $needFetch = $true }
        elseif ($cmd -match '^tag\s+(.*)')   { $tagFilter = $Matches[1]; $needFetch = $true }
        elseif ($cmd -match '^sort\s+(.*)')  { $sortFilter = $Matches[1] }
        elseif ($cmd -eq 'all')              { $everythingFlag = if ($everythingFlag) { "" } else { "--everything" }; $needFetch = $true }
        elseif ($cmd -eq 'clear') {
            $kindFilter = "mods"; $categoryFilter = ""; $tagFilter = ""; $everythingFlag = ""; $sortFilter = "Best match"; $searchQuery = ""; $needFetch = $true
        }
        elseif ($cmd -match '^install\s+(.*)') {
            $modInput = $Matches[1]
            if ([string]::IsNullOrEmpty($modInput)) {
                Write-Host "${script:BOLD}${script:CYAN}Enter mod ID, number, or slug to install: ${script:NC}" -NoNewline
                $modInput = Read-Host
                if (-not $modInput) { continue }
            }

            $targetSlug   = $modInput
            $targetSource = "horizon"

            if ($modInput -match '^\d+$') {
                $idx = [int]$modInput - 1
                if ($idx -ge 0 -and $idx -lt $total) {
                    $targetSlug   = $resSlugs[$idx]
                    $targetSource = $resSources[$idx]
                    Write-Host "Selected: $($resHeaders[$idx]) ($targetSlug) from $targetSource"
                } else {
                    Write-Host "${script:RED}Invalid number '$modInput'. Not in current list.${script:NC}"
                    Start-Sleep -Seconds 2
                    continue
                }
            }

            Write-Host "${script:CYAN}Fetching available Horizon instances...${script:NC}"
            $instancesRaw = Invoke-HzSilent instance list
            if ([string]::IsNullOrEmpty($instancesRaw)) { $instancesRaw = Invoke-HzSilent instance }

            $validInsts = @()
            $instNames  = @()
            $currentLine = ""

            foreach ($line in ($instancesRaw -split "`n")) {
                if ([string]::IsNullOrWhiteSpace($line)) { continue }
                if ($line -match '^\s+(/|[A-Za-z]:[\\/])') {
                    if ($currentLine -and $currentLine -notmatch '\[Java\]' -and $currentLine -notmatch 'Java Edition') {
                        $p = $line.TrimStart()
                        $validInsts += (Split-Path -Leaf $p)
                        $instNames  += $currentLine.TrimStart()
                    }
                    $currentLine = ""
                    continue
                }
                $currentLine = $line
            }

            if ($validInsts.Count -eq 0) {
                Write-Host "${script:RED}No compatible Horizon instances found.${script:NC}"
                Read-Host "Press Enter to continue..." | Out-Null
                continue
            }

            Clear-Screen
            Write-Host "${script:BOLD}Select an instance to install '$targetSlug' into:${script:NC}"
            for ($i = 0; $i -lt $instNames.Count; $i++) {
                Write-Host "  $($i+1)) $($instNames[$i])"
            }
            Write-Host "  ${script:RED}Exit)${script:NC} Cancel"
            Write-Host "${script:BOLD}${script:CYAN}select instance> ${script:NC}" -NoNewline
            $selIdx = Read-Host

            if ($selIdx -match '^\d+$' -and [int]$selIdx -ge 1 -and [int]$selIdx -le $validInsts.Count) {
                $targetInst = $validInsts[[int]$selIdx - 1]
                Write-Host "${script:CYAN}Installing $targetSlug (from $targetSource) into $targetInst...${script:NC}"
                Invoke-Hz mods install --source $targetSource --instance $targetInst $targetSlug

                if ($targetSource -eq 'horizon') {
                    Write-Host ""
                    Write-Host "${script:YELLOW}Would you like to build native mods for this instance? [y/N]${script:NC}"
                    $buildChoice = Read-Host
                    if ($buildChoice -match '^[Yy]$') {
                        Clear-Screen
                        Write-Host "${script:BOLD}Build Options for ${targetInst}:${script:NC}"
                        Write-Host "  ${script:CYAN}1)${script:NC} Build on current installed version"
                        Write-Host "  ${script:CYAN}2)${script:NC} Build on a specific installed version"
                        Write-Host "  ${script:CYAN}3)${script:NC} Update to newest installed version and build"
                        Write-Host "  ${script:RED}Exit)${script:NC} Cancel"
                        Write-Host "${script:BOLD}${script:CYAN}choice> ${script:NC}" -NoNewline
                        $bOpt = Read-Host

                        $bArgs = @("native-build", "--instance", $targetInst, "--trust-native-code")
                        if ($bOpt -eq '2') {
                            Write-Host "`n${script:CYAN}Installed base versions:${script:NC}"
                            try {
                                $parsed = (Invoke-HzSilent versions --installed --json) | ConvertFrom-Json
                                @($parsed.installed) | Where-Object { $_ -notlike 'native-*' } | ForEach-Object -Begin { $n = 1 } -Process { Write-Host "  $n) $_"; $n++ }
                            } catch { }
                            Write-Host "${script:BOLD}${script:CYAN}Enter base version tag: ${script:NC}" -NoNewline
                            $baseTag = Read-Host
                            if ($baseTag) { $bArgs += @("--version", $baseTag) }
                        } elseif ($bOpt -eq '3') {
                            $bArgs += "--update"
                        }

                        Write-Host "${script:CYAN}Building native mods...${script:NC}"
                        $buildOut = Invoke-HzSilent @bArgs
                        Write-Host $buildOut

                        if ($buildOut -match '(native-[A-Za-z0-9-]+)') {
                            $newTag = $Matches[1]
                            Write-Host "${script:CYAN}Setting instance '$targetInst' to use the new build '$newTag'...${script:NC}"
                            Invoke-Hz instance version $targetInst $newTag
                            Write-Host "${script:GREEN}Successfully built and selected native version '$newTag'.${script:NC}"
                        } else {
                            Write-Host "${script:YELLOW}Build finished. (Launcher should have auto-selected the new version)${script:NC}"
                        }
                    }
                }

                Write-Host "----------------------------------------------------------"
                Read-Host "Press Enter to continue..." | Out-Null
            } else {
                Write-Host "Cancelled."
                Start-Sleep -Seconds 1
            }
        }
        elseif ($cmd -in 'Exit','exit','0') { return }
        else { Write-Host "Unknown command."; Start-Sleep -Seconds 1 }
    }
}

# ─────────────────────────────────────────────────────────────
# Main Menu
# ─────────────────────────────────────────────────────────────
function Page-MainMenu {
    while ($true) {
        Clear-Screen
        Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"
        if ($script:CLI_VERSION) {
            Write-Host "${script:BOLD}${script:PURPLE}  Horizon Launcher Cli ($($script:CLI_VERSION)) -- Main Menu${script:NC}"
        } else {
            Write-Host "${script:BOLD}${script:PURPLE}  Horizon Launcher Cli -- Main Menu${script:NC}"
        }
        if ($script:LAUNCHER_VERSION) {
            Write-Host "${script:DIM}  Launcher: $($script:LAUNCHER_VERSION)${script:NC}"
        }
        Write-LauncherContext -Compact
        Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"
        Write-Host "${script:BOLD}Tabs:${script:NC}"
        Write-Host "  ${script:CYAN}1) Instances${script:NC}"
        Write-Host "  ${script:CYAN}2) Mods${script:NC}"
        Write-Host "  ${script:CYAN}3) Servers${script:NC}"
        Write-Host "  ${script:CYAN}4) Skins${script:NC}"
        Write-Host "  ${script:CYAN}5) Versions${script:NC}"
        Write-Host "  ${script:CYAN}where${script:NC} - Show launcher context (exe/cwd/log)"
        Write-Host "  ${script:YELLOW}Exit${script:NC} - Log out"
        Write-Host "------------------------------------------------------------------"
        Write-Host "${script:BOLD}${script:CYAN}tab> ${script:NC}" -NoNewline
        $tab = Read-Host
        if ([string]::IsNullOrEmpty($tab)) { continue }

        switch -regex ($tab) {
            '^(1|instances|Instances)$'  { Page-Instances }
            '^(2|mods|Mods)$'            { Page-ModBrowser }
            '^(3|servers|Servers)$'      { Page-Servers }
            '^(4|skins|Skins)$' {
                Clear-Screen
                Write-Host "${script:BOLD}${script:CYAN}-- Skins --${script:NC}"
                Write-Host "${script:YELLOW}Skins are not yet supported via the CLI. Please use the GUI.${script:NC}"
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^(5|versions|Versions)$'    { Page-Versions }
            '^(where|ctx|context)$' {
                Clear-Screen
                Write-LauncherContext
                Write-Host ""
                Read-Host "Press Enter to return..." | Out-Null
            }
            { $_ -in 'Exit','exit','0' } { return }
            default { Write-Host "Invalid tab."; Start-Sleep -Seconds 1 }
        }
    }
}

# ─────────────────────────────────────────────────────────────
# Account detection (JSON-based)
# ─────────────────────────────────────────────────────────────

# Returns an array of account objects. Empty array => not signed in.
function Get-AccountList {
    # Preferred: account list --json (Invoke-HzSilent guarantees capture)
    $raw = Invoke-HzSilent account list --json
    if (-not [string]::IsNullOrWhiteSpace($raw)) {
        $i = $raw.IndexOfAny([char[]]'{[')
        if ($i -ge 0) {
            try {
                $parsed = $raw.Substring($i) | ConvertFrom-Json -ErrorAction Stop
                if ($null -eq $parsed) { return @() }
                if ($parsed -is [System.Array]) { return @($parsed) }
                if ($parsed.PSObject.Properties.Name -contains 'accounts') {
                    return @($parsed.accounts)
                }
                return @($parsed)
            } catch { }
        }
    }

    # Fallback: plain-text output for older launcher builds
    $plain = Invoke-HzSilent account list
    if ([string]::IsNullOrWhiteSpace($plain)) { return @() }
    if ($plain -match '(?i)not\s+signed\s+in' -or $plain -match '(?i)no\s+accounts') { return @() }
    if ($plain -match '(?i)Signed in as\s+(.+)$') {
        return @([pscustomobject]@{ username = $Matches[1].Trim() })
    }
    if ($plain -match '(?i)\bReady\b') {
        return @([pscustomobject]@{ username = "(signed in)" })
    }
    return @()
}

function Format-AccountLine {
    param($Acct)
    $name = $Acct.username
    if (-not $name) { $name = $Acct.name }
    if (-not $name) { $name = $Acct.email }
    if (-not $name) { $name = "(unknown)" }
    $isActive = $false
    if ($Acct.PSObject.Properties.Name -contains 'active') {
        $isActive = ($Acct.active -eq $true) -or ("$($Acct.active)".ToLower() -eq 'true')
    }
    if ($isActive) { return "$name ${script:GREEN}(active)${script:NC}" }
    return $name
}

function Test-TcpPort {
    param([string]$HostName, [int]$Port, [int]$TimeoutMs = 3000)
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $task = $client.ConnectAsync($HostName, $Port)
        if (-not $task.Wait($TimeoutMs)) { return $false }
        return $client.Connected
    } catch { return $false }
    finally { $client.Dispose() }
}

function Show-SignInFailureHelp {
    Write-Host "${script:RED}Sign-in did not complete.${script:NC}"
    $out = $script:LAST_HZ_OUTPUT
    if ($out -match '(?i)could not reach|could not connect|connection refused|connection timed out|network is unreachable|name resolution|dns|proxy|timed out') {
        Write-Host "${script:YELLOW}The launcher could not reach Microsoft/Mojang services.${script:NC}"
        Write-Host "${script:YELLOW}This machine may have no internet access, broken DNS,${script:NC}"
        Write-Host "${script:YELLOW}or a firewall/proxy blocking the request.${script:NC}"
        Write-Host ""
        Write-Host "${script:CYAN}Run a connectivity test now? [y/N]${script:NC} " -NoNewline
        $ans = Read-Host
        if ($ans -match '^[Yy]$') {
            $targets = @(
                @{ Host = "login.microsoftonline.com"; Port = 443 },
                @{ Host = "api.minecraftservices.com";  Port = 443 },
                @{ Host = "api.mojang.com";             Port = 443 }
            )
            $allOk = $true
            foreach ($t in $targets) {
                if (Test-TcpPort -HostName $t.Host -Port $t.Port) {
                    Write-Host "  ${script:GREEN}OK${script:NC}  $($t.Host):$($t.Port)"
                } else {
                    Write-Host "  ${script:RED}FAIL${script:NC} $($t.Host):$($t.Port)"
                    $allOk = $false
                }
            }
            if ($allOk) {
                Write-Host "${script:YELLOW}Network OK but sign-in failed — check system clock / AV / firewall.${script:NC}"
            } else {
                Write-Host "${script:YELLOW}Fix DNS/network/proxy for the FAILing hosts, then retry.${script:NC}"
            }
        }
    } elseif ($out) {
        Write-Host "${script:DIM}Last launcher output:${script:NC}"
        Write-Host $out
    }
}

# ─────────────────────────────────────────────────────────────
# Login Page
# ─────────────────────────────────────────────────────────────
function Page-Login {
    while ($true) {
        Clear-Screen
        Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"
        Write-Host "${script:BOLD}${script:PURPLE}  Horizon Launcher - Account${script:NC}"
        Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"

        $accountList = @(Get-AccountList)
        $hasAccount  = $accountList.Count -gt 0

        if ($hasAccount) {
            Write-Host "${script:BOLD}Signed-in account(s):${script:NC}"
            foreach ($acct in $accountList) {
                Write-Host "  ${script:GREEN}$(Format-AccountLine $acct)${script:NC}"
            }
            Write-Host ""
            Write-Host "${script:GREEN}You are signed in.${script:NC}"
            Write-Host "${script:DIM}(Note: 'switch' forces a new Microsoft login prompt. Use only if your token expired or you want another account.)${script:NC}"
            Write-Host ""
            Write-Host "${script:BOLD}Options:${script:NC}"
            Write-Host "  ${script:CYAN}[Enter]${script:NC}  - Continue to Main Menu"
            Write-Host "  ${script:CYAN}switch${script:NC}   - Force a new login / add another account"
            Write-Host "  ${script:CYAN}list${script:NC}     - Refresh account list"
            Write-Host "  ${script:CYAN}where${script:NC}    - Show launcher context (exe/cwd/log)"
            Write-Host "  ${script:YELLOW}Exit${script:NC}     - Quit program"
            Write-Host "${script:BOLD}${script:CYAN}> ${script:NC}" -NoNewline
            $ans = Read-Host

            if ([string]::IsNullOrEmpty($ans)) { return }
            elseif ($ans -eq 'switch') {
                Clear-Screen
                Write-Host "${script:CYAN}Starting sign-in process... Complete the login in your browser.${script:NC}"
                Invoke-Hz account sign-in | Out-Null
                Write-Host ""
                if ($script:LAST_HZ_OUTPUT -match 'Signed in as') {
                    Write-Host "${script:GREEN}Sign-in successful.${script:NC}"
                    Start-Sleep -Milliseconds 800
                } else {
                    Show-SignInFailureHelp
                    Read-Host "Press Enter after you have finished logging in..." | Out-Null
                }
                return
            }
            elseif ($ans -eq 'list') { continue }
            elseif ($ans -eq 'where' -or $ans -eq 'ctx') {
                Clear-Screen
                Write-LauncherContext
                Write-Host ""
                Read-Host "Press Enter to return..." | Out-Null
            }
            elseif ($ans -in 'Exit','exit','0') { Clear-Screen; exit 0 }
        } else {
            Write-Host "${script:YELLOW}No account is signed in for this user on this machine.${script:NC}"
            Write-Host "${script:CYAN}Starting sign-in process... Complete the login in your browser.${script:NC}"
            Invoke-Hz account sign-in | Out-Null
            Write-Host ""

            if ($script:LAST_HZ_OUTPUT -match 'Signed in as') {
                Write-Host "${script:GREEN}Sign-in successful.${script:NC}"
                Start-Sleep -Milliseconds 800
                return
            }

            # Re-check the account list — more reliable than parsing stdout.
            $after = @(Get-AccountList)
            if ($after.Count -gt 0) {
                Write-Host "${script:GREEN}Sign-in successful.${script:NC}"
                Start-Sleep -Milliseconds 800
                return
            }

            Show-SignInFailureHelp
            $ans = Read-Host "Press Enter to retry, 'list' to refresh, 'where' for context, or 'Exit' to quit"
            if ($ans -in 'Exit','exit','0') { Clear-Screen; exit 0 }
            if ($ans -eq 'where' -or $ans -eq 'ctx') {
                Clear-Screen
                Write-LauncherContext
                Write-Host ""
                Read-Host "Press Enter to return..." | Out-Null
            }
        }
    }
}

# ─────────────────────────────────────────────────────────────
# Main Flow
# ─────────────────────────────────────────────────────────────
function Main {
    if (-not (Test-Dependencies)) { exit 1 }
    Find-Launcher
    if (-not $script:HORIZON_DIR) {
        Write-Host "Cannot find $($script:PROGRAM_NAME)"
        exit 1
    }

    Get-LauncherVersion | Out-Null

    # Print launcher context once at startup so the user sees exactly
    # which exe / folder everything will execute from.
    Clear-Screen
    Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"
    Write-Host "${script:BOLD}${script:PURPLE}  Horizon CLI${script:NC}"
    Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"
    Write-LauncherContext
    Write-Host "${script:DIM}  (type 'where' from any prompt to see this again)${script:NC}"
    Write-Host ""
    Start-Sleep -Milliseconds 1200

    $forceTui = $env:HORIZON_FORCE_TUI_UPDATE -eq "true"
    Test-TuiUpdate -Force:$forceTui | Out-Null
    Update-HorizonLauncher

    while ($true) {
        Page-Login
        Page-MainMenu
    }
}

Main