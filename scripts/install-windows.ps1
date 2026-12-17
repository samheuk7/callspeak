#Requires -Version 5.1
<#
.SYNOPSIS
    CallSpeak One-Step Windows Installer (개발자: 김태범 / TaeBeom Kim)
.DESCRIPTION
    Lets the user choose Korean or English at install time, installs Python (via winget if missing),
    installs CallSpeak, checks for the VB-CABLE virtual audio driver and opens its official download page if missing (unless -SkipVBCable is set),
    and creates Desktop & Start Menu shortcuts.
#>
param(
    [switch]$SkipVBCable,
    [ValidateSet("", "ko", "en")]
    [string]$Lang = ""
)

$ErrorActionPreference = "Stop"

$RootDir = Split-Path -Parent $PSScriptRoot
$InstallRoot = Join-Path $env:LOCALAPPDATA "CallSpeak"
$ConfigDir = Join-Path $env:APPDATA "CallSpeak"
$VenvDir = Join-Path $InstallRoot "venv"

Write-Host "==================================================" -ForegroundColor Cyan
Write-Host "  CallSpeak Windows Installer / 통합 설치기" -ForegroundColor Cyan
Write-Host "  Developer: 김태범 (TaeBeom Kim)" -ForegroundColor Cyan
Write-Host "==================================================" -ForegroundColor Cyan
Write-Host ""

if (-not $Lang) {
    Write-Host "Select app language / 설치 언어를 선택하세요:"
    Write-Host "  1) 한국어 (Korean) [Default]"
    Write-Host "  2) English"
    $choice = Read-Host "Choice [1/2]"
    if ($choice -match "^(2|en|english)$") {
        $Lang = "en"
    } else {
        $Lang = "ko"
    }
}
Write-Host "-> Language: $Lang" -ForegroundColor Green
Write-Host ""

Write-Host "[1/4] Checking Python 3..." -ForegroundColor Yellow
$pythonCmd = Get-Command python -ErrorAction SilentlyContinue
if (-not $pythonCmd) {
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        Write-Host "Installing Python 3.12 via winget..."
        winget install --id Python.Python.3.12 -e --source winget
        $env:Path = [System.Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [System.Environment]::GetEnvironmentVariable("Path", "User")
    } else {
        throw "Python 3.10+ and winget were not found. Please install Python from https://www.python.org/downloads/."
    }
}

Write-Host ""
Write-Host "[2/4] Installing CallSpeak environment ($InstallRoot)..." -ForegroundColor Yellow
New-Item -ItemType Directory -Force -Path $InstallRoot, $ConfigDir | Out-Null
python -m venv $VenvDir
$VenvPython = Join-Path $VenvDir "Scripts\python.exe"
$VenvPip = Join-Path $VenvDir "Scripts\pip.exe"
$CallSpeakExe = Join-Path $VenvDir "Scripts\callspeak.exe"

& $VenvPython -m pip install --upgrade pip
& $VenvPip install (Join-Path $RootDir "desktop")

# Persist initial chosen language into settings.json
$SettingsPath = Join-Path $ConfigDir "settings.json"
$SettingsObj = @{}
if (Test-Path $SettingsPath) {
    try { $SettingsObj = Get-Content $SettingsPath -Raw | ConvertFrom-Json -AsHashtable } catch { $SettingsObj = @{} }
}
$SettingsObj["app_language"] = $Lang
$SettingsObj | ConvertTo-Json -Depth 4 | Set-Content -Path $SettingsPath -Encoding UTF8

Write-Host ""
Write-Host "[3/4] Checking VB-CABLE virtual audio driver..." -ForegroundColor Yellow
if ($SkipVBCable) {
    Write-Host "-SkipVBCable set; skipping VB-Cable installation."
} elseif (Get-CimInstance Win32_SoundDevice -ErrorAction SilentlyContinue | Where-Object { $_.Name -match "VB-Audio|CABLE" }) {
    Write-Host "VB-CABLE is already installed."
} else {
    # Not downloaded or installed automatically: the user installs it from the official site
    # and accepts VB-Audio's license there.
    Write-Warning "VB-CABLE is not installed. Opening the official download page: https://vb-audio.com/Cable/"
    Write-Host "Download the Driver Pack, extract it, run VBCABLE_Setup_x64.exe as administrator, then reboot."
    Start-Process "https://vb-audio.com/Cable/"
}

Write-Host ""
Write-Host "[4/4] Creating Desktop and Start Menu shortcuts..." -ForegroundColor Yellow
$WshShell = New-Object -ComObject WScript.Shell
$Shortcuts = @(
    (Join-Path ([Environment]::GetFolderPath("Desktop")) "CallSpeak.lnk"),
    (Join-Path ([Environment]::GetFolderPath("Programs")) "CallSpeak.lnk")
)
foreach ($lnkPath in $Shortcuts) {
    $Shortcut = $WshShell.CreateShortcut($lnkPath)
    $Shortcut.TargetPath = $CallSpeakExe
    $Shortcut.WorkingDirectory = $InstallRoot
    $Shortcut.Description = "CallSpeak - Offline TTS for Phone & Video Calls"
    $Shortcut.Save()
}

Write-Host ""
Write-Host "==================================================" -ForegroundColor Green
Write-Host "  Installation Complete! Launch 'CallSpeak' from Desktop or Start Menu." -ForegroundColor Green
Write-Host "  - Toggle Settings: Ctrl + ," -ForegroundColor Green
Write-Host "  - Call App Microphone: CABLE Output (VB-Audio Virtual Cable)" -ForegroundColor Green
Write-Host "==================================================" -ForegroundColor Green
