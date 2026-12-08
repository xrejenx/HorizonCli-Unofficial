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
$script:SOURCE_FILE       = if ($PSScriptRoot) { Join-Path $PSScriptRoot ".source.txt" } else { Join-Path (Get-Location) ".source.txt" }

$script:CLI_VERSION       = if (Test-Path -LiteralPath $script:VERSION_FILE) { (Get-Content -LiteralPath $script:VERSION_FILE -Raw).Trim() } else { "" }
$script:LAUNCHER_VERSION  = ""

$script:CLI_REPO          = "xrejenx/HorizonCli-Unofficial"
$script:TUI_SOURCE        = "https://github.com/xrejenx/HorizonCli-Unofficial"
$script:LAUNCHER_SOURCE   = "https://gitlab.com/horizon-rust/horizon"
$script:LAUNCHER_MIRROR   = "https://dl.playhorizon.dev"
$script:HORIZON_DL_URL    = "https://playhorizon.dev/download"

# Load .source.txt if it exists
if (Test-Path -LiteralPath $script:SOURCE_FILE) {
    $srcContent = Get-Content -LiteralPath $script:SOURCE_FILE -Raw
    if ($srcContent -match 'TUI_SOURCE\s*=\s*"([^"]+)"') { $script:TUI_SOURCE = $Matches[1] }
    if ($srcContent -match 'CLI_REPO\s*=\s*"([^"]+)"')   { $script:CLI_REPO = $Matches[1] }
    if ($srcContent -match 'LAUNCHER_SOURCE\s*=\s*"([^"]+)"') { $script:LAUNCHER_SOURCE = $Matches[1] }
    if ($srcContent -match 'LAUNCHER_MIRROR\s*=\s*"([^"]+)"') { $script:LAUNCHER_MIRROR = $Matches[1] }
    
    # Derive repo from github URL if CLI_REPO isn't explicitly set
    if ($script:TUI_SOURCE -match 'github\.com/([^/]+/[^/]+)') {
        $script:CLI_REPO = $Matches[1] -replace '\.git$', ''
    }
}

# ─────────────────────────────────────────────────────────────
# Colors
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

function Clear-Screen {
    try { [Console]::Write("$esc[3J$esc[H$esc[2J") }
    catch { [Console]::Clear() }
}

function Test-Dependencies { return $true }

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

function Test-SameFile {
    param([string]$Path1, [string]$Path2)
    if (-not (Test-Path -LiteralPath $Path1 -PathType Leaf)) { return $false }
    if (-not (Test-Path -LiteralPath $Path2 -PathType Leaf)) { return $false }
    try {
        $h1 = (Get-FileHash -LiteralPath $Path1 -Algorithm SHA256).Hash
        $h2 = (Get-FileHash -LiteralPath $Path2 -Algorithm SHA256).Hash
        return ($h1 -eq $h2)
    } catch { return $false }
}

# ─────────────────────────────────────────────────────────────
# Logging helpers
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
    $hdr = "`n------------------------"
    $hdr += "`n[$ts] $($script:PROGRAM_NAME) $cmd"
    Add-Content -LiteralPath $script:HORIZON_LOG -Value $hdr -Encoding UTF8
}

function Write-HzLogFooter {
    param([int]$ExitCode, [string]$StdOut, [string]$StdErr)
    if (-not [string]::IsNullOrEmpty($StdOut)) { Add-Content -LiteralPath $script:HORIZON_LOG -Value $StdOut -Encoding UTF8 }
    if (-not [string]::IsNullOrEmpty($StdErr)) { Add-Content -LiteralPath $script:HORIZON_LOG -Value $StdErr -Encoding UTF8 }
    if ($ExitCode -ne 0) { Add-Content -LiteralPath $script:HORIZON_LOG -Value "ERROR: Exit code $ExitCode" -Encoding UTF8 }
}

# ─────────────────────────────────────────────────────────────
# Execution Functions
# ─────────────────────────────────────────────────────────────
function Invoke-Hz {
    param([Parameter(ValueFromRemainingArguments=$true)][string[]]$HzArgs)
    if ($null -eq $HzArgs) { $HzArgs = @() }

    Write-HzLogHeader $HzArgs
    $script:LAST_HZ_OUTPUT = ""
    Push-Location $script:HORIZON_DIR
    try {
        $captured = New-Object System.Collections.ArrayList
        & $script:HORIZON_EXE @HzArgs 2>&1 | ForEach-Object {
            $line = "$_"
            Write-Host $line
            [void]$captured.Add($line)
            if ($line -match 'https://\S+') {
                $url = $Matches[0] -replace '[\.,]$', ''
                try { Start-Process $url } catch { }
            }
        }
        $exit = $LASTEXITCODE
        $script:LAST_HZ_OUTPUT = ($captured -join "`n")
        Write-HzLogFooter $exit $script:LAST_HZ_OUTPUT ""
        return $exit
    } finally {
        Pop-Location
    }
}

function Invoke-HzInteractive {
    param([Parameter(ValueFromRemainingArguments=$true)][string[]]$HzArgs)
    if ($null -eq $HzArgs) { $HzArgs = @() }

    Write-HzLogHeader $HzArgs
    $script:LAST_HZ_OUTPUT = ""
    Push-Location $script:HORIZON_DIR
    try {
        $tmpOut = Join-Path $env:TEMP "hz_out_$(Get-Random).txt"
        & $script:HORIZON_EXE @HzArgs 2>&1 | Tee-Object -FilePath $tmpOut
        $exit = $LASTEXITCODE
        $out = if (Test-Path $tmpOut) { Get-Content $tmpOut -Raw } else { "" }
        Remove-Item $tmpOut -Force -ErrorAction SilentlyContinue
        $script:LAST_HZ_OUTPUT = $out
        Write-HzLogFooter $exit $out ""
        return $exit
    } finally {
        Pop-Location
    }
}

function Invoke-HzSilent {
    param([Parameter(ValueFromRemainingArguments=$true)][string[]]$HzArgs)
    if ($null -eq $HzArgs) { $HzArgs = @() }

    Write-HzLogHeader $HzArgs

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
            Write-HzLogFooter $exit $outStr ""
        } else {
            Write-HzLogFooter $exit "(no output)" ""
        }
        return $outStr
    } catch {
        Write-HzLogFooter 1 "" "SPAWN ERROR: $_"
        return ""
    }
}

