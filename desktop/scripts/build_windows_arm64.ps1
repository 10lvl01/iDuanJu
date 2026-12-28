param(
  [string]$OutDir = "",
  [string]$VersionLabel = "",
  [string]$DepsDir = "",
  [switch]$SkipInstaller
)

$ErrorActionPreference = "Stop"
$Root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
if ([string]::IsNullOrWhiteSpace($OutDir)) { $OutDir = Join-Path $Root "dist-arm64" }
$OutDir = [System.IO.Path]::GetFullPath($OutDir)
if ([string]::IsNullOrWhiteSpace($VersionLabel)) {
  $pubspec = Get-Content -LiteralPath (Join-Path $Root "pubspec.yaml")
  $verLine = $pubspec | Where-Object { $_ -match '^version:\s*(.+)$' } | Select-Object -First 1
  if ($verLine -match '^version:\s*([^+\s]+)') { $VersionLabel = $Matches[1] } else { $VersionLabel = "1.0.0" }
}
$VersionLabel = $VersionLabel.TrimStart("v")
$RustTarget = "aarch64-pc-windows-msvc"

$HostArch = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString()
if ($HostArch -ne "Arm64") {
  throw "This script must run on a Windows ARM64 host (detected $HostArch). Use GitHub windows-11-arm."
}
if ([string]::IsNullOrWhiteSpace($DepsDir)) { $DepsDir = $env:MEDIA_KIT_ARM64_DEPS }
if ([string]::IsNullOrWhiteSpace($DepsDir)) {
  throw "Pass -DepsDir or set MEDIA_KIT_ARM64_DEPS (run prepare_windows_arm64_deps.ps1 first)."
}
$DepsDir = (Resolve-Path -LiteralPath $DepsDir).Path
# CMake writes bundled-library paths into cmake_install.cmake; forward slashes
# are required there because Windows backslashes become invalid escape sequences
# (for example \a in an extracted "...\a\_temp\..." RUNNER_TEMP path).
$env:MEDIA_KIT_ARM64_DEPS = $DepsDir.Replace("\", "/")
foreach ($Rel in @("mpv\libmpv-2.dll", "mpv\libmpv.dll.a", "ANGLE\include\EGL\egl.h", "ANGLE\out\Release\libEGL.dll.lib", "ANGLE\out\Release\libGLESv2.dll.lib")) {
  if (-not (Test-Path -LiteralPath (Join-Path $DepsDir $Rel) -PathType Leaf)) {
    throw "Missing Windows ARM64 dependency: $Rel in $DepsDir"
  }
}

Write-Host "==> [1/5] Building Rust idj_core.dll for $RustTarget"
Push-Location (Join-Path $Root "rust")
try {
  & rustup target add $RustTarget
  if ($LASTEXITCODE -ne 0) { throw "rustup target add failed" }
  & cargo fetch --locked --target $RustTarget
  if ($LASTEXITCODE -ne 0) { throw "cargo fetch failed for $RustTarget" }

  # rquickjs-sys 0.9.0 ships Windows bindings only for x86/x86_64. Windows x64
  # and ARM64 are both little-endian LLP64 ABIs with 64-bit pointers; the
  # generated C signatures and layout constants are architecture-neutral.
  # Materialize the missing target file in Cargo's unpacked registry source
  # before compiling (the registry is never modified on disk outside CI).
  $CargoHome = if ($env:CARGO_HOME) { $env:CARGO_HOME } else { Join-Path $env:USERPROFILE ".cargo" }
  $RegistrySrc = Join-Path $CargoHome "registry\src"
  $QuickJsSys = Get-ChildItem -LiteralPath $RegistrySrc -Recurse -Directory -Filter "rquickjs-sys-0.9.0" | Select-Object -First 1
  if (-not $QuickJsSys) { throw "rquickjs-sys-0.9.0 not found under $RegistrySrc after cargo fetch" }
  $X64Binding = Join-Path $QuickJsSys.FullName "src\bindings\x86_64-pc-windows-msvc.rs"
  $Arm64Binding = Join-Path $QuickJsSys.FullName "src\bindings\aarch64-pc-windows-msvc.rs"
  if (-not (Test-Path -LiteralPath $X64Binding -PathType Leaf)) { throw "Missing rquickjs x64 Windows binding: $X64Binding" }
  if (-not (Test-Path -LiteralPath $Arm64Binding -PathType Leaf)) {
    Copy-Item -LiteralPath $X64Binding -Destination $Arm64Binding
    Write-Host "==> Materialized rquickjs-sys Windows ARM64 bindings from the LLP64 x64 set"
  }
  & cargo test --locked --target $RustTarget
  if ($LASTEXITCODE -ne 0) { throw "cargo test failed for $RustTarget" }
  & cargo build --locked --release --target $RustTarget
  if ($LASTEXITCODE -ne 0) { throw "cargo build failed for $RustTarget" }
} finally { Pop-Location }
$DllSrc = Join-Path $Root "rust\target\$RustTarget\release\idj_core.dll"
if (-not (Test-Path -LiteralPath $DllSrc -PathType Leaf)) { throw "Missing Rust library: $DllSrc" }

Write-Host "==> [2/5] Building Flutter Windows ARM64 release app"
Push-Location $Root
try {
  $env:FLUTTER_HOST_ARCH = "arm64"
  & flutter config --enable-windows-desktop
  if ($LASTEXITCODE -ne 0) { throw "flutter config failed" }
  & flutter pub get
  if ($LASTEXITCODE -ne 0) { throw "flutter pub get failed" }
  $FlutterBuildLog = Join-Path ([System.IO.Path]::GetTempPath()) "iduanju-flutter-arm64-build.log"
  & flutter build windows --release -v *> $FlutterBuildLog
  $FlutterExit = $LASTEXITCODE
  if ($FlutterExit -ne 0) {
    Write-Host "==> flutter build windows --release failed; verbose log tail:"
    Get-Content -LiteralPath $FlutterBuildLog -Tail 160 | ForEach-Object { Write-Host $_ }

    # MSBuild's INSTALL.vcxproj reports only MSB3073; run the generated
    # cmake_install.cmake directly to surface the underlying file error.
    $InstallDir = Join-Path $Root "build\windows\arm64"
    $InstallScript = Join-Path $InstallDir "cmake_install.cmake"
    if (Test-Path -LiteralPath $InstallScript -PathType Leaf) {
      $CmakePath = ""
      $VsWhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
      if (Test-Path -LiteralPath $VsWhere -PathType Leaf) {
        $VsRoot = & $VsWhere -latest -products * -property installationPath | Select-Object -First 1
        if ($VsRoot) {
          $Candidate = Join-Path $VsRoot "Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe"
          if (Test-Path -LiteralPath $Candidate -PathType Leaf) { $CmakePath = $Candidate }
        }
      }
      if (-not $CmakePath) {
        $CmakeCmd = Get-Command cmake.exe -ErrorAction SilentlyContinue
        if ($CmakeCmd) { $CmakePath = $CmakeCmd.Source }
      }
      if ($CmakePath) {
        Write-Host "==> Direct cmake_install.cmake diagnostic:"
        Push-Location $InstallDir
        try {
          & $CmakePath -DBUILD_TYPE=Release -P $InstallScript 2>&1 | ForEach-Object { Write-Host $_ }
          Write-Host "==> Direct cmake_install.cmake exit code: $LASTEXITCODE"
        } finally { Pop-Location }
      }
    }
    throw "flutter build windows --release failed (exit $FlutterExit); verbose log: $FlutterBuildLog"
  }
} finally { Pop-Location }

$ReleaseDir = Join-Path $Root "build\windows\arm64\runner\Release"
$ExePath = Join-Path $ReleaseDir "iduanju_desktop.exe"
if (-not (Test-Path -LiteralPath $ExePath -PathType Leaf)) {
  throw "Expected ARM64 executable not found at $ExePath (did Flutter select x64 instead of arm64?)"
}

function Get-PeMachine([string]$Path) {
  $fs = [System.IO.File]::OpenRead($Path)
  $br = New-Object System.IO.BinaryReader($fs)
  try {
    if ($fs.Length -lt 64) { throw "File too small for PE header: $Path" }
    $fs.Position = 0x3c
    $peOffset = $br.ReadInt32()
    $fs.Position = $peOffset
    $signature = $br.ReadUInt32()
    if ($signature -ne 0x00004550) { throw "Invalid PE signature: $Path" }
    return [int]$br.ReadUInt16()
  } finally { $br.Dispose(); $fs.Dispose() }
}

function Assert-ElfMachine([string]$Path, [int]$Expected) {
  $bytes = New-Object byte[] 20
  $fs = [System.IO.File]::OpenRead($Path)
  try { $count = $fs.Read($bytes, 0, 20) } finally { $fs.Dispose() }
  if ($count -lt 20 -or $bytes[0] -ne 0x7f -or $bytes[1] -ne 0x45 -or $bytes[2] -ne 0x4c -or $bytes[3] -ne 0x46) {
    throw "Not an ELF image: $Path"
  }
  if ($bytes[4] -ne 2 -or $bytes[5] -ne 1) { throw "ELF image is not little-endian 64-bit: $Path" }
  $machine = [BitConverter]::ToUInt16($bytes, 18)
  if ($machine -ne $Expected) { throw "Wrong ELF machine in $Path (0x$($machine.ToString("X4")), expected 0x$($Expected.ToString("X4")))" }
}

Write-Host "==> Staging verified ARM64 MSVC runtime DLLs from Visual Studio"
$VsRoots = @()
$VsWhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
if (Test-Path -LiteralPath $VsWhere -PathType Leaf) {
  $VsRoots += @(& $VsWhere -all -products * -property installationPath 2>$null | Where-Object { $_ })
}
$VsInstallRoot = Join-Path $env:ProgramFiles "Microsoft Visual Studio"
if (Test-Path -LiteralPath $VsInstallRoot -PathType Container) {
  foreach ($YearDir in Get-ChildItem -LiteralPath $VsInstallRoot -Directory -ErrorAction SilentlyContinue) {
    foreach ($EditionDir in Get-ChildItem -LiteralPath $YearDir.FullName -Directory -ErrorAction SilentlyContinue) {
      if (Test-Path -LiteralPath (Join-Path $EditionDir.FullName "VC\Redist") -PathType Container) { $VsRoots += $EditionDir.FullName }
    }
  }
}
# ARM64's VC redist does not ship a native vcruntime140_1.dll; the file in the
# arm64 redist directory is x64 and is not loaded by native ARM64 processes.
# Only the two native runtime DLLs belong in the ARM64 bundle.
$RuntimeNames = @("msvcp140.dll", "vcruntime140.dll")
$CrtSourceDir = $null
foreach ($VsRoot in ($VsRoots | Select-Object -Unique)) {
  $Pattern = Join-Path $VsRoot "VC\Redist\MSVC\*\arm64\Microsoft.VC*.CRT"
  $CrtDir = Get-ChildItem -Path $Pattern -Directory -ErrorAction SilentlyContinue | Sort-Object FullName | Select-Object -Last 1
  if ($CrtDir) {
    $AllValid = $true
    foreach ($RuntimeName in $RuntimeNames) {
      $Candidate = Join-Path $CrtDir.FullName $RuntimeName
      if (-not (Test-Path -LiteralPath $Candidate -PathType Leaf) -or (Get-PeMachine $Candidate) -ne 0xAA64) { $AllValid = $false; break }
    }
    if ($AllValid) { $CrtSourceDir = $CrtDir.FullName; break }
  }
}

if (-not $CrtSourceDir) {
  # windows-11-arm currently ships VS 18 without a complete ARM64 CRT redist
  # directory. Install the official ARM64 runtime (same approach as other
  # Flutter/Rust ARM projects) and package the native DLLs from System32.
  Write-Host "==> No complete ARM64 CRT under Visual Studio; installing official vc_redist.arm64.exe"
  $RedistPath = Join-Path $env:RUNNER_TEMP "vc_redist.arm64.exe"
  $RedistDownloaded = $false
  foreach ($Url in @("https://aka.ms/vs/18/release/vc_redist.arm64.exe", "https://aka.ms/vs/17/release/vc_redist.arm64.exe")) {
    Remove-Item -LiteralPath $RedistPath -Force -ErrorAction SilentlyContinue
    & curl.exe -L --fail --retry 3 --silent --show-error -o $RedistPath $Url
    if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $RedistPath -PathType Leaf)) { $RedistDownloaded = $true; break }
  }
  if (-not $RedistDownloaded) { throw "Could not download the official ARM64 VC redistributable" }

  $ToolsetVersion = $null
  foreach ($VsRoot in ($VsRoots | Select-Object -Unique)) {
    $ToolsetDir = Join-Path $VsRoot "VC\Tools\MSVC"
    if (Test-Path -LiteralPath $ToolsetDir -PathType Container) {
      foreach ($Toolset in Get-ChildItem -LiteralPath $ToolsetDir -Directory -ErrorAction SilentlyContinue) {
        try { $Parsed = [version]$Toolset.Name } catch { continue }
        if (-not $ToolsetVersion -or $Parsed -gt $ToolsetVersion) { $ToolsetVersion = $Parsed }
      }
    }
  }
  if ($ToolsetVersion) {
    $RedistVersion = [version]((Get-Item -LiteralPath $RedistPath).VersionInfo.FileVersion)
    if ($RedistVersion -lt $ToolsetVersion) { throw "Downloaded ARM64 VC redistributable $RedistVersion is older than MSVC toolset $ToolsetVersion" }
  }
  $Proc = Start-Process -FilePath $RedistPath -ArgumentList @("/install", "/quiet", "/norestart") -Wait -PassThru
  if ($Proc.ExitCode -ne 0) { throw "vc_redist.arm64.exe failed with exit code $($Proc.ExitCode)" }
  $CrtSourceDir = Join-Path $env:SystemRoot "System32"
}

