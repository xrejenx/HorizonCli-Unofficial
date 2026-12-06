@echo off
setlocal
title HorizonCLI Installer

:: --- Configuration ---
set "WIN_DIR=%~dp0windows"
set "SCRIPT_SRC=%WIN_DIR%\horizon-cli.ps1"
if not exist "%SCRIPT_SRC%" set "SCRIPT_SRC=%WIN_DIR%\horizon-cli_BXE38Z.ps1"

set "ICON_SRC=%~dp0icon\horizontui.png"
if not exist "%ICON_SRC%" set "ICON_SRC=%WIN_DIR%\icon\horizontui.png"

:: Version file — prefer next to the .ps1, fall back to repo root
set "VER_SRC=%WIN_DIR%\.version.txt"
if not exist "%VER_SRC%" set "VER_SRC=%~dp0.version.txt"

if not exist "%SCRIPT_SRC%" (
    echo [FAIL] Could not find horizon-cli.ps1 inside "%WIN_DIR%\"!
    pause
    exit /b 1
)

echo ========================================================
echo   HorizonCLI Setup (Windows)
echo ========================================================
echo Searching for horizon-launcher...

:: --- Extract everything below __PS1_START__ into a clean .ps1 file ---
set "TEMP_PS1=%TEMP%\horizon_cli_setup_%RANDOM%.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "$lines = Get-Content -LiteralPath '%~f0';" ^
  "$idx = [Array]::IndexOf($lines, '### __PS1_START__ ###');" ^
  "Set-Content -LiteralPath '%TEMP_PS1%' -Value $lines[($idx+1)..($lines.Length-1)] -Encoding UTF8"

:: --- Run the extracted PowerShell installer ---
powershell -NoProfile -ExecutionPolicy Bypass -File "%TEMP_PS1%" -ScriptSrc "%SCRIPT_SRC%" -IconSrc "%ICON_SRC%" -VersionSrc "%VER_SRC%"
set "EXIT_CODE=%errorlevel%"
del "%TEMP_PS1%" 2>nul

if %EXIT_CODE% neq 0 (
    echo.
    echo [FAIL] Installation encountered an error.
    pause
    exit /b 1
)

echo.
echo ========================================================
echo   HorizonCLI installed successfully!
echo ========================================================
pause
goto :EOF

### __PS1_START__ ###
param(
    [string]$ScriptSrc,
    [string]$IconSrc,
    [string]$VersionSrc = ""
)

$ErrorActionPreference = 'Stop'
$prog = 'horizon-launcher'
$conf = Join-Path $env:APPDATA 'horizon-cli\path.conf'
$horizonDir = $null

function Find-Prog($dir) {
    if (-not $dir -or -not (Test-Path -LiteralPath $dir -PathType Container)) { return $null }
    foreach ($ext in @('', '.exe', '.cmd', '.bat', '.ps1')) {
        $c = Join-Path $dir ($prog + $ext)
        if (Test-Path -LiteralPath $c -PathType Leaf) { return $dir }
    }
    return $null
}

# 1. Check cached config first
if (Test-Path -LiteralPath $conf -PathType Leaf) {
    $horizonDir = Find-Prog (Get-Content -LiteralPath $conf -Raw).Trim()
}

# 2. Search common locations
if (-not $horizonDir) {
    $paths = @(
        $env:USERPROFILE,
        "$env:USERPROFILE\Downloads",
        "$env:USERPROFILE\Desktop",
        "$env:USERPROFILE\Documents",
        $env:PROGRAMFILES,
        ${env:ProgramFiles(x86)},
        $env:LOCALAPPDATA,
        $env:APPDATA
    ) | Where-Object { $_ -and (Test-Path $_) }

    $found = @()
    foreach ($b in $paths) {
        $hits = Get-ChildItem -LiteralPath $b -Recurse -Depth 4 -File -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match '^horizon-launcher(\.exe|\.cmd|\.bat|\.ps1)?$' } |
                Select-Object -First 5
        if ($hits) { $found = @($hits); break }
    }

    if ($found.Count -eq 1) {
        $horizonDir = $found[0].DirectoryName
    } elseif ($found.Count -gt 1) {
        Write-Host 'Multiple horizon-launcher executables found:' -ForegroundColor Yellow
        for ($i = 0; $i -lt $found.Count; $i++) {
            Write-Host "  [$($i+1)] $($found[$i].FullName)"
        }
        $c = Read-Host "Select [1-$($found.Count)] or 0 to enter manually"
        if ($c -match '^\d+$' -and [int]$c -ge 1 -and [int]$c -le $found.Count) {
            $horizonDir = $found[[int]$c - 1].DirectoryName
        }
    }
}

