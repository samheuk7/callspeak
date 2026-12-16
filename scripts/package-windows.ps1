#Requires -Version 5.1
<#
.SYNOPSIS
    CallSpeak Windows Installer Packager (.exe Setup + Portable .zip)
    Developer: 김태범 (TaeBeom Kim)
.DESCRIPTION
    Builds a standalone PyInstaller Windows executable, packages a portable .zip,
    and builds a native Windows Setup .exe installer via Inno Setup (if available).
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
Write-Host " CallSpeak Windows Installer Packager" -ForegroundColor Cyan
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

    # Add concise README into bundle folder
    $ReadmeTxt = @"
============================================================
CallSpeak Windows 설치 및 사용 안내 (Version $Version)
============================================================

1. CallSpeak.exe 를 실행하세요.
2. 통화 앱으로 TTS 음성을 전달하려면 VB-Cable 가상 오디오 드라이버가 필요합니다:
   - 다운로드: https://vb-audio.com/Cable/
   - 또는 PowerShell에서: winget install VB-Audio.VBCable
3. 통화 앱(Zoom/Discord/카카오톡/Teams 등) 오디오 설정에서:
   - 마이크: CABLE Output (VB-Audio Virtual Cable)
   - 스피커: 내 스피커 또는 헤드폰 유지

GitHub : https://github.com/samheuk7/callspeak
Sponsor: https://github.com/sponsors/samheuk7
============================================================
"@
    Set-Content -Path (Join-Path $AppDir "README.txt") -Value $ReadmeTxt -Encoding UTF8

    Write-Host "[2/4] Creating portable ZIP archive..." -ForegroundColor Yellow
    if (Test-Path $ZipPath) { Remove-Item -Force $ZipPath }
    Compress-Archive -Path "$AppDir\*" -DestinationPath $ZipPath -Force

    Write-Host "[3/4] Creating Windows Setup .exe via Inno Setup..." -ForegroundColor Yellow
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
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "$AppDir\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\CallSpeak"; Filename: "{app}\CallSpeak.exe"
Name: "{group}\Uninstall CallSpeak"; Filename: "{uninstallexe}"
Name: "{autodesktop}\CallSpeak"; Filename: "{app}\CallSpeak.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\CallSpeak.exe"; Description: "{cm:LaunchProgram,CallSpeak}"; Flags: nowait postinstall skipifsilent
"@
        # Use UTF-8 with BOM so Inno Setup parses Korean comments/publisher cleanly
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
    Write-Host " SUCCESS: Windows Packages Ready!" -ForegroundColor Green
    Write-Host "==========================================" -ForegroundColor Green
    Get-ChildItem $DistDir -Include "CallSpeak-*-windows-*", "SHA256SUMS-windows.txt" -Recurse | Format-Table Name, Length
} finally {
    Pop-Location
}