# ─────────────────────────────────────────────────────────────
# TUI Version Manager
# ─────────────────────────────────────────────────────────────
function Install-TuiVersion {
    param([string]$Version)
    
    if ([string]::IsNullOrEmpty($Version)) {
        Write-Host "${script:RED}No TUI version specified.${script:NC}"
        return $false
    }
    
    Write-Host "${script:CYAN}Installing Horizon TUI v$Version...${script:NC}"
    $tmpdir = Join-Path $env:TEMP "horizon-tui-update-$(Get-Random)"
    New-Item -ItemType Directory -Path $tmpdir -Force | Out-Null

    $success = $false
    $urls = @()

    # 1. Try API for exact asset URL
    foreach ($tag in @($Version, "v$Version")) {
        $apiUrl = "https://api.github.com/repos/$($script:CLI_REPO)/releases/tags/$tag"
        try {
            $r = Invoke-WebRequest -Uri $apiUrl -UseBasicParsing -Headers @{"User-Agent"="horizon-cli"} -ErrorAction Stop
            $json = $r.Content | ConvertFrom-Json
            $zipAsset = $json.assets | Where-Object { $_.name -like '*.zip' } | Select-Object -First 1
            if ($zipAsset) { $urls += $zipAsset.browser_download_url }
            if ($json.zipball_url) { $urls += $json.zipball_url }
            if ($json.tarball_url) { $urls += $json.tarball_url }
        } catch { }
    }

    # 2. Static fallbacks
    $urls += @(
        "https://github.com/$($script:CLI_REPO)/releases/download/$Version/Horizon-tui-$Version.zip",
        "https://github.com/$($script:CLI_REPO)/releases/download/v$Version/Horizon-tui-$Version.zip",
        "https://github.com/$($script:CLI_REPO)/archive/refs/tags/$Version.zip",
        "https://github.com/$($script:CLI_REPO)/archive/refs/tags/v$Version.zip",
        "https://raw.githubusercontent.com/$($script:CLI_REPO)/$Version/horizon-cli.ps1",
        "https://raw.githubusercontent.com/$($script:CLI_REPO)/v$Version/horizon-cli.ps1",
        "https://raw.githubusercontent.com/$($script:CLI_REPO)/$Version/linux/horizon-cli.sh",
        "https://raw.githubusercontent.com/$($script:CLI_REPO)/v$Version/linux/horizon-cli.sh"
    )

    foreach ($url in $urls) {
        Write-Host "${script:CYAN}Trying: $url${script:NC}"
        $ext = [System.IO.Path]::GetExtension($url)
        if ([string]::IsNullOrEmpty($ext)) { $ext = ".tmp" }
        $archive = Join-Path $tmpdir "horizon-tui$ext"

        try {
            Invoke-WebRequest -Uri $url -OutFile $archive -UseBasicParsing -Headers @{"User-Agent"="horizon-cli"} -ErrorAction Stop
            if ((Get-Content -LiteralPath $archive -TotalCount 1) -match '<html') { continue }

            if ($ext -eq ".zip") {
                Expand-Archive -LiteralPath $archive -DestinationPath $tmpdir -Force
                $success = $true
            } elseif ($ext -eq ".tmp" -or $ext -eq ".ps1" -or $ext -eq ".sh") {
                $dest = Join-Path $tmpdir "horizon-cli.ps1"
                Copy-Item $archive $dest -Force
                $success = $true
            }
        } catch { }
        if ($success) { break }
    }

    if (-not $success) {
        Write-Host "${script:RED}TUI download failed across all mirrors.${script:NC}"
        Remove-Item $tmpdir -Recurse -Force -ErrorAction SilentlyContinue
        return $false
    }

    # Check for setup script
    $setupScript = Get-ChildItem -Path $tmpdir -Recurse -Include "setup.ps1","setup.bat","setup.sh","setup" -File -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($setupScript) {
        Write-Host "${script:CYAN}Found $($setupScript.Name) in update archive. Running it to apply changes...${script:NC}"
        $wd = $setupScript.DirectoryName
        Push-Location $wd
        try {
            if ($setupScript.Extension -eq ".ps1") { & $setupScript.FullName }
            elseif ($setupScript.Extension -eq ".bat") { & cmd.exe /c $setupScript.FullName }
            else { & bash $setupScript.FullName } # e.g., git bash
            $setupRc = $LASTEXITCODE
        } catch {
            $setupRc = 1
        }
        Pop-Location

        if ($setupRc -eq 0 -or $null -eq $setupRc) {
            Write-Host "${script:GREEN}Setup script finished successfully.${script:NC}"
            Set-Content -LiteralPath $script:VERSION_FILE -Value $Version -Encoding UTF8
            $script:CLI_VERSION = $Version
            Remove-Item $tmpdir -Recurse -Force -ErrorAction SilentlyContinue
            return $true
        } else {
            Write-Host "${script:YELLOW}Setup script failed (Exit $setupRc). Falling back to direct copy.${script:NC}"
        }
    }

    # Fallback: direct copy
    Write-Host "${script:CYAN}Updating horizon-cli script directly...${script:NC}"
    $newBin = Get-ChildItem -Path $tmpdir -Filter "horizon-cli*" -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $newBin) {
        Write-Host "${script:RED}horizon-cli script not found in archive.${script:NC}"
        Remove-Item $tmpdir -Recurse -Force -ErrorAction SilentlyContinue
        return $false
    }

    Copy-Item -LiteralPath $newBin.FullName -Destination $PSCommandPath -Force
    Set-Content -LiteralPath $script:VERSION_FILE -Value $Version -Encoding UTF8
    $script:CLI_VERSION = $Version
    Write-Host "${script:GREEN}TUI updated to $Version (takes effect on next launch).${script:NC}"
    Remove-Item $tmpdir -Recurse -Force -ErrorAction SilentlyContinue
    return $true
}

function Test-TuiUpdate {
    param([switch]$Force)
    
    $remote = Get-RemoteTuiVersion
    if (-not $remote) {
        Write-Host "${script:YELLOW}No releases/tags found. Skipping TUI update.${script:NC}"
        return $false
    }

    $cmp = Compare-Versions -Current $script:CLI_VERSION -Remote $remote
    if (-not $Force -and $cmp -ge 0) { return $false }

    Install-TuiVersion -Version $remote
}

# ─────────────────────────────────────────────────────────────
# Horizon launcher auto-update
# ─────────────────────────────────────────────────────────────
function Update-HorizonLauncher {
    param([switch]$Force)
    
    if ($env:HORIZON_NO_LAUNCHER_UPDATE -eq "1") { return }

    $needsForce = $false
    if ($script:LAUNCHER_VERSION -match '([0-9]+\.[0-9]+\.[0-9]+)') {
        $num = $Matches[1]
        if ((Compare-Versions -Current $num -Remote "0.2.109") -lt 0) { $needsForce = $true }
    }

    if ($Force -or $needsForce) {
        Write-Host "${script:CYAN}Running 'horizon-launcher update'...${script:NC}"
        Write-Host "${script:DIM}  Note: The launcher may print 'Horizon: up to date.' for the game${script:NC}"
        Write-Host "${script:DIM}  before it starts downloading the new launcher binary.${script:NC}"
        
        Invoke-Hz update
        if ($LASTEXITCODE -eq 0) {
            Ok "Launcher update finished."
            Get-LauncherVersion | Out-Null
        }
        return
    }

    Write-Host "${script:CYAN}Checking for Horizon launcher/game update...${script:NC}"
    $checkJson = Invoke-HzSilent update --check --json
    if ([string]::IsNullOrWhiteSpace($checkJson)) {
        Warn "Could not query launcher update status."
        return
    }

    $currentVer = ""
    $remoteLauncher = ""
    $currentGame = ""
    $remoteGame = ""
    try {
        $obj = $checkJson | ConvertFrom-Json -ErrorAction Stop
        if ($obj.launcher_current) { $currentVer = "$($obj.launcher_current)" }
        if ($obj.launcher)  { $remoteLauncher = "$($obj.launcher)" }
        if ($obj.game_current) { $currentGame = "$($obj.game_current)" }
        if ($obj.game)  { $remoteGame = "$($obj.game)" }
    } catch { }

    if ($remoteLauncher -eq 'null') { $remoteLauncher = "" }
    if ($remoteGame -eq 'null') { $remoteGame = "" }

    if ([string]::IsNullOrEmpty($remoteLauncher) -and [string]::IsNullOrEmpty($remoteGame)) {
        Ok "Horizon launcher and game are up-to-date."
        return
    }

    $updates = @()
    if ($remoteLauncher) {
        $c = if ($currentVer) { $currentVer } else { "?" }
        $updates += "Launcher: $c -> $remoteLauncher"
    }
    if ($remoteGame) {
        $c = if ($currentGame) { $currentGame } else { "?" }
        $updates += "Game: $c -> $remoteGame"
    }

    Write-Host "${script:CYAN}Updates available:${script:NC}"
    foreach ($u in $updates) { Write-Host "  - $u" }

    Write-Host "${script:CYAN}Running 'horizon-launcher update'...${script:NC}"
    Write-Host "${script:DIM}  Note: The launcher may print 'Horizon: up to date.' for the game${script:NC}"
    Write-Host "${script:DIM}  before it starts downloading the new launcher binary.${script:NC}"
    
    Invoke-Hz update
    if ($LASTEXITCODE -eq 0) {
        Ok "Launcher update finished."
        Get-LauncherVersion | Out-Null
    } else {
        Warn "Launcher update exited with code $LASTEXITCODE."
    }
}