# 3. Manual fallback if still not found
while (-not $horizonDir) {
    $inp = Read-Host 'Could not auto-locate. Enter path to horizon-launcher or its folder'
    if ([string]::IsNullOrWhiteSpace($inp)) { exit 1 }
    $inp = [Environment]::ExpandEnvironmentVariables($inp.Trim('"'))
    if ((Test-Path -LiteralPath $inp -PathType Leaf) -and ((Split-Path -Leaf $inp) -match '^horizon-launcher')) {
        $horizonDir = Split-Path -Parent (Resolve-Path -LiteralPath $inp).Path
    } else {
        $horizonDir = Find-Prog $inp
    }
    if (-not $horizonDir) { Write-Host '[FAIL] Invalid path.' -ForegroundColor Red }
}

Write-Host "[ OK ] Target Horizon folder: $horizonDir" -ForegroundColor Green

# Save path.conf so horizon-cli.ps1 skips searching on first launch
$confDir = Split-Path -Parent $conf
if (-not (Test-Path -LiteralPath $confDir)) { New-Item -ItemType Directory -Path $confDir -Force | Out-Null }
Set-Content -LiteralPath $conf -Value $horizonDir -Encoding UTF8

# 4. Create xrejenx\horizon\tui and copy horizon-cli.ps1
$destDir = Join-Path $horizonDir 'xrejenx\horizon\tui'
New-Item -ItemType Directory -Path $destDir -Force | Out-Null
$destPs1 = Join-Path $destDir 'horizon-cli.ps1'
Copy-Item -LiteralPath $ScriptSrc -Destination $destPs1 -Force
Write-Host "[ OK ] Copied script to: $destPs1" -ForegroundColor Green

# 4b. Copy .version.txt so the TUI can read its own version from the install dir
$destVer = Join-Path $destDir '.version.txt'
if ($VersionSrc -and (Test-Path -LiteralPath $VersionSrc -PathType Leaf)) {
    Copy-Item -LiteralPath $VersionSrc -Destination $destVer -Force
    $verVal = (Get-Content -LiteralPath $destVer -Raw).Trim()
    Write-Host "[ OK ] Copied version file ($verVal) to: $destVer" -ForegroundColor Green
} else {
    # Fall back: try next to the source script
    $altVer = Join-Path (Split-Path -Parent $ScriptSrc) '.version.txt'
    if (Test-Path -LiteralPath $altVer -PathType Leaf) {
        Copy-Item -LiteralPath $altVer -Destination $destVer -Force
        $verVal = (Get-Content -LiteralPath $destVer -Raw).Trim()
        Write-Host "[ OK ] Copied version file ($verVal) to: $destVer" -ForegroundColor Green
    } else {
        Write-Host '[WARN] .version.txt not found — TUI will start at v0.0.0 and self-update on first run.' -ForegroundColor Yellow
    }
}

# 5. Convert horizontui.png to .ico for Windows shortcuts
$icoDest = Join-Path $destDir 'horizontui.ico'
if (Test-Path -LiteralPath $IconSrc -PathType Leaf) {
    Copy-Item -LiteralPath $IconSrc -Destination (Join-Path $destDir 'horizontui.png') -Force
    Add-Type -AssemblyName System.Drawing
    $bmp = [System.Drawing.Bitmap]::FromFile($IconSrc)
    $resized = New-Object System.Drawing.Bitmap($bmp, 256, 256)
    $ms = New-Object System.IO.MemoryStream
    $resized.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
    $pngBytes = $ms.ToArray()
    $fs = [System.IO.File]::OpenWrite($icoDest)
    $bw = New-Object System.IO.BinaryWriter($fs)
    $bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]1)
    $bw.Write([byte]0); $bw.Write([byte]0); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32)
    $bw.Write([uint32]$pngBytes.Length); $bw.Write([uint32]22)
    $bw.Write($pngBytes)
    $bw.Close(); $fs.Close(); $resized.Dispose(); $bmp.Dispose()
    Write-Host "[ OK ] Converted icon to: $icoDest" -ForegroundColor Green
} else {
    Write-Host '[WARN] icon\horizontui.png not found, using default PowerShell icon.' -ForegroundColor Yellow
}

# 6. Create Desktop and Start Menu Shortcuts
$runner = if (Get-Command pwsh.exe -ErrorAction SilentlyContinue) { (Get-Command pwsh.exe).Source } else { 'powershell.exe' }
$ws = New-Object -ComObject WScript.Shell
$lnkPaths = @(
    (Join-Path ([Environment]::GetFolderPath('Desktop')) 'HorizonCLI.lnk'),
    (Join-Path ([Environment]::GetFolderPath('Programs')) 'HorizonCLI.lnk')
)
foreach ($lnk in $lnkPaths) {
    $sc = $ws.CreateShortcut($lnk)
    $sc.TargetPath = $runner
    $sc.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$destPs1`""
    $sc.WorkingDirectory = $destDir
    if (Test-Path -LiteralPath $icoDest) { $sc.IconLocation = "$icoDest,0" }
    $sc.Save()
    Write-Host "[ OK ] Created shortcut: $lnk" -ForegroundColor Green
}