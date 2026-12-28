param(
  [Parameter(Mandatory = $true)][string]$Destination
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

# Pinned, auditable Windows ARM64 binaries. Keep these versions in sync with
# desktop/third_party/README.md and the fork release notes.
$AngleUrl = "https://github.com/jason-yau/angle-prebuilt/releases/download/angle-main-29588/angle-main-29588-win32-arm64.zip"
$AngleSha256 = "50f55a6dfab0dcac88a26739673e949dcf231c64e61f20a62dadbdc671811ed3"
$MpvUrl = "https://github.com/media-kit/libmpv-win32-video-cmake/releases/download/20261123/mpv-dev-aarch64-20261123-git-b0841e8c4d.7z"
$MpvSha256 = "872992724225bc772353546acdc5ff0194f9d9013feb8b1960a7b7c76bbed738"

function Get-CheckedFile {
  param([string]$Url, [string]$Path, [string]$Sha256)
  if (Test-Path -LiteralPath $Path -PathType Leaf) {
    $existing = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($existing -eq $Sha256) {
      Write-Host "==> Reusing verified $(Split-Path -Leaf $Path)"
      return
    }
    Remove-Item -LiteralPath $Path -Force
  }
  Write-Host "==> Downloading $Url"
  & curl.exe -L --fail --retry 3 --silent --show-error -o $Path $Url
  if ($LASTEXITCODE -ne 0) { throw "Download failed: $Url" }
  $actual = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
  if ($actual -ne $Sha256) {
    Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    throw "SHA-256 mismatch for $Url (expected $Sha256, got $actual)"
  }
  Write-Host "==> Verified SHA-256 $actual"
}

$Destination = [System.IO.Path]::GetFullPath($Destination)
New-Item -ItemType Directory -Force -Path $Destination | Out-Null
$Downloads = Join-Path $Destination "_downloads"
New-Item -ItemType Directory -Force -Path $Downloads | Out-Null
$AngleArchive = Join-Path $Downloads "angle-main-29588-win32-arm64.zip"
$MpvArchive = Join-Path $Downloads "mpv-dev-aarch64-20261123-git-b0841e8c4d.7z"
Get-CheckedFile -Url $AngleUrl -Path $AngleArchive -Sha256 $AngleSha256
Get-CheckedFile -Url $MpvUrl -Path $MpvArchive -Sha256 $MpvSha256

$AngleDir = Join-Path $Destination "ANGLE"
$MpvDir = Join-Path $Destination "mpv"

Write-Host "==> Extracting ANGLE (headers, import libraries, ARM64 runtime)"
$AngleTemp = Join-Path $Destination ("_angle_extract_" + [System.Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force -Path $AngleTemp | Out-Null
try {
  Expand-Archive -LiteralPath $AngleArchive -DestinationPath $AngleTemp -Force
  $ExtractedAngle = Join-Path $AngleTemp "angle"
  if (-not (Test-Path -LiteralPath $ExtractedAngle -PathType Container)) {
    throw "Unexpected ANGLE archive layout: missing angle/ directory"
  }
  if (Test-Path -LiteralPath $AngleDir) { Remove-Item -LiteralPath $AngleDir -Recurse -Force }
  Move-Item -LiteralPath $ExtractedAngle -Destination $AngleDir
} finally {
  if (Test-Path -LiteralPath $AngleTemp) { Remove-Item -LiteralPath $AngleTemp -Recurse -Force }
}

Write-Host "==> Extracting libmpv development package"
$SevenZipCandidates = @(
  (Join-Path $env:ProgramFiles "7-Zip\7z.exe"),
  (Join-Path ${env:ProgramFiles(x86)} "7-Zip\7z.exe")
)
$SevenZip = $SevenZipCandidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
if (-not $SevenZip) {
  $SevenZipCmd = Get-Command 7z.exe -ErrorAction SilentlyContinue
  if ($SevenZipCmd) { $SevenZip = $SevenZipCmd.Source }
}
if (-not $SevenZip) { throw "7-Zip (7z.exe) is required to extract libmpv" }
if (Test-Path -LiteralPath $MpvDir) { Remove-Item -LiteralPath $MpvDir -Recurse -Force }
New-Item -ItemType Directory -Force -Path $MpvDir | Out-Null
& $SevenZip x -y "-o$MpvDir" $MpvArchive | Out-Null
if ($LASTEXITCODE -ne 0) { throw "7-Zip failed to extract libmpv ($LASTEXITCODE)" }

# Match the flat include/ layout produced by upstream media_kit's extraction:
# the package archive ships headers under include/mpv, while the plugin code
# includes <client.h>, <render.h> and <render_gl.h> directly.
$MpvIncludeDir = Join-Path $MpvDir "include"
$MpvNestedInclude = Join-Path $MpvIncludeDir "mpv"
if (Test-Path -LiteralPath $MpvNestedInclude -PathType Container) {
  $MpvHeaderStage = Join-Path $MpvDir "_headers_stage"
  if (Test-Path -LiteralPath $MpvHeaderStage) { Remove-Item -LiteralPath $MpvHeaderStage -Recurse -Force }
  Move-Item -LiteralPath $MpvNestedInclude -Destination $MpvHeaderStage
  Remove-Item -LiteralPath $MpvIncludeDir -Recurse -Force
  Move-Item -LiteralPath $MpvHeaderStage -Destination $MpvIncludeDir
}

$Required = @(
  "mpv\libmpv-2.dll",
  "mpv\libmpv.dll.a",
  "mpv\include\client.h",
  "mpv\include\render_gl.h",
  "ANGLE\include\EGL\egl.h",
  "ANGLE\include\GLES2\gl2.h",
  "ANGLE\out\Release\libEGL.dll",
  "ANGLE\out\Release\libGLESv2.dll",
  "ANGLE\out\Release\libEGL.dll.lib",
  "ANGLE\out\Release\libGLESv2.dll.lib",
  "ANGLE\out\Release\d3dcompiler_47.dll"
)
foreach ($Rel in $Required) {
  if (-not (Test-Path -LiteralPath (Join-Path $Destination $Rel) -PathType Leaf)) {
    throw "Staged dependency is incomplete: $Rel"
  }
}
Write-Host "==> Windows ARM64 media dependencies ready at $Destination"