# ─────────────────────────────────────────────────────────────
# Update Manager Page
# ─────────────────────────────────────────────────────────────
function Page-CheckUpdate {
    $tuiVersions = @()
    $launcherCurrent = ""
    $launcherAvailable = ""
    $gameCurrent = ""
    $gameAvailable = ""
    $tuiLoaded = $false
    $launcherLoaded = $false

    while ($true) {
        if (-not $launcherLoaded) {
            Clear-Screen
            Write-Host "${script:CYAN}Querying launcher update status...${script:NC}"
            $checkJson = Invoke-HzSilent update --check --json
            if ($checkJson) {
                try {
                    $obj = $checkJson | ConvertFrom-Json -ErrorAction Stop
                    if ($obj.launcher_current) { $launcherCurrent = "$($obj.launcher_current)" }
                    if ($obj.launcher)  { $launcherAvailable = "$($obj.launcher)" }
                    if ($obj.game_current) { $gameCurrent = "$($obj.game_current)" }
                    if ($obj.game)  { $gameAvailable = "$($obj.game)" }
                } catch { }
            }
            if ($launcherAvailable -eq 'null') { $launcherAvailable = "" }
            if ($gameAvailable -eq 'null') { $gameAvailable = "" }
            if (-not $launcherCurrent) { $launcherCurrent = $script:LAUNCHER_VERSION }
            $launcherLoaded = $true
        }

        if (-not $tuiLoaded) {
            Clear-Screen
            Write-Host "${script:CYAN}Loading TUI releases from GitHub...${script:NC}"
            $tuiVersions = @()
            try {
                $r = Invoke-WebRequest -Uri "https://api.github.com/repos/$($script:CLI_REPO)/releases?per_page=30" -UseBasicParsing -Headers @{"User-Agent"="horizon-cli"} -ErrorAction Stop
                $json = $r.Content | ConvertFrom-Json
                $tuiVersions = @($json | ForEach-Object { $_.tag_name -replace '^v', '' } | Where-Object { $_ -match '^\d+\.\d+\.\d+' } | Select-Object -First 20)
            } catch { }
            $tuiLoaded = $true
        }

        Clear-Screen
        Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"
        Write-Host "${script:BOLD}${script:PURPLE}  Update Manager${script:NC}"
        Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"
        Write-Host ""

        Write-Host "${script:BOLD}${script:CYAN}-- Launcher & Game --${script:NC}"
        Write-Host "  ${script:DIM}Source: $($script:LAUNCHER_SOURCE)${script:NC}"
        Write-Host "  ${script:DIM}Mirror: $($script:LAUNCHER_MIRROR)${script:NC}"
        Write-Host "  Current: ${script:GREEN}$launcherCurrent${script:NC}"
        
        $l0Version = ""
        $l0Status = ""
        if ($launcherAvailable) {
            $l0Version = $launcherAvailable
            $l0Status = " ${script:YELLOW}(update available)${script:NC}"
        } elseif ($launcherCurrent) {
            $l0Version = $launcherCurrent
            $l0Status = " ${script:GREEN}(installed / up to date)${script:NC}"
        }
        
        if ($l0Version) {
            Write-Host "  ${script:BOLD}[L0]${script:NC} ${script:CYAN}$l0Version${script:NC}$l0Status"
        } else {
            Write-Host "  ${script:YELLOW}(could not query launcher version)${script:NC}"
        }

        $g0Version = ""
        $g0Status = ""
        if ($gameAvailable) {
            $g0Version = $gameAvailable
            $g0Status = " ${script:YELLOW}(update available)${script:NC}"
        } elseif ($gameCurrent) {
            $g0Version = $gameCurrent
            $g0Status = " ${script:GREEN}(installed / up to date)${script:NC}"
        }
        
        if ($g0Version) {
            Write-Host "  ${script:BOLD}[G0]${script:NC} ${script:CYAN}$g0Version${script:NC}$g0Status"
        }
        Write-Host ""

        Write-Host "${script:BOLD}${script:CYAN}-- TUI --${script:NC}"
        Write-Host "  ${script:DIM}Source: $($script:TUI_SOURCE)${script:NC}"
        Write-Host "  Current: ${script:GREEN}$($script:CLI_VERSION)${script:NC}"
        
        if ($tuiVersions.Count -eq 0) {
            Write-Host "  ${script:YELLOW}(could not load release list)${script:NC}"
        } else {
            for ($i = 0; $i -lt $tuiVersions.Count; $i++) {
                $tag = "[T$i]"
                $ver = $tuiVersions[$i]
                if ($ver -eq $script:CLI_VERSION) {
                    Write-Host "  ${script:BOLD}$tag${script:NC} ${script:CYAN}$ver${script:NC} ${script:GREEN}(installed)${script:NC}"
                } else {
                    Write-Host "  ${script:BOLD}$tag${script:NC} ${script:CYAN}$ver${script:NC}"
                }
            }
        }
        Write-Host ""

        Write-Host "------------------------------------------------------------------"
        Write-Host "${script:BOLD}Commands:${script:NC}"
        Write-Host "  ${script:CYAN}update tui <id|version>${script:NC}       - Install TUI (e.g., 'update tui t3')"
        Write-Host "  ${script:CYAN}update launcher <id|version>${script:NC}  - Update Horizon Launcher (e.g., 'update launcher l0')"
        Write-Host "  ${script:CYAN}check tui update${script:NC}              - Refresh TUI list"
        Write-Host "  ${script:CYAN}check launcher update${script:NC}         - Refresh launcher status"
        Write-Host "  ${script:YELLOW}Exit${script:NC}                          - Return to main menu"
        Write-Host "------------------------------------------------------------------"
        Write-Host "${script:BOLD}${script:CYAN}update> ${script:NC}" -NoNewline
        $cmd = Read-Host
        if ([string]::IsNullOrEmpty($cmd)) { continue }

        if ($cmd -in 'check tui update', 'check tui', 'check-update-tui') {
            $tuiLoaded = $false
        }
        elseif ($cmd -in 'check launcher update', 'check launcher', 'check-update-launcher') {
            $launcherLoaded = $false
        }
        elseif ($cmd -match '^update tui( (.*))?$') {
            $target = $Matches[2]
            if ([string]::IsNullOrEmpty($target)) {
                Write-Host "${script:YELLOW}Usage: update tui <id|version>${script:NC}"
                Start-Sleep -Seconds 2; continue
            }

            $resolved = ""
            if ($target -match '^[Tt](\d+)$') {
                $idx = [int]$Matches[1]
                if ($idx -ge 0 -and $idx -lt $tuiVersions.Count) { $resolved = $tuiVersions[$idx] }
            } else {
                if ($tuiVersions -contains $target) { $resolved = $target }
                elseif ($target -match '^\d+\.\d+\.\d+') { $resolved = $target }
            }

            if (-not $resolved) {
                Write-Host "${script:RED}Invalid TUI id/version: '$target'${script:NC}"
                Start-Sleep -Seconds 2; continue
            }

            Clear-Screen
            Install-TuiVersion -Version $resolved
            Write-Host ""
            Read-Host "Press Enter to return..." | Out-Null
            $tuiLoaded = $false
        }
        elseif ($cmd -match '^update launcher( (.*))?$') {
            $target = $Matches[2]
            if (-not $l0Version) {
                Write-Host "${script:RED}No launcher version available.${script:NC}"
                Start-Sleep -Seconds 2; continue
            }

            $resolved = ""
            if ([string]::IsNullOrEmpty($target)) { $resolved = $l0Version }
            elseif ($target -match '^[Ll]0?$') { $resolved = $l0Version }
            elseif ($target -eq $l0Version) { $resolved = $l0Version }
            elseif ($target -eq $launcherCurrent) {
                Write-Host "${script:GREEN}Launcher is already at '$launcherCurrent'.${script:NC}"
                Start-Sleep -Seconds 2; continue
            } else {
                Write-Host "${script:RED}Invalid launcher id/version.${script:NC}"
                Read-Host "Press Enter..." | Out-Null
                continue
            }

            if (-not $launcherAvailable -and -not $gameAvailable) {
                Write-Host "${script:GREEN}Launcher and game are already up to date.${script:NC}"
                Start-Sleep -Seconds 2; continue
            }

            Clear-Screen
            Update-HorizonLauncher -Force
            Write-Host ""
            Read-Host "Press Enter to return..." | Out-Null
            $launcherLoaded = $false
        }
        elseif ($cmd -in 'Exit', 'exit', '0') {
            return
        }
        else {
            Write-Host "${script:RED}Unknown command: '$cmd'${script:NC}"
            Start-Sleep -Seconds 1
        }
    }
}

