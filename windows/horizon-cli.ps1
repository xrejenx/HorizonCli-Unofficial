@echo off
setlocal
title HorizonCLI Installer

:: --- Configuration ---
set "WIN_DIR=%~dp0windows"
set "SCRIPT_SRC=%WIN_DIR%\horizon-cli.ps1"
if not exist "%SCRIPT_SRC%" set "SCRIPT_SRC=%WIN_DIR%\horizon-cli_BXE38Z.ps1"

set "ICON_SRC=%~dp0icon\horizontui.png"
if not exist "%ICON_SRC%" set "ICON_SRC=%WIN_DIR%\icon\horizontui.png"

if not exist "%SCRIPT_SRC%" (
    echo [FAIL] Could not find horizon-cli.ps1 inside "%WIN_DIR%"!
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
powershell -NoProfile -ExecutionPolicy Bypass -File "%TEMP_PS1%" -ScriptSrc "%SCRIPT_SRC%" -IconSrc "%ICON_SRC%"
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
param([string]$ScriptSrc, [string]$IconSrc)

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

# 6. Create Desktop and Start Menu shortcuts (HorizonCli / Unofficial Cli)
$runner = if (Get-Command pwsh.exe -ErrorAction SilentlyContinue) { (Get-Command pwsh.exe).Source } else { 'powershell.exe' }
$ws = New-Object -ComObject WScript.Shell
$lnkPaths = @(
    (Join-Path ([Environment]::GetFolderPath('Desktop')) 'HorizonCli.lnk'),
    (Join-Path ([Environment]::GetFolderPath('Programs')) 'HorizonCli.lnk')
)
foreach ($lnk in $lnkPaths) {
    $sc = $ws.CreateShortcut($lnk)
    $sc.TargetPath = $runner
    $sc.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$destPs1`""
    $sc.WorkingDirectory = $destDir
    $sc.Description = 'Unofficial Cli for Horizon'
    if (Test-Path -LiteralPath $icoDest) { $sc.IconLocation = "$icoDest,0" }
    $sc.Save()
    Write-Host "[ OK ] Created shortcut: $lnk" -ForegroundColor Green
}

# 7. Add global HorizonCli function to the user's PowerShell profile(s)
$markerStart = '# >>> horizon-cli setup >>>'
$markerEnd   = '# <<< horizon-cli setup <<<'

$docsRoots = @(
    [Environment]::GetFolderPath('MyDocuments'),
    (Join-Path $HOME 'OneDrive\Documents')
) | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -Unique

$profilesToUpdate = @()
foreach ($docs in $docsRoots) {
    foreach ($sub in @('WindowsPowerShell', 'PowerShell')) {
        $profilesToUpdate += (Join-Path $docs "$sub\profile.ps1")
    }
}

$functionBlock = @"
$markerStart
function global:HorizonCli {
    `$__hc = '$destPs1'
    if (-not (Test-Path -LiteralPath `$__hc)) {
        Write-Error "HorizonCli script not found: `$__hc"
        return
    }
    & `$__hc @args
}
$markerEnd
"@

foreach ($p in $profilesToUpdate) {
    $dir = Split-Path -Parent $p
    New-Item -ItemType Directory -Path $dir -Force -ErrorAction SilentlyContinue | Out-Null
    if (-not (Test-Path -LiteralPath $dir)) { continue }

    if (-not (Test-Path -LiteralPath $p)) {
        New-Item -ItemType File -Path $p -Force | Out-Null
    }

    $content = Get-Content -LiteralPath $p -Raw -ErrorAction SilentlyContinue
    if ($null -eq $content) { $content = '' }

    # Idempotent: strip any previous block
    $pattern = [regex]::Escape($markerStart) + '.*?' + [regex]::Escape($markerEnd)
    $content = [regex]::Replace($content, $pattern, '', [System.Text.RegularExpressions.RegexOptions]::Singleline)
    $content = $content.TrimEnd()

    if ($content.Length -gt 0) { $content += "`r`n`r`n" }
    $content += $functionBlock + "`r`n"

    Set-Content -LiteralPath $p -Value $content -Encoding UTF8
    Write-Host "[ OK ] Added HorizonCli function to: $p" -ForegroundColor Green
}