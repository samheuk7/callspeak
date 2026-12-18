#Requires -Version 5.1
<#
.SYNOPSIS
    Downloads the offline live-caption models into .\models for bundling into the Windows installer.
    models\silero_vad.onnx (Silero VAD) and models\whisper\ggml-small.bin (Whisper, OpenAI).
    Set CALLSPEAK_WHISPER_MODEL to base or large-v3-turbo-q5_0 to pick another Whisper model.
#>
$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

$RootDir = Split-Path -Parent $PSScriptRoot
$ModelsDir = Join-Path $RootDir "models"
$CacheDir = if ($env:CALLSPEAK_DOWNLOAD_CACHE) { $env:CALLSPEAK_DOWNLOAD_CACHE } else { Join-Path $RootDir "build\downloads" }

# Silero VAD v6.2.3 (MIT), straight from the Silero project.
$VadUrl = "https://raw.githubusercontent.com/snakers4/silero-vad/v6.2.3/src/silero_vad/data/silero_vad.onnx"
$VadSha256 = "1a153a22f4509e292a94e67d6f9b85e8deb25b4988682b7e174c65279d8788e3"

# Whisper models (MIT, OpenAI) in ggml format; SHA-1 values from whisper.cpp's models/README.md.
$WhisperBaseUrl = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main"
$WhisperModel = if ($env:CALLSPEAK_WHISPER_MODEL) { $env:CALLSPEAK_WHISPER_MODEL } else { "small" }
$WhisperSha1 = @{
    "small"               = "55356645c2b361a969dfd0ef2c5a50d530afd8d5"
    "base"                = "465707469ff3a37a2b9b8d8f89f2f99de7299dac"
    "large-v3-turbo-q5_0" = "e050f7970618a659205450ad97eb95a18d69c9ee"
}[$WhisperModel]
if (-not $WhisperSha1) { throw "Unknown CALLSPEAK_WHISPER_MODEL: $WhisperModel (use small, base or large-v3-turbo-q5_0)" }
$WhisperFile = "ggml-$WhisperModel.bin"

function Get-Checked([string]$Url, [string]$Algorithm, [string]$Hash, [string]$Dest) {
    if ((Test-Path $Dest) -and ((Get-FileHash $Dest -Algorithm $Algorithm).Hash.ToLower() -eq $Hash)) {
        Write-Host "  cached: $(Split-Path -Leaf $Dest)"
        return
    }
    Write-Host "  downloading: $Url"
    Invoke-WebRequest -Uri $Url -OutFile "$Dest.part" -UseBasicParsing
    $got = (Get-FileHash "$Dest.part" -Algorithm $Algorithm).Hash.ToLower()
    if ($got -ne $Hash) {
        Remove-Item "$Dest.part" -Force
        throw "Checksum mismatch for $(Split-Path -Leaf $Dest) (got $got)"
    }
    Move-Item "$Dest.part" $Dest -Force
}

$WhisperDir = Join-Path $ModelsDir "whisper"
New-Item -ItemType Directory -Force -Path $CacheDir, $WhisperDir | Out-Null

Write-Host "[stt] Silero VAD"
$vadCache = Join-Path $CacheDir "silero_vad.onnx"
Get-Checked $VadUrl "SHA256" $VadSha256 $vadCache
Copy-Item $vadCache (Join-Path $ModelsDir "silero_vad.onnx") -Force

Write-Host "[stt] Whisper $WhisperModel"
$marker = Join-Path $WhisperDir ".sha1-$WhisperSha1"
if ((Test-Path (Join-Path $WhisperDir $WhisperFile)) -and (Test-Path $marker)) {
    Write-Host "  already prepared"
} else {
    $cached = Join-Path $CacheDir $WhisperFile
    Get-Checked "$WhisperBaseUrl/$WhisperFile" "SHA1" $WhisperSha1 $cached
    Copy-Item $cached (Join-Path $WhisperDir $WhisperFile) -Force
    New-Item -ItemType File -Force -Path $marker | Out-Null
}
Write-Host "[stt] Ready: $ModelsDir"