# ─────────────────────────────────────────────────────────────
# Rest of script functions (Fetch-AndSelectVersion, Page-CreateInstance, etc.)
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
        if ($iFiltered.Count -eq 0) { Write-Host "  (None)" }
        else {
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
        if ($aFiltered.Count -eq 0) { Write-Host "  (None)" }
        else {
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
            $script:SELECTED_VERSION = ""; break
        } elseif ($vCmd -match '^sel\s+(.*)') {
            $cat = $Matches[1].ToLower()
            if ($cat -eq 'installed' -or $cat -eq 'install') { $currentCategory = 'installed' }
            elseif ($cat -eq 'available') { $currentCategory = 'available' }
            else { Write-Host "${script:RED}Invalid category.${script:NC}"; Start-Sleep -Seconds 1; continue }
            $searchFilter = ""
        } elseif ($vCmd -match '^search\s+(.*)') {
            $searchFilter = $Matches[1]
        } elseif ($vCmd -eq 'clear') {
            $searchFilter = ""; $currentCategory = ""
        } elseif ($currentCategory) {
            $targetList = if ($currentCategory -eq 'installed') { $iFiltered } else { $aFiltered }
            if ($vCmd -match '^\d+$') {
                $idx = [int]$vCmd - 1
                if ($idx -ge 0 -and $idx -lt $targetList.Count) {
                    $script:SELECTED_VERSION = $targetList[$idx]; break
                } else {
                    Write-Host "${script:RED}Invalid number.${script:NC}"; Start-Sleep -Seconds 1
                }
            } else {
                if ($targetList -contains $vCmd) {
                    $script:SELECTED_VERSION = $vCmd; break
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
            Write-Host "Name cannot be empty."; Start-Sleep -Seconds 1; continue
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
                Write-Host "Invalid loader."; Start-Sleep -Seconds 1; continue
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

function Page-Versions {
    $installedV = @()
    $availableV = @()
    $needFetch  = $true
    $searchFilter = ""

    while ($true) {
        if ($needFetch) {
            $installedJson = Invoke-HzSilent versions --installed --json
            $allJson       = Invoke-HzSilent versions --json
            $installedV = @(); $availableV = @()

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
        if ($iFiltered.Count -eq 0) { Write-Host "  (None)" }
        else {
            for ($i = 0; $i -lt $iFiltered.Count; $i++) {
                Write-Host "  ${script:BOLD}[$($i+1)]${script:NC} ${script:YELLOW}$($iFiltered[$i])${script:NC} (Installed)"
            }
        }

        Write-Host "`n${script:BOLD}${script:GREEN}--- Available ---${script:NC}"
        if ($aFiltered.Count -eq 0) { Write-Host "  (None)" }
        else {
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
                Write-Host "${script:BOLD}${script:CYAN}Launch Command: ${script:NC}" -NoNewline
                $launchCmd = Read-Host
                Invoke-Hz instance launch $script:SELECTED_INSTANCE @($launchCmd -split ' ' | Where-Object { $_ })
                Read-Host "Press Enter to continue..." | Out-Null
            }
            '6' {
                Write-Host "${script:BOLD}${script:CYAN}Java Arguments: ${script:NC}" -NoNewline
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
            default { Write-Host "${script:RED}Invalid option.${script:NC}"; Start-Sleep -Seconds 1 }
        }
    }
}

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
        if ($script:IS_JAVA_INSTANCE) { Write-Host "  ${script:DIM}1) Installed mods${script:NC}" }
        else                          { Write-Host "  ${script:CYAN}1) Installed mods${script:NC}" }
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
                    if ($instVersion) { Invoke-Hz prepare --version $instVersion --minecraft $javaPath }
                    else              { Invoke-Hz prepare --minecraft $javaPath }
                } else {
                    Write-Host "${script:RED}Warning: Instance folder not found. Falling back to Mojang download.${script:NC}"
                    if ($instVersion) { Invoke-Hz prepare --version $instVersion --download }
                    else              { Invoke-Hz prepare --download }
                }
                Write-Host "----------------------------------------------------------"
                Read-Host "Press Enter to return..." | Out-Null
            }
            '^(edit|e)$' { Page-EditInstance }
            '^(duplicate|d)$' {
                Write-Host "${script:BOLD}${script:CYAN}Enter new name for duplicate: ${script:NC}" -NoNewline
                $newName = Read-Host
                if ($newName) {
                    Invoke-Hz instance create $newName --copy $script:SELECTED_INSTANCE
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
                    Write-Host "${script:BOLD}${script:PURPLE}  Export Instance: $($script:SELECTED_INSTANCE)${script:NC}"
                    Write-Host "Select export format:"
                    Write-Host "  ${script:CYAN}1)${script:NC} Modrinth Pack (.mrpack)"
                    Write-Host "  ${script:CYAN}2)${script:NC} Zip Archive (.zip)"
                    Write-Host "  ${script:RED}Exit)${script:NC} Cancel"
                    Write-Host "${script:BOLD}${script:CYAN}format> ${script:NC}" -NoNewline
                    $fc = Read-Host

                    $ext = ""; $filterLabel = ""; $filterPattern = ""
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

                    $safeName = $script:SELECTED_INSTANCE -replace '[^A-Za-z0-9._-]', '_'
                    $defaultOut = "$safeName$ext"
                    $outFile = Show-GuiSaveFile -DefaultName $defaultOut -Title "Export $($script:SELECTED_INSTANCE)" -StartDir $startDir -FilterLabel $filterLabel -FilterPattern $filterPattern

                    if ([string]::IsNullOrEmpty($outFile)) {
                        Write-Host "${script:YELLOW}Export cancelled.${script:NC}"
                        $retry = Read-Host "Try a different format? [y/N]"
                        if ($retry -match '^[Yy]$') { continue } else { break }
                    }

                    if ($outFile -notmatch [regex]::Escape($ext) + '$') {
                        if ($outFile -match '\.(zip|mrpack)$') {
                            $outFile = [System.IO.Path]::ChangeExtension($outFile, $ext)
                        } else {
                            $outFile += $ext
                        }
                    }

                    $fmt = $ext.TrimStart('.')
                    Write-Host "${script:CYAN}Exporting to $outFile (format: $fmt)...${script:NC}"
                    Invoke-Hz instance export $script:SELECTED_INSTANCE --format $fmt --out $outFile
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
                    $modLines = @(); $modSlugs = @()
                    foreach ($line in ($modsOutput -split "`n")) {
                        if ($line -and $line -notmatch '^\s' -and $line -notmatch '^No mods' -and $line -notmatch '^error') {
                            $modLines += $line
                        }
                    }
                    if ($modLines.Count -eq 0) { Write-Host "  (No mods installed)" }
                    else {
                        for ($i = 0; $i -lt $modLines.Count; $i++) {
                            $line = $modLines[$i]
                            if ($line -match '\((.*)\)') { $modSlugs += $Matches[1] }
                            else { $modSlugs += ($line -split '\s+')[0] }
                            Write-Host "  ${script:BOLD}[$($i+1)]${script:NC} $line"
                        }
                    }
                    Write-Host ""
                    Write-Host "------------------------------------------------------------------"
                    Write-Host "  ${script:CYAN}check (c)${script:NC}     - Check for updates"
                    Write-Host "  ${script:CYAN}update all (ua)${script:NC}- Update all"
                    Write-Host "  ${script:CYAN}update <id>${script:NC}   - Update a specific mod"
                    Write-Host "  ${script:RED}remove <id>${script:NC}   - Remove a mod"
                    Write-Host "  ${script:PURPLE}build${script:NC}         - Compile native mods"
                    Write-Host "  ${script:PURPLE}rebuild (r)${script:NC}   - Rebuild"
                    Write-Host "  ${script:YELLOW}Exit${script:NC}          - Back"
                    Write-Host "${script:BOLD}${script:CYAN}mods> ${script:NC}" -NoNewline
                    $mCmd = Read-Host
                    if ([string]::IsNullOrEmpty($mCmd)) { continue }

                    if ($mCmd -in 'Exit','exit','q','0') { break }
                    elseif ($mCmd -in 'check','c') {
                        Invoke-Hz mods update --check --instance $script:SELECTED_INSTANCE
                        Read-Host "Press Enter to continue..." | Out-Null
                    }
                    elseif ($mCmd -in 'update all','ua') {
                        $uc = Read-Host "Proceed with update? [y/N]"
                        if ($uc -match '^[Yy]$') { Invoke-Hz mods update --instance $script:SELECTED_INSTANCE }
                        Read-Host "Press Enter to continue..." | Out-Null
                    }
                    elseif ($mCmd -match '^update\s+(.*)') {
                        $target = $Matches[1]
                        $resolved = if ($target -match '^\d+$') {
                            $idx = [int]$target - 1
                            if ($idx -ge 0 -and $idx -lt $modSlugs.Count) { $modSlugs[$idx] } else { "" }
                        } else { $target }
                        if ($resolved) { Invoke-Hz mods update $resolved --instance $script:SELECTED_INSTANCE }
                        Read-Host "Press Enter to continue..." | Out-Null
                    }
                    elseif ($mCmd -match '^remove\s+(.*)') {
                        $target = $Matches[1]
                        $resolved = if ($target -match '^\d+$') {
                            $idx = [int]$target - 1
                            if ($idx -ge 0 -and $idx -lt $modSlugs.Count) { $modSlugs[$idx] } else { "" }
                        } else { $target }
                        if ($resolved) { Invoke-Hz mods remove $resolved --instance $script:SELECTED_INSTANCE }
                        Read-Host "Press Enter to continue..." | Out-Null
                    }
                    elseif ($mCmd -eq 'build' -or $mCmd -eq 'rebuild' -or $mCmd -eq 'r') {
                        $bArgs = @("native-build", "--instance", $script:SELECTED_INSTANCE, "--trust-native-code")
                        if ($mCmd -eq 'build') {
                            Clear-Screen
                            Write-Host "  ${script:CYAN}1)${script:NC} Current version"
                            Write-Host "  ${script:CYAN}2)${script:NC} Specific version"
                            $bOpt = Read-Host "choice"
                            if ($bOpt -in 'Exit','exit','0') { continue }
                            if ($bOpt -eq '2') {
                                try {
                                    $parsed = (Invoke-HzSilent versions --installed --json) | ConvertFrom-Json
                                    @($parsed.installed) | Where-Object { $_ -notlike 'native-*' } | ForEach-Object -Begin { $n = 1 } -Process { Write-Host "  $n) $_"; $n++ }
                                } catch { }
                                $baseTag = Read-Host "Enter base version tag"
                                if ($baseTag) { $bArgs += @("--version", $baseTag) }
                            }
                        }
                        $buildOut = Invoke-HzSilent @bArgs
                        Write-Host $buildOut
                        if ($buildOut -match '(native-[A-Za-z0-9-]+)') {
                            $newNativeTag = $Matches[1]
                            Invoke-Hz instance version $script:SELECTED_INSTANCE $newNativeTag
                            Write-Host "${script:GREEN}Built and selected $newNativeTag.${script:NC}"
                        }
                        Read-Host "Press Enter to continue..." | Out-Null
                    }
                    else { Write-Host "Unknown command."; Start-Sleep -Seconds 1 }
                }
            }
            '^(2|worlds)$'    { Clear-Screen; Invoke-Hz worlds list --instance $script:SELECTED_INSTANCE; Read-Host "Press Enter..." | Out-Null }
            '^(3|servers)$'   { Clear-Screen; Invoke-Hz multiplayer list --instance $script:SELECTED_INSTANCE; Read-Host "Press Enter..." | Out-Null }
            '^(4|packs)$'     { Clear-Screen; Invoke-Hz packs list --instance $script:SELECTED_INSTANCE; Read-Host "Press Enter..." | Out-Null }
            '^(5|shaders)$'   { Clear-Screen; Invoke-Hz packs list --instance $script:SELECTED_INSTANCE; Read-Host "Press Enter..." | Out-Null }
            '^(6|screenshots)$'{ Clear-Screen; Invoke-Hz screenshots list --instance $script:SELECTED_INSTANCE; Read-Host "Press Enter..." | Out-Null }
            '^(7|log)$'       { Clear-Screen; Invoke-Hz logs $script:SELECTED_INSTANCE; if ($LASTEXITCODE -ne 0) { Invoke-Hz logs }; Read-Host "Press Enter..." | Out-Null }
            default { Write-Host "Unknown command."; Start-Sleep -Seconds 1 }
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

        $displayLines = @(); $instIds = @(); $instPaths = @(); $instJava = @()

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

        if ($displayLines.Count -eq 0) { Write-Host "No instances found." }
        else {
            for ($i = 0; $i -lt $displayLines.Count; $i++) {
                $line = $displayLines[$i].TrimStart()
                Write-Host "  ${script:BOLD}${script:CYAN}$($i+1))${script:NC} $line"
            }
        }

        Write-Host ""
        Write-Host "  sel <number> | create | refresh (r) | Exit"
        Write-Host "------------------------------------------------------------------"
        Write-Host "${script:BOLD}${script:CYAN}instances> ${script:NC}" -NoNewline
        $cmd = Read-Host
        if ([string]::IsNullOrEmpty($cmd)) { continue }

        if ($cmd -in 'Exit','exit','0') { return }
        elseif ($cmd -eq 'create') { Page-CreateInstance }
        elseif ($cmd -in 'refresh','r') { continue }
        elseif ($cmd -match '^sel\s+(.*)') { Select-Instance -Target $Matches[1] -Ids $instIds -Paths $instPaths -Javas $instJava }
        elseif ($cmd -match '^\d+$') { Select-Instance -Target $cmd -Ids $instIds -Paths $instPaths -Javas $instJava }
        else { Write-Host "${script:RED}Unknown command.${script:NC}"; Start-Sleep -Seconds 1 }
    }
}

function Select-Instance {
    param([string]$Target, [string[]]$Ids, [string[]]$Paths, [bool[]]$Javas)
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

function Page-Servers {
    while ($true) {
        Clear-Screen
        Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"
        Write-Host "${script:BOLD}${script:PURPLE}  Horizon Launcher - Servers${script:NC}"
        Write-Host "${script:BOLD}${script:PURPLE}==================================================================${script:NC}"

        $serversJson = Invoke-HzSilent servers list --json
        $srvNames = @(); $srvRunning = @(); $parsed = $false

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
        }

        Write-Host ""
        Write-Host "  sel <number> | create | refresh (r) | Exit"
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
            if ($target -match '^\d+$' -and [int]$target -ge 1 -and [int]$target -le $srvNames.Count) { $idx = [int]$target - 1 }
            else {
                for ($i = 0; $i -lt $srvNames.Count; $i++) {
                    if ($srvNames[$i] -eq $target) { $idx = $i; break }
                }
            }
            if ($idx -ge 0) {
                $script:SELECTED_SERVER = $srvNames[$idx]
                Page-ServerMenu
            } else { Write-Host "Server not found."; Start-Sleep -Seconds 2 }
        }
        elseif ($cmd -match '^\d+$' -and [int]$cmd -ge 1 -and [int]$cmd -le $srvNames.Count) {
            $script:SELECTED_SERVER = $srvNames[[int]$cmd - 1]
            Page-ServerMenu
        } else { Write-Host "Unknown command."; Start-Sleep -Seconds 1 }
    }
}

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
        Write-Host "  console | start | stop | restart"
        Write-Host ""
        Write-Host "${script:BOLD}Info:${script:NC}"
        Write-Host "  status | cmd | logs | logs -f | players"
        Write-Host ""
        Write-Host "${script:BOLD}Player Management:${script:NC}"
        Write-Host "  op | deop | whitelist | kick | ban | pardon | ban-ip | pardon-ip"
        Write-Host ""
        Write-Host "${script:BOLD}Backups:${script:NC}"
        Write-Host "  backup | backups | restore"
        Write-Host ""
        Write-Host "${script:BOLD}Config:${script:NC}"
        Write-Host "  config | config set | panel | update | rollback | init | service install | setup"
        Write-Host ""
        Write-Host "${script:BOLD}Other:${script:NC}"
        Write-Host "  delete | forget | Exit"
        Write-Host "------------------------------------------------------------------"
        Write-Host "${script:BOLD}${script:CYAN}[$($script:SELECTED_SERVER)]> ${script:NC}" -NoNewline
        $cmd = Read-Host
        if ([string]::IsNullOrEmpty($cmd)) { continue }

        switch -regex ($cmd) {
            '^console$' {
                if ($isRunning) {
                    Write-Host "${script:RED}Server is already running.${script:NC}"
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
Write-Host 'Server stopped. Press Enter to close...'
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
                    Start-Process powershell -ArgumentList "-NoExit", "-File", $srvScript
                }
                Start-Sleep -Seconds 2
            }
            '^start$' {
                if ($isRunning) { Write-Host "${script:YELLOW}Already running.${script:NC}"; Read-Host "Press Enter..." | Out-Null; continue }
                Clear-Screen; Invoke-Hz servers run $script:SELECTED_SERVER -- start
                Read-Host "Press Enter..." | Out-Null
            }
            '^stop$' {
                if (-not $isRunning) { Write-Host "${script:YELLOW}Not running.${script:NC}"; Read-Host "Press Enter..." | Out-Null; continue }
                Clear-Screen; Invoke-Hz servers run $script:SELECTED_SERVER -- stop
                Read-Host "Press Enter..." | Out-Null
            }
            '^restart$' { Clear-Screen; Invoke-Hz servers run $script:SELECTED_SERVER -- restart; Read-Host "Press Enter..." | Out-Null }
            '^status$'  { Clear-Screen; Invoke-Hz servers run $script:SELECTED_SERVER -- status;  Read-Host "Press Enter..." | Out-Null }
            '^cmd$' {
                $srvCmd = Read-Host "Enter console command"
                if ($srvCmd) { Invoke-Hz servers run $script:SELECTED_SERVER -- cmd $srvCmd }
                Read-Host "Press Enter..." | Out-Null
            }
            '^logs$'    { Clear-Screen; Invoke-Hz servers run $script:SELECTED_SERVER -- logs;    Read-Host "Press Enter..." | Out-Null }
            '^logs -f$' { Clear-Screen; Invoke-Hz servers run $script:SELECTED_SERVER -- logs -f; Read-Host "Press Enter..." | Out-Null }
            '^players$' { Clear-Screen; Invoke-Hz servers run $script:SELECTED_SERVER -- players; Read-Host "Press Enter..." | Out-Null }
            '^op$'      { $p = Read-Host "Player to OP";   if ($p) { Invoke-Hz servers run $script:SELECTED_SERVER -- op $p };   Read-Host "Press Enter..." | Out-Null }
            '^deop$'    { $p = Read-Host "Player to DEOP"; if ($p) { Invoke-Hz servers run $script:SELECTED_SERVER -- deop $p }; Read-Host "Press Enter..." | Out-Null }
            '^whitelist$' {
                $wl = Read-Host "on/off/list/add/remove"
                switch -regex ($wl) {
                    '^on$'     { Invoke-Hz servers run $script:SELECTED_SERVER -- whitelist on }
                    '^off$'    { Invoke-Hz servers run $script:SELECTED_SERVER -- whitelist off }
                    '^list$'   { Invoke-Hz servers run $script:SELECTED_SERVER -- whitelist list }
                    '^add'     { $p = Read-Host "Player"; if ($p) { Invoke-Hz servers run $script:SELECTED_SERVER -- whitelist add $p } }
                    '^remove'  { $p = Read-Host "Player"; if ($p) { Invoke-Hz servers run $script:SELECTED_SERVER -- whitelist remove $p } }
                }
                Read-Host "Press Enter..." | Out-Null
            }
            '^kick$'      { $p = Read-Host "Player"; if ($p) { Invoke-Hz servers run $script:SELECTED_SERVER -- kick $p };      Read-Host "Press Enter..." | Out-Null }
            '^ban$'       { $p = Read-Host "Player"; if ($p) { Invoke-Hz servers run $script:SELECTED_SERVER -- ban $p };       Read-Host "Press Enter..." | Out-Null }
            '^pardon$'    { $p = Read-Host "Player"; if ($p) { Invoke-Hz servers run $script:SELECTED_SERVER -- pardon $p };    Read-Host "Press Enter..." | Out-Null }
            '^ban-ip$'    { $ip = Read-Host "IP";    if ($ip) { Invoke-Hz servers run $script:SELECTED_SERVER -- ban-ip $ip };    Read-Host "Press Enter..." | Out-Null }
            '^pardon-ip$' { $ip = Read-Host "IP";    if ($ip) { Invoke-Hz servers run $script:SELECTED_SERVER -- pardon-ip $ip }; Read-Host "Press Enter..." | Out-Null }
            '^backup$'    { Clear-Screen; Invoke-Hz servers run $script:SELECTED_SERVER -- backup;  Read-Host "Press Enter..." | Out-Null }
            '^backups$'   { Clear-Screen; Invoke-Hz servers run $script:SELECTED_SERVER -- backups; Read-Host "Press Enter..." | Out-Null }
            '^restore$'   { $b = Read-Host "Backup name"; if ($b) { Invoke-Hz servers run $script:SELECTED_SERVER -- restore $b }; Read-Host "Press Enter..." | Out-Null }
            '^config$'    { Clear-Screen; Invoke-Hz servers run $script:SELECTED_SERVER -- config; Read-Host "Press Enter..." | Out-Null }
            '^config set$'{ $kv = Read-Host "KEY=VALUE"; if ($kv) { Invoke-Hz servers run $script:SELECTED_SERVER -- config set $kv }; Read-Host "Press Enter..." | Out-Null }
            '^panel$'     { Clear-Screen; Invoke-Hz servers run $script:SELECTED_SERVER -- panel; Read-Host "Press Enter..." | Out-Null }
            '^update$'    { Clear-Screen; Invoke-Hz servers run $script:SELECTED_SERVER -- update; Read-Host "Press Enter..." | Out-Null }
            '^rollback$'  { Clear-Screen; Invoke-Hz servers run $script:SELECTED_SERVER -- rollback; Read-Host "Press Enter..." | Out-Null }
            '^init$'      { Clear-Screen; Invoke-Hz servers run $script:SELECTED_SERVER -- init; Read-Host "Press Enter..." | Out-Null }
            '^service install$' { Clear-Screen; Invoke-Hz servers run $script:SELECTED_SERVER -- service install; Read-Host "Press Enter..." | Out-Null }
            '^(setup|set-up)$'  { Clear-Screen; Invoke-Hz servers set-up; Read-Host "Press Enter..." | Out-Null }
            '^delete$' {
                $confirm = Read-Host "Delete $($script:SELECTED_SERVER) and files? [y/N]"
                if ($confirm -match '^[Yy]$') {
                    $srvDir = ""
                    try {
                        $data = (Invoke-HzSilent servers list --json) | ConvertFrom-Json
                        $entry = $data | Where-Object { $_.name -eq $script:SELECTED_SERVER }
                        if ($entry) { $srvDir = $entry.dir }
                    } catch { }
                    Invoke-Hz servers forget $script:SELECTED_SERVER
                    if ($srvDir -and $srvDir -ne 'null') { Remove-Item -LiteralPath $srvDir -Recurse -Force -ErrorAction SilentlyContinue }
                    Read-Host "Press Enter..." | Out-Null
                    return
                }
                Read-Host "Press Enter..." | Out-Null
            }
            '^forget$' {
                $confirm = Read-Host "Forget $($script:SELECTED_SERVER)? [y/N]"
                if ($confirm -match '^[Yy]$') { Invoke-Hz servers forget $script:SELECTED_SERVER }
                Read-Host "Press Enter..." | Out-Null
            }
            { $_ -in 'Exit','exit','0' } { return }
            default { Write-Host "Unknown command."; Start-Sleep -Seconds 1 }
        }
    }
}

