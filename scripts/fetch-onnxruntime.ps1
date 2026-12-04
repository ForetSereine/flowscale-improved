# Downloads the official prebuilt ONNX Runtime for Windows x64 into _deps\
# and prints the directory to pass to CMake as ONNXRUNTIME_ROOT_DIR.
#   powershell -ExecutionPolicy Bypass -File scripts\fetch-onnxruntime.ps1 [-Version latest|1.x.y] [-ResolveOnly]
#
# The version and download URL come from the GitHub API, so the script never
# asks for a file that does not exist: "latest" picks the newest stable release
# that actually publishes onnxruntime-win-x64-<version>.zip. The SHA-256 is
# checked against the digest GitHub reports for that asset.
# -ResolveOnly only resolves the version (written to GITHUB_ENV / GITHUB_OUTPUT
# in Actions) so the workflow can key its cache on it.
#
# Why not the vcpkg port? The port compiles ORT from source (protobuf, abseil,
# onnx ...) which takes hours; the official zip links identically.
param(
    [string]$Version = "latest",
    [switch]$ResolveOnly
)

$ErrorActionPreference = "Stop"
$ProgressPreference = 'SilentlyContinue'   # Invoke-WebRequest is ~10x faster without the progress bar

function Resolve-OrtAsset([string]$requested) {
    $headers = @{ 'User-Agent' = 'flowscale-build'; 'Accept' = 'application/vnd.github+json' }
    if ($env:GITHUB_TOKEN) { $headers['Authorization'] = "Bearer $env:GITHUB_TOKEN" }
    $api = 'https://api.github.com/repos/microsoft/onnxruntime/releases'
    if ($requested -eq 'latest') { $releases = @(Invoke-RestMethod -Headers $headers -Uri "$api`?per_page=30") }
    else                         { $releases = @(Invoke-RestMethod -Headers $headers -Uri "$api/tags/v$requested") }
    foreach ($r in $releases) {
        if ($r.draft -or $r.prerelease) { continue }
        foreach ($a in $r.assets) {
            if ($a.name -match '^onnxruntime-win-x64-(\d+\.\d+\.\d+)\.zip$') {
                return [pscustomobject]@{ Version = $Matches[1]; Url = $a.browser_download_url; Digest = $a.digest }
            }
        }
    }
    throw "No onnxruntime-win-x64-<version>.zip asset found on GitHub (requested: $requested)"
}

$depsDir = Join-Path (Split-Path -Parent $PSScriptRoot) "_deps"

# Already extracted (e.g. restored from the Actions cache): nothing to do.
if ($Version -ne 'latest') {
    $root = Join-Path $depsDir "onnxruntime-win-x64-$Version"
    if (-not $ResolveOnly -and (Test-Path (Join-Path $root "include\onnxruntime_cxx_api.h"))) {
        Write-Host "ONNX Runtime $Version already present -> $root" -ForegroundColor Green
        Write-Host $root
        exit 0
    }
}

$asset = Resolve-OrtAsset $Version
$Version = $asset.Version
Write-Host "ONNX Runtime $Version -> $($asset.Url)"

if ($ResolveOnly) {
    if ($env:GITHUB_ENV)    { Add-Content -Path $env:GITHUB_ENV    -Value "ORT_VERSION=$Version" }
    if ($env:GITHUB_OUTPUT) { Add-Content -Path $env:GITHUB_OUTPUT -Value "version=$Version" }
    Write-Host $Version
    exit 0
}

$root = Join-Path $depsDir "onnxruntime-win-x64-$Version"
$zip  = Join-Path $depsDir "onnxruntime-win-x64-$Version.zip"
New-Item -ItemType Directory -Force -Path $depsDir | Out-Null
Invoke-WebRequest -Uri $asset.Url -OutFile $zip

$sha = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLowerInvariant()
if ($asset.Digest -and $asset.Digest -match '^sha256:([0-9a-fA-F]{64})$') {
    if ($sha -ne $Matches[1].ToLowerInvariant()) { Write-Error "SHA-256 mismatch: $sha (GitHub reports $($Matches[1]))" }
    Write-Host "SHA-256 OK ($sha)"
} else {
    Write-Warning "GitHub reported no digest for this asset; SHA-256 is $sha"
}

Expand-Archive -Path $zip -DestinationPath $depsDir -Force
Remove-Item -Force $zip
if (-not (Test-Path (Join-Path $root "include\onnxruntime_cxx_api.h"))) {
    Write-Error "Unexpected archive layout: $root\include\onnxruntime_cxx_api.h not found"
}
Write-Host "ONNX Runtime $Version ready -> $root" -ForegroundColor Green
Write-Host "Configure with:  cmake -B build -DFLOWSCALE_WITH_NEURAL=ON -DONNXRUNTIME_ROOT_DIR=`"$root`" ..."
Write-Host $root
