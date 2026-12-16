#Requires -Version 5.1
<#
.SYNOPSIS
    CallSpeak Windows All-in-One Installer Packager (.exe Setup with Auto VB-Cable + Portable .zip)
    Developer: 김태범 (TaeBeom Kim)
.DESCRIPTION
    Builds a standalone PyInstaller Windows executable, bundles an automatic VB-Cable helper,
    packages a portable .zip, and builds a native Windows Setup .exe installer via Inno Setup
    that automatically installs VB-Cable alongside CallSpeak in one wizard.
#>
param(
    [string]$Version = "1.0.0",
    [switch]$SkipBuild
)

$ErrorActionPreference = "Stop"

$RootDir = Split-Path -Parent $PSScriptRoot
$DistDir = Join-Path $RootDir "dist"
$AppDir = Join-Path $DistDir "CallSpeak"
$ZipPath = Join-Path $DistDir "CallSpeak-$Version-windows-x64-portable.zip"
$SetupBaseName = "CallSpeak-$Version-windows-x64-setup"
$SetupExePath = Join-Path $DistDir "$SetupBaseName.exe"
$SumsPath = Join-Path $DistDir "SHA256SUMS-windows.txt"

Write-Host "==========================================" -ForegroundColor Cyan
Write-Host " CallSpeak Windows All-in-One Packager" -ForegroundColor Cyan
Write-Host " Version: $Version | Arch: x64" -ForegroundColor Cyan
Write-Host "==========================================" -ForegroundColor Cyan