function Page-CreateServer {
    Clear-Screen
    Write-Host "${script:BOLD}${script:PURPLE}  Create a new Server${script:NC}"
    $srvName = Read-Host "Server Name"
    if ([string]::IsNullOrWhiteSpace($srvName)) { Write-Host "Name cannot be empty."; Start-Sleep -Seconds 1; return }

    $cliArgs = @("servers", "create", "--name", $srvName)
    $seed = Read-Host "Seed (optional)"; if ($seed) { $cliArgs += @("--seed", $seed) }
    $mode = Read-Host "Mode (optional)"; if ($mode) { $cliArgs += @("--mode", $mode.ToLower()) }
    $difficulty = Read-Host "Difficulty (optional)"; if ($difficulty) { $cliArgs += @("--difficulty", $difficulty.ToLower()) }
    $maxPlayers = Read-Host "Max Players (optional)"
    if ($maxPlayers -and $maxPlayers -match '^\d+$') { $cliArgs += @("--max-players", $maxPlayers) }
    $eula = Read-Host "Accept EULA? [y/N]"; if ($eula -match '^[Yy]$') { $cliArgs += "--accept-eula" }
    $offline = Read-Host "Offline Mode? [y/N]"; if ($offline -match '^[Yy]$') { $cliArgs += "--offline" }

    Clear-Screen
    Write-Host "Creating server '$srvName'..."
    Invoke-Hz @cliArgs
    Read-Host "Press Enter to return..." | Out-Null
}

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
        $Raw -match 'failed to connect') { return }

    $pendingHeader = ""; $pendingSlug = ""; $tmpMeta = ""

    foreach ($line in ($Raw -split "`n")) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        if ($line -match 'horizon-launcher mods check') { continue }

        if ($line -notmatch '^\s') {
            if ($pendingHeader) {
                $Headers.Add($pendingHeader); $Slugs.Add($pendingSlug)
                $Metas.Add($tmpMeta); $Sources.Add($Source)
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
        $Headers.Add($pendingHeader); $Slugs.Add($pendingSlug)
        $Metas.Add($tmpMeta); $Sources.Add($Source)
    }
}