Write-Host "==> Staging ARM64 CRT from $CrtSourceDir"
foreach ($RuntimeName in $RuntimeNames) {
  $RuntimeSource = Join-Path $CrtSourceDir $RuntimeName
  if (-not (Test-Path -LiteralPath $RuntimeSource -PathType Leaf)) { throw "Missing runtime DLL: $RuntimeSource" }
  if ((Get-PeMachine $RuntimeSource) -ne 0xAA64) { throw "Runtime DLL is not ARM64: $RuntimeSource" }
  Copy-Item -LiteralPath $RuntimeSource -Destination (Join-Path $ReleaseDir $RuntimeName) -Force
}

Write-Host "==> [3/5] Staging Rust core and validating native architectures"
Copy-Item -LiteralPath $DllSrc -Destination (Join-Path $ReleaseDir "idj_core.dll") -Force
$RequiredFiles = @(
  "iduanju_desktop.exe", "idj_core.dll", "flutter_windows.dll", "libmpv-2.dll",
  "libEGL.dll", "libGLESv2.dll", "d3dcompiler_47.dll",
  "msvcp140.dll", "vcruntime140.dll",
  "data\icudtl.dat", "data\app.so", "data\flutter_assets\AssetManifest.bin"
)
foreach ($Rel in $RequiredFiles) {
  if (-not (Test-Path -LiteralPath (Join-Path $ReleaseDir $Rel) -PathType Leaf)) {
    throw "Portable Windows ARM64 bundle is missing required file: $Rel"
  }
}
$NativeFiles = Get-ChildItem -LiteralPath $ReleaseDir -Recurse -File | Where-Object { $_.Extension -in ".exe", ".dll" }
if ($NativeFiles.Count -eq 0) { throw "No native PE files found in $ReleaseDir" }
foreach ($File in $NativeFiles) {
  $machine = Get-PeMachine $File.FullName
  if ($machine -ne 0xAA64) {
    throw "Non-ARM64 PE in release bundle: $($File.FullName) (machine 0x$($machine.ToString("X4")))"
  }
}
Assert-ElfMachine (Join-Path $ReleaseDir "data\app.so") 183
Write-Host "==> Validated $($NativeFiles.Count) PE files and AOT app.so as ARM64/AArch64"

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$ZipName = "iDuanJu-$VersionLabel-windows-arm64.zip"
$ZipPath = Join-Path $OutDir $ZipName
if (Test-Path -LiteralPath $ZipPath) { Remove-Item -LiteralPath $ZipPath -Force }
Write-Host "==> [4/5] Packaging portable ZIP: $ZipPath"
$StageRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("idj_arm64_zip_" + [System.Guid]::NewGuid().ToString("N"))
$AppFolder = Join-Path $StageRoot "iDuanJu-$VersionLabel-windows-arm64"
New-Item -ItemType Directory -Force -Path $AppFolder | Out-Null
try {
  Copy-Item -Path (Join-Path $ReleaseDir "*") -Destination $AppFolder -Recurse -Force
  Compress-Archive -Path $AppFolder -DestinationPath $ZipPath -CompressionLevel Optimal
} finally {
  if (Test-Path -LiteralPath $StageRoot) { Remove-Item -LiteralPath $StageRoot -Recurse -Force }
}
$ZipHash = (Get-FileHash -LiteralPath $ZipPath -Algorithm SHA256).Hash.ToLowerInvariant()
Set-Content -LiteralPath "$ZipPath.sha256" -Value "$ZipHash  $ZipName" -Encoding Ascii
Write-Host "==> Created portable ZIP (SHA-256 $ZipHash)"

