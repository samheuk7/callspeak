#Requires -Version 5.1
<#
.SYNOPSIS
    CallSpeak One-Step Windows Installer (개발자: 김태범)
.DESCRIPTION
    Installs Python (if missing via winget), sets up CallSpeak in %LOCALAPPDATA%\CallSpeak,
    installs VB-Cable virtual audio driver automatically (unless -SkipVBCable is set),
    and creates a Desktop & Start Menu shortcut.
#>
param(
    [switch]$SkipVBCable
)

$ErrorActionPreference = "Stop"

$RootDir = Split-Path -Parent $PSScriptRoot
$InstallRoot = Join-Path $env:LOCALAPPDATA "CallSpeak"
$VenvDir = Join-Path $InstallRoot "venv"

Write-Host "==================================================" -ForegroundColor Cyan
Write-Host "  CallSpeak Windows 통합 설치기 (개발자: 김태범)" -ForegroundColor Cyan
Write-Host "==================================================" -ForegroundColor Cyan
Write-Host ""

Write-Host "[1/4] Python 3 확인 중..." -ForegroundColor Yellow
$pythonCmd = Get-Command python -ErrorAction SilentlyContinue
if (-not $pythonCmd) {
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        Write-Host "winget으로 Python 3.12를 설치합니다..."
        winget install --id Python.Python.3.12 -e --source winget --accept-package-agreements --accept-source-agreements
        $env:Path = [System.Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [System.Environment]::GetEnvironmentVariable("Path", "User")
    } else {
        throw "Python 3.10+ 및 winget을 찾을 수 없습니다. https://www.python.org/downloads/ 에서 Python을 먼저 설치해 주세요."
    }
}

Write-Host ""
Write-Host "[2/4] CallSpeak 앱 환경 설치 중 ($InstallRoot)..." -ForegroundColor Yellow
New-Item -ItemType Directory -Force -Path $InstallRoot | Out-Null
python -m venv $VenvDir
$VenvPython = Join-Path $VenvDir "Scripts\python.exe"
$VenvPip = Join-Path $VenvDir "Scripts\pip.exe"
$CallSpeakExe = Join-Path $VenvDir "Scripts\callspeak.exe"

& $VenvPython -m pip install --upgrade pip
& $VenvPip install (Join-Path $RootDir "desktop")

Write-Host ""
Write-Host "[3/4] 가상 오디오 드라이버(VB-Cable) 확인 및 설치..." -ForegroundColor Yellow
if ($SkipVBCable) {
    Write-Host "-SkipVBCable 옵션으로 VB-Cable 설치를 건너뜁니다."
} elseif (Get-Command winget -ErrorAction SilentlyContinue) {
    try {
        Write-Host "winget으로 VB-Audio Virtual Cable을 설치합니다 (관리자 권한 창이 뜰 수 있습니다)..."
        winget install --id VB-Audio.Cable -e --source winget --accept-package-agreements --accept-source-agreements
    } catch {
        Write-Warning "VB-Cable 자동 설치에 실패했습니다. https://vb-audio.com/Cable/ 에서 수동 설치할 수 있습니다."
    }
} else {
    Write-Warning "winget이 없어 VB-Cable을 자동 설치하지 못했습니다. https://vb-audio.com/Cable/ 에서 설치해 주세요."
}

Write-Host ""
Write-Host "[4/4] 바탕화면 및 시작 메뉴 바로가기 생성 중..." -ForegroundColor Yellow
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
Write-Host "  설치 완료! 바탕화면 또는 시작 메뉴에서 'CallSpeak'을 실행하세요." -ForegroundColor Green
Write-Host "  - 설정 패널 펼치기/접기: Ctrl + ," -ForegroundColor Green
Write-Host "  - 통화 앱 마이크 선택: CABLE Output (VB-Audio Virtual Cable)" -ForegroundColor Green
Write-Host "==================================================" -ForegroundColor Green