function Page-ModBrowser {
    $kindFilter = "mods"; $categoryFilter = ""; $tagFilter = ""
    $sortFilter = "Best match"; $everythingFlag = ""; $searchQuery = ""
    $needFetch = $true

    $resHeaders = [System.Collections.Generic.List[string]]::new()
    $resSlugs   = [System.Collections.Generic.List[string]]::new()
    $resMeta    = [System.Collections.Generic.List[string]]::new()
    $resSources = [System.Collections.Generic.List[string]]::new()

    while ($true) {
        Clear-Screen
        Write-Host "${script:BOLD}  Horizon Mod Browser${script:NC}"
        Write-Host "Kind: ${script:CYAN}$kindFilter${script:NC}  Cat: ${script:CYAN}$categoryFilter${script:NC}  Tag: ${script:CYAN}$tagFilter${script:NC}"
        Write-Host "Search: ${script:CYAN}$searchQuery${script:NC}  Show All: ${script:CYAN}$everythingFlag${script:NC}"
        Write-Host "------------------------------------------------------------------"
        Write-Host "  search <term> | kind <type> | cat <c> | tag <t> | all | clear"
        Write-Host "  install <id> | Exit"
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
            if ($cliKind)        { $hzArgs += @("--kind", $cliKind) }
            if ($categoryFilter) { $hzArgs += $categoryFilter }
            if ($tagFilter)      { $hzArgs += $tagFilter }
            if ($everythingFlag) { $hzArgs += $everythingFlag }
            $hzArgs += @("--source", "horizon")
            $rawHz = Invoke-HzSilent @hzArgs

            $beforeHz = $resHeaders.Count
            Add-ParsedModResults -Raw $rawHz -Source "horizon" -Headers $resHeaders -Slugs $resSlugs -Metas $resMeta -Sources $resSources
            $hzCount = $resHeaders.Count - $beforeHz

            $mrCount = 0
            if ($kindFilter -eq 'resourcepack') {
                $mrArgs = @("mods", "search", $searchQuery)
                if ($cliKind)        { $mrArgs += @("--kind", $cliKind) }
                if ($categoryFilter) { $mrArgs += $categoryFilter }
                if ($tagFilter)      { $mrArgs += $tagFilter }
                if ($everythingFlag) { $mrArgs += $everythingFlag }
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

        if ($total -eq 0) { Write-Host "No mods found." }
        else {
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

        if ($cmd -match '^search\s+(.*)') { $searchQuery = $Matches[1]; $needFetch = $true }
        elseif ($cmd -match '^kind\s+(.*)') {
            $k = $Matches[1]
            if ($k -in 'mods','modpack','resourcepack','shaderpack') { $kindFilter = $k; $needFetch = $true }
            else { Write-Host "Invalid kind."; Start-Sleep -Seconds 2 }
        }
        elseif ($cmd -match '^cat\s+(.*)')  { $categoryFilter = $Matches[1]; $needFetch = $true }
        elseif ($cmd -match '^tag\s+(.*)')  { $tagFilter = $Matches[1]; $needFetch = $true }
        elseif ($cmd -match '^sort\s+(.*)') { $sortFilter = $Matches[1] }
        elseif ($cmd -eq 'all')             { $everythingFlag = if ($everythingFlag) { "" } else { "--everything" }; $needFetch = $true }
        elseif ($cmd -eq 'clear') {
            $kindFilter = "mods"; $categoryFilter = ""; $tagFilter = ""; $everythingFlag = ""; $sortFilter = "Best match"; $searchQuery = ""; $needFetch = $true
        }
        elseif ($cmd -match '^install\s+(.*)') {
            $modInput = $Matches[1]
            if ([string]::IsNullOrEmpty($modInput)) {
                $modInput = Read-Host "Enter mod ID, number, or slug"
                if (-not $modInput) { continue }
            }
            $targetSlug = $modInput; $targetSource = "horizon"
            if ($modInput -match '^\d+$') {
                $idx = [int]$modInput - 1
                if ($idx -ge 0 -and $idx -lt $total) {
                    $targetSlug   = $resSlugs[$idx]
                    $targetSource = $resSources[$idx]
                } else { Write-Host "${script:RED}Invalid number.${script:NC}"; Start-Sleep -Seconds 2; continue }
            }

            $instancesRaw = Invoke-HzSilent instance list
            if ([string]::IsNullOrEmpty($instancesRaw)) { $instancesRaw = Invoke-HzSilent instance }

            $validInsts = @(); $instNames = @(); $currentLine = ""
            foreach ($line in ($instancesRaw -split "`n")) {
                if ([string]::IsNullOrWhiteSpace($line)) { continue }
                if ($line -match '^\s+(/|[A-Za-z]:[\\/])') {
                    if ($currentLine -and $currentLine -notmatch '\[Java\]' -and $currentLine -notmatch 'Java Edition') {
                        $p = $line.TrimStart()
                        $validInsts += (Split-Path -Leaf $p)
                        $instNames  += $currentLine.TrimStart()
                    }
                    $currentLine = ""; continue
                }
                $currentLine = $line
            }

            if ($validInsts.Count -eq 0) { Write-Host "${script:RED}No compatible instances.${script:NC}"; Read-Host "Enter..." | Out-Null; continue }

            Clear-Screen
            Write-Host "Select instance for '$targetSlug':"
            for ($i = 0; $i -lt $instNames.Count; $i++) { Write-Host "  $($i+1)) $($instNames[$i])" }
            $selIdx = Read-Host "select instance"

            if ($selIdx -match '^\d+$' -and [int]$selIdx -ge 1 -and [int]$selIdx -le $validInsts.Count) {
                $targetInst = $validInsts[[int]$selIdx - 1]
                Invoke-Hz mods install --source $targetSource --instance $targetInst $targetSlug

                if ($targetSource -eq 'horizon') {
                    $buildChoice = Read-Host "Build native mods now? [y/N]"
                    if ($buildChoice -match '^[Yy]$') {
                        Clear-Screen
                        Write-Host "  ${script:CYAN}1)${script:NC} Current version"
                        Write-Host "  ${script:CYAN}2)${script:NC} Specific version"
                        Write-Host "  ${script:CYAN}3)${script:NC} Update to newest and build"
                        $bOpt = Read-Host "choice"

                        $bArgs = @("native-build", "--instance", $targetInst, "--trust-native-code")
                        if ($bOpt -eq '2') {
                            try {
                                $parsed = (Invoke-HzSilent versions --installed --json) | ConvertFrom-Json
                                @($parsed.installed) | Where-Object { $_ -notlike 'native-*' } | ForEach-Object -Begin { $n = 1 } -Process { Write-Host "  $n) $_"; $n++ }
                            } catch { }
                            $baseTag = Read-Host "Enter base version tag"
                            if ($baseTag) { $bArgs += @("--version", $baseTag) }
                        } elseif ($bOpt -eq '3') { $bArgs += "--update" }

                        $buildOut = Invoke-HzSilent @bArgs
                        Write-Host $buildOut
                        if ($buildOut -match '(native-[A-Za-z0-9-]+)') {
                            $newTag = $Matches[1]
                            Invoke-Hz instance version $targetInst $newTag
                            Write-Host "${script:GREEN}Built and selected $newTag.${script:NC}"
                        }
                    }
                }
                Read-Host "Press Enter to continue..." | Out-Null
            }
        }
        elseif ($cmd -in 'Exit','exit','0') { return }
        else { Write-Host "Unknown command."; Start-Sleep -Seconds 1 }
    }
}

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
        Write-Host "  ${script:CYAN}update${script:NC} - Update Manager (TUI + Launcher)"
        Write-Host "  ${script:CYAN}logs${script:NC}   - View launcher execution log"
        Write-Host "  ${script:CYAN}where${script:NC}  - Show launcher context"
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
                Write-Host "${script:YELLOW}Skins not yet supported via CLI.${script:NC}"
                Read-Host "Press Enter..." | Out-Null
            }
            '^(5|versions|Versions)$'    { Page-Versions }
            '^(update|checkupdate|CheckUpdate|updates)$' { Page-CheckUpdate }
            '^(logs|log)$' {
                Clear-Screen
                Write-Host "${script:BOLD}${script:PURPLE}  Execution Log Viewer${script:NC}"
                if (Test-Path -LiteralPath $script:HORIZON_LOG) {
                    Get-Content -LiteralPath $script:HORIZON_LOG -Raw | Write-Host
                } else {
                    Write-Host "Log file not found."
                }
                Read-Host "Press Enter..." | Out-Null
            }
            '^(where|ctx|context)$' {
                Clear-Screen
                Write-LauncherContext
                Read-Host "Press Enter..." | Out-Null
            }
            { $_ -in 'Exit','exit','0' } { return }
            default { Write-Host "Invalid tab."; Start-Sleep -Seconds 1 }
        }
    }
}