Push-Location $RootDir
try {
    if (-not $SkipBuild -or -not (Test-Path (Join-Path $AppDir "CallSpeak.exe"))) {
        Write-Host "[1/4] Building standalone CallSpeak.exe with PyInstaller..." -ForegroundColor Yellow
        python -m pip install --upgrade pip
        pip install -r (Join-Path $RootDir "desktop\requirements.txt") pyinstaller
        pyinstaller --noconfirm --clean --windowed --name CallSpeak --paths desktop desktop\callspeak\__main__.py
    } else {
        Write-Host "[1/4] Using existing build in $AppDir" -ForegroundColor Yellow
    }

    if (-not (Test-Path (Join-Path $AppDir "CallSpeak.exe"))) {
        throw "CallSpeak.exe not found at $AppDir"
    }

    # Bundle 1-click automatic VB-Cable installer helper script (used by Inno Setup & portable users)
    $InstallVBCablePs1 = @'
$ErrorActionPreference = "Continue"

Write-Host "Checking VB-Cable virtual audio driver..."
$existing = Get-CimInstance Win32_SoundDevice -ErrorAction SilentlyContinue | Where-Object { $_.Name -match "VB-Audio|CABLE" }
if ($existing) {
    Write-Host "VB-Cable is already installed. Skipping."
    exit 0
}

# 1) Try official winget package first
if (Get-Command winget -ErrorAction SilentlyContinue) {
    Write-Host "Installing VB-Cable via winget..."
    winget install --id VB-Audio.VBCable -e --source winget --accept-package-agreements --accept-source-agreements
    if ($LASTEXITCODE -eq 0) {
        Write-Host "VB-Cable installed via winget."
        exit 0
    }
}

# 2) Fallback: download official VB-Cable Driver Pack and launch installer
try {
    $tmpZip = Join-Path $env:TEMP "VBCABLE_Driver_Pack.zip"
    $tmpDir = Join-Path $env:TEMP "VBCABLE_Driver_Pack"
    if (Test-Path $tmpDir) { Remove-Item -Recurse -Force $tmpDir }
    Write-Host "Downloading official VB-Cable driver..."
    Invoke-WebRequest -Uri "https://download.vb-audio.com/Download_CABLE/VBCABLE_Driver_Pack43.zip" -OutFile $tmpZip -UseBasicParsing -TimeoutSec 45
    Expand-Archive -Path $tmpZip -DestinationPath $tmpDir -Force
    $setupExe = Join-Path $tmpDir "VBCABLE_Setup_x64.exe"
    if (-not (Test-Path $setupExe)) {
        $setupExe = Get-ChildItem -Path $tmpDir -Filter "*Setup_x64.exe" -Recurse | Select-Object -First 1 -ExpandProperty FullName
    }
    if ($setupExe -and (Test-Path $setupExe)) {
        Write-Host "Launching VB-Cable driver installer (UAC prompt may appear)..."
        Start-Process -FilePath $setupExe -Verb RunAs -Wait
    }
} catch {
    Write-Warning "VB-Cable auto-install skipped: $_"
}
exit 0
'@
    Set-Content -Path (Join-Path $AppDir "install-vbcable.ps1") -Value $InstallVBCablePs1 -Encoding UTF8

    $InstallVBCableBat = @'
@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install-vbcable.ps1"
pause
'@
    Set-Content -Path (Join-Path $AppDir "install-vbcable.bat") -Value $InstallVBCableBat -Encoding ASCII

    # Add concise README into bundle folder
    $ReadmeTxt = @"
============================================================
CallSpeak Windows 올인원 설치 및 사용 안내 (Version $Version)
============================================================

1. 설치 마법사(CallSpeak-$Version-windows-x64-setup.exe)로 설치하면
   CallSpeak 앱과 통화용 가상 마이크(VB-Cable)가 한 번에 자동 설치됩니다.
2. 포터블(.zip) 사용 시 VB-Cable이 없다면 동봉된 'install-vbcable.bat'을
   더블클릭하면 자동으로 설치됩니다.
3. 통화 앱(Zoom/Discord/카카오톡/Teams 등) 오디오 설정에서:
   - 마이크: CABLE Output (VB-Audio Virtual Cable)
   - 스피커: 내 스피커 또는 헤드폰 유지

GitHub : https://github.com/samheuk7/callspeak
Sponsor: https://github.com/sponsors/samheuk7
Coffee : https://buymeacoffee.com/sanbeom
============================================================
"@
    Set-Content -Path (Join-Path $AppDir "README.txt") -Value $ReadmeTxt -Encoding UTF8

    Write-Host "[2/4] Creating portable ZIP archive..." -ForegroundColor Yellow
    if (Test-Path $ZipPath) { Remove-Item -Force $ZipPath }
    Compress-Archive -Path "$AppDir\*" -DestinationPath $ZipPath -Force

    Write-Host "[3/4] Creating All-in-One Windows Setup .exe via Inno Setup..." -ForegroundColor Yellow
    $isccCmd = Get-Command iscc -ErrorAction SilentlyContinue
    $isccPath = if ($isccCmd) { $isccCmd.Source } else { $null }
    if (-not $isccPath) {
        $candidates = @(
            "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
            "${env:ProgramFiles}\Inno Setup 6\ISCC.exe"
        )
        foreach ($c in $candidates) {
            if (Test-Path $c) { $isccPath = $c; break }
        }
    }

    if ($isccPath) {
        $IssPath = Join-Path $RootDir "build\CallSpeak.iss"
        New-Item -ItemType Directory -Force -Path (Join-Path $RootDir "build") | Out-Null
        $IssContent = @"
[Setup]
AppId={{8F96D4B2-1E7C-4D32-9C7A-7E52A8B4F109}
AppName=CallSpeak
AppVersion=$Version
AppPublisher=TaeBeom Kim (김태범)
AppPublisherURL=https://github.com/samheuk7/callspeak
DefaultDirName={localappdata}\Programs\CallSpeak
DefaultGroupName=CallSpeak
OutputDir=$DistDir
OutputBaseFilename=$SetupBaseName
Compression=lzma
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=lowest

[Languages]
Name: "korean"; MessagesFile: "compiler:Languages\Korean.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "vbcable"; Description: "VB-Cable 가상 오디오 드라이버 자동 설치 / Auto-install VB-Cable Virtual Mic (Recommended)"; GroupDescription: "추가 구성 요소 / Components:"
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "$AppDir\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\CallSpeak"; Filename: "{app}\CallSpeak.exe"
Name: "{group}\Install VB-Cable Driver"; Filename: "{app}\install-vbcable.bat"
Name: "{group}\Uninstall CallSpeak"; Filename: "{uninstallexe}"
Name: "{autodesktop}\CallSpeak"; Filename: "{app}\CallSpeak.exe"; Tasks: desktopicon

[Run]
Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\install-vbcable.ps1"""; StatusMsg: "VB-Cable 가상 오디오 드라이버 설치 확인 중..."; Tasks: vbcable; Flags: runhidden waituntilterminated
Filename: "{app}\CallSpeak.exe"; Description: "{cm:LaunchProgram,CallSpeak}"; Flags: nowait postinstall skipifsilent
"@
        $utf8Bom = New-Object System.Text.UTF8Encoding $true
        [System.IO.File]::WriteAllText($IssPath, $IssContent, $utf8Bom)

        & $isccPath $IssPath
    } else {
        Write-Host "WARNING: Inno Setup (ISCC.exe) not found; skipping .exe installer (portable .zip created)." -ForegroundColor Yellow
    }

    Write-Host "[4/4] Generating SHA-256 checksums..." -ForegroundColor Yellow
    $hashLines = @()
    foreach ($artifact in @($SetupExePath, $ZipPath)) {
        if (Test-Path $artifact) {
            $h = (Get-FileHash -Path $artifact -Algorithm SHA256).Hash.ToLowerInvariant()
            $hashLines += "$h  $(Split-Path -Leaf $artifact)"
        }
    }
    Set-Content -Path $SumsPath -Value ($hashLines -join "`n") -Encoding UTF8

    Write-Host ""
    Write-Host "==========================================" -ForegroundColor Green
    Write-Host " SUCCESS: Windows All-in-One Packages Ready!" -ForegroundColor Green
    Write-Host "==========================================" -ForegroundColor Green
    Get-ChildItem $DistDir -Include "CallSpeak-*-windows-*", "SHA256SUMS-windows.txt" -Recurse | Format-Table Name, Length
} finally {
    Pop-Location
}
