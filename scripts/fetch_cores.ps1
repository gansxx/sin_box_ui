param(
  [string]$SingBoxVersion = "1.14.12",
  [string]$HevVersion = "2.21.0",
  [string]$WintunVersion = "0.14.1"
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
$TempDir = Join-Path $RepoRoot ".local_test\core_downloads"
New-Item -ItemType Directory -Force -Path $TempDir | Out-Null

$SingBoxBase = "https://github.com/SagerNet/sing-box/releases/download/v$SingBoxVersion"
$HevBase = "https://github.com/heiher/hev-socks5-tunnel/releases/download/$HevVersion"

function Download-File {
  param([string]$Url, [string]$OutFile)
  Write-Host "Downloading $Url ..."
  if (Get-Command curl.exe -ErrorAction SilentlyContinue) {
    & curl.exe -fL --noproxy "*" --retry 3 --retry-delay 2 -o $OutFile $Url
    if ($LASTEXITCODE -eq 0) { return }
    Write-Warning "curl direct failed (exit $LASTEXITCODE), trying Invoke-WebRequest..."
  }
  Invoke-WebRequest -Uri $Url -OutFile $OutFile -UseBasicParsing
}

# 1. Windows sing-box.exe (amd64)
$WinDir = Join-Path $RepoRoot "assets\bin\windows"
New-Item -ItemType Directory -Force -Path $WinDir | Out-Null
$WinZip = Join-Path $TempDir "sing-box-$SingBoxVersion-windows-amd64.zip"
$WinExtract = Join-Path $TempDir "win-extract"
Download-File "$SingBoxBase/sing-box-$SingBoxVersion-windows-amd64.zip" $WinZip
if (Test-Path $WinExtract) { Remove-Item -Recurse -Force $WinExtract }
Expand-Archive -Path $WinZip -DestinationPath $WinExtract -Force
$WinExe = Get-ChildItem -Path $WinExtract -Filter "sing-box.exe" -Recurse | Select-Object -First 1
if (-not $WinExe) { throw "sing-box.exe not found in archive" }
Copy-Item -Force $WinExe.FullName (Join-Path $WinDir "sing-box.exe")
Write-Host "Installed: $(Join-Path $WinDir 'sing-box.exe')"

# 2. Android sing-box binaries packaged as libsingbox.so
$AndroidTargets = @(
  @{ Arch = "arm64"; Abi = "arm64-v8a" },
  @{ Arch = "amd64"; Abi = "x86_64" },
  @{ Arch = "arm";   Abi = "armeabi-v7a" },
  @{ Arch = "386";   Abi = "x86" }
)

foreach ($t in $AndroidTargets) {
  $arch = $t.Arch
  $abi = $t.Abi
  $tarGz = Join-Path $TempDir "sing-box-$SingBoxVersion-android-$arch.tar.gz"
  $extractDir = Join-Path $TempDir "android-$arch"
  $destDir = Join-Path $RepoRoot "android\app\src\main\jniLibs\$abi"
  New-Item -ItemType Directory -Force -Path $destDir | Out-Null
  if (Test-Path $extractDir) { Remove-Item -Recurse -Force $extractDir }
  New-Item -ItemType Directory -Force -Path $extractDir | Out-Null

  Download-File "$SingBoxBase/sing-box-$SingBoxVersion-android-$arch.tar.gz" $tarGz
  & tar.exe -xzf $tarGz -C $extractDir
  if ($LASTEXITCODE -ne 0) { throw "tar failed extracting $tarGz" }

  $bin = Get-ChildItem -Path $extractDir -Filter "sing-box" -File -Recurse | Select-Object -First 1
  if (-not $bin) { throw "sing-box binary not found for android-$arch" }
  Copy-Item -Force $bin.FullName (Join-Path $destDir "libsingbox.so")
  Write-Host "Installed: $(Join-Path $destDir 'libsingbox.so')"
}

# 3. Android hev-socks5-tunnel.aar
$LibsDir = Join-Path $RepoRoot "android\app\libs"
New-Item -ItemType Directory -Force -Path $LibsDir | Out-Null
$HevAar = Join-Path $LibsDir "hev-socks5-tunnel.aar"
Download-File "$HevBase/hev-socks5-tunnel.aar" $HevAar
Write-Host "Installed: $HevAar"

# 4. Windows wintun.dll (amd64) for sing-box TUN mode
$WintunZip = Join-Path $TempDir "wintun-$WintunVersion.zip"
$WintunExtract = Join-Path $TempDir "wintun-extract"
Download-File "https://www.wintun.net/builds/wintun-$WintunVersion.zip" $WintunZip
if (Test-Path $WintunExtract) { Remove-Item -Recurse -Force $WintunExtract }
Expand-Archive -Path $WintunZip -DestinationPath $WintunExtract -Force
$WintunDll = Join-Path $WintunExtract "wintun\bin\amd64\wintun.dll"
if (-not (Test-Path $WintunDll)) {
  $WintunDll = (Get-ChildItem -Path $WintunExtract -Filter "wintun.dll" -Recurse | Where-Object { $_.FullName -match "amd64" } | Select-Object -First 1).FullName
}
if (-not $WintunDll -or -not (Test-Path $WintunDll)) { throw "amd64 wintun.dll not found in archive" }
Copy-Item -Force $WintunDll (Join-Path $WinDir "wintun.dll")
Write-Host "Installed: $(Join-Path $WinDir 'wintun.dll')"

# Cleanup temp downloads
Remove-Item -Recurse -Force $TempDir

Write-Host ""
Write-Host "Verifying Windows sing-box version:"
& (Join-Path $WinDir "sing-box.exe") version
