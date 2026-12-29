param(
  [Parameter(Mandatory = $true)]
  [string]$SourcePng
)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing

$RepoRoot = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path $SourcePng)) {
  throw "Source PNG not found: $SourcePng"
}

$Src = [System.Drawing.Bitmap]::FromFile((Resolve-Path $SourcePng).Path)

function Save-ResizedPng {
  param(
    [System.Drawing.Image]$Image,
    [int]$Size,
    [string]$OutPath,
    [double]$ContentScale = 1.0,
    [switch]$TransparentPad
  )
  $dir = Split-Path -Parent $OutPath
  if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }

  $bmp = New-Object System.Drawing.Bitmap($Size, $Size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
  $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
  $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
  $g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality

  if ($TransparentPad) {
    $g.Clear([System.Drawing.Color]::Transparent)
  } else {
    $g.Clear([System.Drawing.Color]::FromArgb(255, 11, 17, 32))
  }

  $drawSize = [int][Math]::Round($Size * $ContentScale)
  $offset = [int][Math]::Round(($Size - $drawSize) / 2.0)
  $g.DrawImage($Image, $offset, $offset, $drawSize, $drawSize)
  $g.Dispose()
  $bmp.Save($OutPath, [System.Drawing.Imaging.ImageFormat]::Png)
  $bmp.Dispose()
  Write-Host "Wrote $OutPath (${Size}x${Size})"
}

function Get-ResizedPngBytes {
  param([System.Drawing.Image]$Image, [int]$Size)
  $bmp = New-Object System.Drawing.Bitmap($Size, $Size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
  $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
  $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
  $g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
  $g.Clear([System.Drawing.Color]::Transparent)
  $g.DrawImage($Image, 0, 0, $Size, $Size)
  $g.Dispose()

  $ms = New-Object System.IO.MemoryStream
  $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
  $bmp.Dispose()
  $bytes = $ms.ToArray()
  $ms.Dispose()
  return ,$bytes
}

# 1. Flutter UI asset (512x512)
Save-ResizedPng -Image $Src -Size 512 -OutPath (Join-Path $RepoRoot "assets\images\app_icon.png")

# 2. Windows multi-frame ICO (16, 24, 32, 48, 64, 128, 256) with PNG-encoded frames
$icoPath = Join-Path $RepoRoot "windows\runner\resources\app_icon.ico"
$icoSizes = @(16, 24, 32, 48, 64, 128, 256)
$frames = @()
foreach ($sz in $icoSizes) {
  $frames += ,@{ Size = $sz; Bytes = (Get-ResizedPngBytes -Image $Src -Size $sz) }
}

$fs = [System.IO.File]::Open($icoPath, [System.IO.FileMode]::Create)
$bw = New-Object System.IO.BinaryWriter($fs)
# ICONDIR header
$bw.Write([UInt16]0) # reserved
$bw.Write([UInt16]1) # type: icon
$bw.Write([UInt16]$frames.Count)

$offset = 6 + (16 * $frames.Count)
foreach ($f in $frames) {
  $dim = if ($f.Size -ge 256) { [byte]0 } else { [byte]$f.Size }
  $bw.Write($dim)              # width
  $bw.Write($dim)              # height
  $bw.Write([byte]0)           # color count
  $bw.Write([byte]0)           # reserved
  $bw.Write([UInt16]1)         # planes
  $bw.Write([UInt16]32)        # bit count
  $bw.Write([UInt32]$f.Bytes.Length)
  $bw.Write([UInt32]$offset)
  $offset += $f.Bytes.Length
}
foreach ($f in $frames) {
  $bw.Write([byte[]]$f.Bytes)
}
$bw.Flush()
$bw.Close()
$fs.Close()
Write-Host "Wrote $icoPath (frames: $($icoSizes -join ', '))"

# 3. Android legacy mipmap launcher icons
$legacyMap = @{
  "mipmap-mdpi"    = 48
  "mipmap-hdpi"    = 72
  "mipmap-xhdpi"   = 96
  "mipmap-xxhdpi"  = 144
  "mipmap-xxxhdpi" = 192
}
foreach ($kv in $legacyMap.GetEnumerator()) {
  $out = Join-Path $RepoRoot "android\app\src\main\res\$($kv.Key)\ic_launcher.png"
  Save-ResizedPng -Image $Src -Size $kv.Value -OutPath $out
}

# 4. Android adaptive foreground icons (108dp canvas with centered artwork)
$fgMap = @{
  "mipmap-mdpi"    = 108
  "mipmap-hdpi"    = 162
  "mipmap-xhdpi"   = 216
  "mipmap-xxhdpi"  = 324
  "mipmap-xxxhdpi" = 432
}
foreach ($kv in $fgMap.GetEnumerator()) {
  $out = Join-Path $RepoRoot "android\app\src\main\res\$($kv.Key)\ic_launcher_foreground.png"
  Save-ResizedPng -Image $Src -Size $kv.Value -OutPath $out -ContentScale 0.72
}

$Src.Dispose()
Write-Host "All icons generated successfully."