if (-not $SkipInstaller) {
  Write-Host "==> [5/5] Building Windows ARM64 installer EXE (Inno Setup)"
  $IsccCmd = Get-Command iscc.exe -ErrorAction SilentlyContinue
  $IsccPath = if ($IsccCmd) { $IsccCmd.Source } else { "" }
  if (-not $IsccPath) {
    foreach ($Candidate in @(
      (Join-Path ${env:ProgramFiles(x86)} "Inno Setup 6\ISCC.exe"),
      (Join-Path $env:ProgramFiles "Inno Setup 6\ISCC.exe"),
      (Join-Path $env:LOCALAPPDATA "Programs\Inno Setup 6\ISCC.exe")
    )) { if ($Candidate -and (Test-Path -LiteralPath $Candidate -PathType Leaf)) { $IsccPath = $Candidate; break } }
  }
  if (-not $IsccPath) { throw "Inno Setup compiler (ISCC.exe) not found" }
  $InstallerBase = "iDuanJu-$VersionLabel-windows-arm64-setup"
  $InstallerName = "$InstallerBase.exe"
  $InstallerPath = Join-Path $OutDir $InstallerName
  if (Test-Path -LiteralPath $InstallerPath) { Remove-Item -LiteralPath $InstallerPath -Force }
  $InstallerStage = Join-Path ([System.IO.Path]::GetTempPath()) ("idj_arm64_inst_" + [System.Guid]::NewGuid().ToString("N"))
  New-Item -ItemType Directory -Force -Path $InstallerStage | Out-Null
  try {
    Copy-Item -Path (Join-Path $ReleaseDir "*") -Destination $InstallerStage -Recurse -Force
    Set-Content -LiteralPath (Join-Path $InstallerStage ".iduanju-installed") -Value $VersionLabel -Encoding Ascii
    $IssPath = Join-Path $PSScriptRoot "installer.arm64.iss"
    & $IsccPath "/DAppVersion=$VersionLabel" "/DSourceDir=$InstallerStage" "/DOutputDir=$OutDir" "/DOutputBaseName=$InstallerBase" $IssPath
    if ($LASTEXITCODE -ne 0) { throw "ISCC.exe failed with exit code $LASTEXITCODE" }
  } finally {
    if (Test-Path -LiteralPath $InstallerStage) { Remove-Item -LiteralPath $InstallerStage -Recurse -Force }
  }
  if (-not (Test-Path -LiteralPath $InstallerPath -PathType Leaf)) { throw "Expected installer not found: $InstallerPath" }
  $InstallerHash = (Get-FileHash -LiteralPath $InstallerPath -Algorithm SHA256).Hash.ToLowerInvariant()
  Set-Content -LiteralPath "$InstallerPath.sha256" -Value "$InstallerHash  $InstallerName" -Encoding Ascii
  Write-Host "==> Created installer (SHA-256 $InstallerHash)"
  $SumLines = @("$ZipHash  $ZipName", "$InstallerHash  $InstallerName")
  Set-Content -LiteralPath (Join-Path $OutDir "SHA256SUMS-windows-arm64.txt") -Value $SumLines -Encoding Ascii
}
Write-Host "==> Windows ARM64 build complete: $OutDir"
