#Requires -Version 5.1
<#
.SYNOPSIS
    Downloads the offline live-caption models into .\models for bundling into the Windows installer.
    models\silero_vad.onnx, models\sensevoice\{model.int8.onnx,tokens.txt,LICENSE}
#>
$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

$RootDir = Split-Path -Parent $PSScriptRoot
$ModelsDir = Join-Path $RootDir "models"
$CacheDir = if ($env:CALLSPEAK_DOWNLOAD_CACHE) { $env:CALLSPEAK_DOWNLOAD_CACHE } else { Join-Path $RootDir "build\downloads" }

$SvName = "sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2024-07-17"
$SvUrl = "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/$SvName.tar.bz2"
$SvSha = "7d1efa2138a65b0b488df37f8b89e3d91a60676e416f515b952358d83dfd347e"
$VadUrl = "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/silero_vad.onnx"
$VadSha = "9e2449e1087496d8d4caba907f23e0bd3f78d91fa552479bb9c23ac09cbb1fd6"

function Get-Checked([string]$Url, [string]$Sha, [string]$Dest) {
    if ((Test-Path $Dest) -and ((Get-FileHash $Dest -Algorithm SHA256).Hash.ToLower() -eq $Sha)) {
        Write-Host "  cached: $(Split-Path -Leaf $Dest)"
        return
    }
    Write-Host "  downloading: $Url"
    Invoke-WebRequest -Uri $Url -OutFile "$Dest.part" -UseBasicParsing
    $got = (Get-FileHash "$Dest.part" -Algorithm SHA256).Hash.ToLower()
    if ($got -ne $Sha) {
        Remove-Item "$Dest.part" -Force
        throw "Checksum mismatch for $(Split-Path -Leaf $Dest) (got $got)"
    }
    Move-Item "$Dest.part" $Dest -Force
}

New-Item -ItemType Directory -Force -Path $CacheDir, (Join-Path $ModelsDir "sensevoice") | Out-Null

Write-Host "[stt] Silero VAD"
$vadCache = Join-Path $CacheDir "silero_vad.onnx"
Get-Checked $VadUrl $VadSha $vadCache
Copy-Item $vadCache (Join-Path $ModelsDir "silero_vad.onnx") -Force

Write-Host "[stt] SenseVoice (int8)"
$marker = Join-Path $ModelsDir "sensevoice\.sha-$SvSha"
if (-not (Test-Path $marker)) {
    $tarball = Join-Path $CacheDir "$SvName.tar.bz2"
    Get-Checked $SvUrl $SvSha $tarball
    # Windows 10 1803+ ships bsdtar as tar.exe, which handles .tar.bz2
    tar -xjf $tarball -C $CacheDir
    if ($LASTEXITCODE -ne 0) { throw "Failed to extract $tarball" }
    $src = Join-Path $CacheDir $SvName
    $dst = Join-Path $ModelsDir "sensevoice"
    Remove-Item -Recurse -Force $dst -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force -Path $dst | Out-Null
    foreach ($f in "model.int8.onnx", "tokens.txt", "LICENSE") { Copy-Item (Join-Path $src $f) $dst -Force }
    New-Item -ItemType File -Force -Path $marker | Out-Null
    Remove-Item -Recurse -Force $src
} else {
    Write-Host "  already prepared"
}
Write-Host "[stt] Ready: $ModelsDir"
