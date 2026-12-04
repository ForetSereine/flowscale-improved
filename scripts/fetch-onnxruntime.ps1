# Downloads the official prebuilt ONNX Runtime for Windows x64 into _deps\
# and prints the directory to pass to CMake as ONNXRUNTIME_ROOT_DIR.
#   powershell -ExecutionPolicy Bypass -File scripts\fetch-onnxruntime.ps1 [-Version latest|1.x.y] [-ResolveOnly]
#
# Source: Microsoft's official NuGet package Microsoft.ML.OnnxRuntime. (The
# github.com/microsoft/onnxruntime repository, and with it the release zips,
# has been unavailable since November 2026: every release URL returns 404.)
# The package is checked against the SHA-512 that nuget.org publishes for it,
# then laid out as <root>\include and <root>\lib (import library + DLLs), the
# layout CMakeLists.txt expects.
# -ResolveOnly only resolves "latest" to a version number (written to
# GITHUB_ENV / GITHUB_OUTPUT in Actions) so the workflow can key its cache on it.
param(
    [string]$Version = "latest",
    [switch]$ResolveOnly
)

$ErrorActionPreference = "Stop"
$ProgressPreference = 'SilentlyContinue'   # Invoke-WebRequest is ~10x faster without the progress bar

$id   = 'microsoft.ml.onnxruntime'
$feed = 'https://api.nuget.org/v3-flatcontainer'

if ($Version -eq 'latest') {
    $index  = Invoke-RestMethod -Uri "$feed/$id/index.json"
    $stable = @($index.versions | Where-Object { $_ -notmatch '-' })
    if ($stable.Count -eq 0) { Write-Error "No stable $id version found on nuget.org" }
    $Version = $stable[-1]
}
Write-Host "ONNX Runtime $Version (NuGet $id)"

if ($ResolveOnly) {
    if ($env:GITHUB_ENV)    { Add-Content -Path $env:GITHUB_ENV    -Value "ORT_VERSION=$Version" }
    if ($env:GITHUB_OUTPUT) { Add-Content -Path $env:GITHUB_OUTPUT -Value "version=$Version" }
    Write-Host $Version
    exit 0
}

$depsDir = Join-Path (Split-Path -Parent $PSScriptRoot) "_deps"
$root    = Join-Path $depsDir "onnxruntime-win-x64-$Version"
if ((Test-Path (Join-Path $root "include\onnxruntime_cxx_api.h")) -and
    (Test-Path (Join-Path $root "lib\onnxruntime.lib"))) {
    Write-Host "ONNX Runtime $Version already present -> $root" -ForegroundColor Green
    Write-Host $root
    exit 0
}
New-Item -ItemType Directory -Force -Path $depsDir | Out-Null

$pkg = Join-Path $depsDir "$id.$Version.zip"   # a .nupkg is a zip
Invoke-WebRequest -Uri "$feed/$id/$Version/$id.$Version.nupkg" -OutFile $pkg

# Integrity: compare with the SHA-512 recorded in the nuget.org catalog.
$reg     = Invoke-RestMethod -Uri "https://api.nuget.org/v3/registration5-semver1/$id/$Version.json"
$catalog = Invoke-RestMethod -Uri $reg.catalogEntry
$actual  = [Convert]::ToBase64String([Convert]::FromHexString((Get-FileHash $pkg -Algorithm SHA512).Hash))
if ($catalog.packageHashAlgorithm -ne 'SHA512' -or $actual -ne $catalog.packageHash) {
    Write-Error "Package hash mismatch: $actual (nuget.org: $($catalog.packageHashAlgorithm) $($catalog.packageHash))"
}
Write-Host "SHA-512 OK"

$tmp = Join-Path $depsDir "ort-nupkg-$Version"
if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
Expand-Archive -Path $pkg -DestinationPath $tmp -Force
if (Test-Path $root) { Remove-Item -Recurse -Force $root }
New-Item -ItemType Directory -Force -Path (Join-Path $root "include"), (Join-Path $root "lib") | Out-Null
Copy-Item (Join-Path $tmp "build\native\include\*")     (Join-Path $root "include") -Recurse
Copy-Item (Join-Path $tmp "runtimes\win-x64\native\*")  (Join-Path $root "lib")
Remove-Item -Recurse -Force $tmp
Remove-Item -Force $pkg

foreach ($f in "include\onnxruntime_cxx_api.h", "lib\onnxruntime.lib", "lib\onnxruntime.dll") {
    if (-not (Test-Path (Join-Path $root $f))) { Write-Error "Unexpected package layout: $root\$f not found" }
}
Write-Host "ONNX Runtime $Version ready -> $root" -ForegroundColor Green
Write-Host "Configure with:  cmake -B build -DFLOWSCALE_WITH_NEURAL=ON -DONNXRUNTIME_ROOT_DIR=`"$root`" ..."
Write-Host $root