function Get-AccountList {
    $raw = Invoke-HzSilent account list --json
    if (-not [string]::IsNullOrWhiteSpace($raw)) {
        $i = $raw.IndexOfAny([char[]]'{[')
        if ($i -ge 0) {
            try {
                $parsed = $raw.Substring($i) | ConvertFrom-Json -ErrorAction Stop
                if ($null -eq $parsed) { return @() }
                if ($parsed -is [System.Array]) { return @($parsed) }
                if ($parsed.PSObject.Properties.Name -contains 'accounts') { return @($parsed.accounts) }
                return @($parsed)
            } catch { }
        }
    }
    $plain = Invoke-HzSilent account list
    if ([string]::IsNullOrWhiteSpace($plain)) { return @() }
    if ($plain -match '(?i)not\s+signed\s+in' -or $plain -match '(?i)no\s+accounts') { return @() }
    if ($plain -match '(?i)Signed in as\s+(.+)$') {
        return @([pscustomobject]@{ username = $Matches[1].Trim() })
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
    
    $stateStr = ""
    if ($Acct.PSObject.Properties.Name -contains 'authentication' -and $Acct.authentication.state) {
        $state = $Acct.authentication.state
        if ($state -eq 'needs_refresh') {
            $stateStr = " ${script:YELLOW}[$state]${script:NC}"
        } else {
            $stateStr = " ${script:GREEN}[$state]${script:NC}"
        }
    }

    if ($isActive) { return "$name${stateStr} ${script:GREEN}(active)${script:NC}" }
    return "$name${stateStr}"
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
        Write-Host "${script:YELLOW}Could not reach Microsoft/Mojang services.${script:NC}"
        $ans = Read-Host "Run connectivity test? [y/N]"
        if ($ans -match '^[Yy]$') {
            foreach ($t in @(
                @{ Host = "login.microsoftonline.com"; Port = 443 },
                @{ Host = "api.minecraftservices.com";  Port = 443 },
                @{ Host = "api.mojang.com";             Port = 443 })) {
                if (Test-TcpPort -HostName $t.Host -Port $t.Port) {
                    Write-Host "  ${script:GREEN}OK${script:NC}  $($t.Host):$($t.Port)"
                } else {
                    Write-Host "  ${script:RED}FAIL${script:NC} $($t.Host):$($t.Port)"
                }
            }
        }
    } elseif ($out) {
        Write-Host "${script:DIM}Last launcher output:${script:NC}"
        Write-Host $out
    }
}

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
            Write-Host "  ${script:CYAN}[Enter]${script:NC}  - Continue"
            Write-Host "  ${script:CYAN}switch${script:NC}   - Force new login"
            Write-Host "  ${script:CYAN}list${script:NC}     - Refresh"
            Write-Host "  ${script:CYAN}update${script:NC}   - Update Manager"
            Write-Host "  ${script:CYAN}logs${script:NC}     - View execution log"
            Write-Host "  ${script:CYAN}where${script:NC}    - Context"
            Write-Host "  ${script:YELLOW}Exit${script:NC}     - Quit"
            Write-Host "${script:BOLD}${script:CYAN}> ${script:NC}" -NoNewline
            $ans = Read-Host

            if ([string]::IsNullOrEmpty($ans)) { return }
            elseif ($ans -eq 'switch') {
                Clear-Screen
                Write-Host "${script:CYAN}Starting sign-in...${script:NC}"
                Invoke-HzInteractive account sign-in | Out-Null
                if ($script:LAST_HZ_OUTPUT -match 'Signed in as' -or $script:LAST_HZ_OUTPUT -match 'Success') {
                    Write-Host "${script:GREEN}Sign-in successful.${script:NC}"
                    Start-Sleep -Milliseconds 800
                } else {
                    Show-SignInFailureHelp
                    Read-Host "Press Enter after login" | Out-Null
                }
                return
            }
            elseif ($ans -eq 'list') { continue }
            elseif ($ans -eq 'update' -or $ans -eq 'checkupdate' -or $ans -eq 'CheckUpdate') {
                Page-CheckUpdate
            }
            elseif ($ans -eq 'logs' -or $ans -eq 'log') {
                Clear-Screen
                Write-Host "${script:BOLD}${script:PURPLE}  Execution Log Viewer${script:NC}"
                if (Test-Path -LiteralPath $script:HORIZON_LOG) { Get-Content -LiteralPath $script:HORIZON_LOG -Raw | Write-Host }
                else { Write-Host "Log file not found." }
                Read-Host "Press Enter..." | Out-Null
            }
            elseif ($ans -eq 'where' -or $ans -eq 'ctx') {
                Clear-Screen; Write-LauncherContext; Read-Host "Press Enter..." | Out-Null
            }
            elseif ($ans -in 'Exit','exit','0') { Clear-Screen; exit 0 }
        } else {
            Write-Host "${script:YELLOW}No account signed in.${script:NC}"
            Write-Host "${script:CYAN}Starting sign-in...${script:NC}"
            Invoke-HzInteractive account sign-in | Out-Null

            if ($script:LAST_HZ_OUTPUT -match 'Signed in as' -or $script:LAST_HZ_OUTPUT -match 'Success') {
                Write-Host "${script:GREEN}Sign-in successful.${script:NC}"
                Start-Sleep -Milliseconds 800
                return
            }

            $after = @(Get-AccountList)
            if ($after.Count -gt 0) {
                Write-Host "${script:GREEN}Sign-in successful.${script:NC}"
                Start-Sleep -Milliseconds 800
                return
            }

            Show-SignInFailureHelp
            $ans = Read-Host "Press Enter to retry, 'update' for Update Manager, 'logs' for log, 'where' for context, or 'Exit'"
            if ($ans -in 'Exit','exit','0') { Clear-Screen; exit 0 }
            if ($ans -eq 'update' -or $ans -eq 'checkupdate' -or $ans -eq 'CheckUpdate') { Page-CheckUpdate }
            if ($ans -eq 'logs' -or $ans -eq 'log') {
                Clear-Screen
                Write-Host "${script:BOLD}${script:PURPLE}  Execution Log Viewer${script:NC}"
                if (Test-Path -LiteralPath $script:HORIZON_LOG) { Get-Content -LiteralPath $script:HORIZON_LOG -Raw | Write-Host }
                else { Write-Host "Log file not found." }
                Read-Host "Press Enter..." | Out-Null
            }
            if ($ans -eq 'where' -or $ans -eq 'ctx') {
                Clear-Screen; Write-LauncherContext; Read-Host "Press Enter..." | Out-Null
            }
        }
    }
}

function Main {
    if (-not (Test-Dependencies)) { exit 1 }
    Find-Launcher
    if (-not $script:HORIZON_DIR) {
        Write-Host "Cannot find $($script:PROGRAM_NAME)"
        exit 1
    }

    Get-LauncherVersion | Out-Null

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
    Get-LauncherVersion | Out-Null

    while ($true) {
        Page-Login
        Page-MainMenu
    }
}

Main