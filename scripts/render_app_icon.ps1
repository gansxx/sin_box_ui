$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing

$RepoRoot = Split-Path -Parent $PSScriptRoot
$TempDir = Join-Path $RepoRoot ".local_test"
if (-not (Test-Path $TempDir)) { New-Item -ItemType Directory -Force -Path $TempDir | Out-Null }
$MasterPng = Join-Path $TempDir "master_icon_1024.png"

$S = 1024
$bmp = New-Object System.Drawing.Bitmap($S, $S, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
$g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
$g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
$g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality

function Pt([double]$x, [double]$y) {
  return New-Object System.Drawing.PointF([float]$x, [float]$y)
}

function HexPoints([double]$cx, [double]$cy, [double]$r) {
  $pts = New-Object 'System.Drawing.PointF[]' 6
  for ($i = 0; $i -lt 6; $i++) {
    $ang = ([Math]::PI / 180.0) * (60 * $i - 90)
    $pts[$i] = Pt ($cx + $r * [Math]::Cos($ang)) ($cy + $r * [Math]::Sin($ang))
  }
  return ,$pts
}

# 1. Edge-to-edge deep midnight navy background (#0B1120) with subtle radial glow
$bgBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 11, 17, 32))
$g.FillRectangle($bgBrush, 0, 0, $S, $S)

$glowPath = New-Object System.Drawing.Drawing2D.GraphicsPath
$glowPath.AddEllipse(112, 112, 800, 800)
$glowBrush = New-Object System.Drawing.Drawing2D.PathGradientBrush($glowPath)
$glowBrush.CenterColor = [System.Drawing.Color]::FromArgb(72, 16, 185, 129)
$glowBrush.SurroundColors = @([System.Drawing.Color]::FromArgb(0, 79, 70, 229))
$g.FillPath($glowBrush, $glowPath)

$glowPath2 = New-Object System.Drawing.Drawing2D.GraphicsPath
$glowPath2.AddEllipse(180, 140, 664, 664)
$glowBrush2 = New-Object System.Drawing.Drawing2D.PathGradientBrush($glowPath2)
$glowBrush2.CenterColor = [System.Drawing.Color]::FromArgb(60, 79, 70, 229)
$glowBrush2.SurroundColors = @([System.Drawing.Color]::FromArgb(0, 11, 17, 32))
$g.FillPath($glowBrush2, $glowPath2)

# 2. Outer minimal hexagonal shield contour (64% safe-zone footprint)
$cx = 512.0
$cy = 512.0
$outerHex = HexPoints $cx $cy 336

$shieldFillPath = New-Object System.Drawing.Drawing2D.GraphicsPath
$shieldFillPath.AddPolygon($outerHex)
$shieldFillBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
  (Pt 200 180),
  (Pt 824 844),
  [System.Drawing.Color]::FromArgb(235, 19, 28, 52),
  [System.Drawing.Color]::FromArgb(235, 12, 19, 36)
)
$g.FillPath($shieldFillBrush, $shieldFillPath)

$shieldBorderBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
  (Pt 220 180),
  (Pt 804 844),
  [System.Drawing.Color]::FromArgb(255, 79, 70, 229),
  [System.Drawing.Color]::FromArgb(255, 16, 185, 129)
)
# Soft outer glow stroke
$glowPen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(55, 16, 185, 129), 34)
$glowPen.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
$g.DrawPolygon($glowPen, $outerHex)

$shieldPen = New-Object System.Drawing.Pen($shieldBorderBrush, 20)
$shieldPen.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
$g.DrawPolygon($shieldPen, $outerHex)

# 3. Isometric translucent glass cube ("SingBox")
$r = 196.0
$dx = $r * 0.8660254 # cos(30)
$dy = $r * 0.5       # sin(30)

$top = Pt $cx ($cy - $r)
$topRight = Pt ($cx + $dx) ($cy - $dy)
$botRight = Pt ($cx + $dx) ($cy + $dy)
$bot = Pt $cx ($cy + $r)
$botLeft = Pt ($cx - $dx) ($cy + $dy)
$topLeft = Pt ($cx - $dx) ($cy - $dy)
$center = Pt $cx $cy

# Top face (emerald-tinted glass)
$topFace = [System.Drawing.PointF[]]@($top, $topRight, $center, $topLeft)
$topBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
  $top, $center,
  [System.Drawing.Color]::FromArgb(220, 52, 211, 153),
  [System.Drawing.Color]::FromArgb(185, 16, 185, 129)
)
$g.FillPolygon($topBrush, $topFace)

# Left face (deep indigo glass)
$leftFace = [System.Drawing.PointF[]]@($topLeft, $center, $bot, $botLeft)
$leftBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
  $topLeft, $bot,
  [System.Drawing.Color]::FromArgb(230, 99, 102, 241),
  [System.Drawing.Color]::FromArgb(225, 55, 48, 163)
)
$g.FillPolygon($leftBrush, $leftFace)

# Right face (dark slate-emerald glass)
$rightFace = [System.Drawing.PointF[]]@($center, $topRight, $botRight, $bot)
$rightBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
  $topRight, $bot,
  [System.Drawing.Color]::FromArgb(230, 15, 118, 110),
  [System.Drawing.Color]::FromArgb(235, 15, 23, 42)
)
$g.FillPolygon($rightBrush, $rightFace)

# Cube inner crisp edges
$edgePen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(245, 236, 253, 245), 11)
$edgePen.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
$edgePen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
$edgePen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round

$cubeHex = [System.Drawing.PointF[]]@($top, $topRight, $botRight, $bot, $botLeft, $topLeft)
$g.DrawPolygon($edgePen, $cubeHex)
$g.DrawLine($edgePen, $topLeft, $center)
$g.DrawLine($edgePen, $topRight, $center)
$g.DrawLine($edgePen, $bot, $center)

# 4. Luminous geometric routing curve + 3 node dots (proxy tunnel motif)
$routePenGlow = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(90, 110, 231, 183), 26)
$routePenGlow.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
$routePenGlow.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
$routePen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(255, 255, 255, 255), 10)
$routePen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
$routePen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round

$n1 = Pt ($cx - 102) ($cy + 14)
$n2 = Pt $cx ($cy - 98)
$n3 = Pt ($cx + 102) ($cy + 14)

$g.DrawLine($routePenGlow, $n1, $n2)
$g.DrawLine($routePenGlow, $n2, $n3)
$g.DrawLine($routePen, $n1, $n2)
$g.DrawLine($routePen, $n2, $n3)

function DrawNode([System.Drawing.PointF]$p, [double]$rad, [System.Drawing.Color]$ringColor) {
  $outer = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, $ringColor.R, $ringColor.G, $ringColor.B))
  $inner = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::White)
  $g.FillEllipse($outer, [float]($p.X - $rad), [float]($p.Y - $rad), [float]($rad * 2), [float]($rad * 2))
  $ir = $rad * 0.52
  $g.FillEllipse($inner, [float]($p.X - $ir), [float]($p.Y - $ir), [float]($ir * 2), [float]($ir * 2))
  $outer.Dispose()
  $inner.Dispose()
}

DrawNode $n1 24 ([System.Drawing.Color]::FromArgb(255, 129, 140, 248))
DrawNode $n2 28 ([System.Drawing.Color]::FromArgb(255, 16, 185, 129))
DrawNode $n3 24 ([System.Drawing.Color]::FromArgb(255, 52, 211, 153))

# Subtle inner highlight on top vertex
DrawNode $center 13 ([System.Drawing.Color]::FromArgb(255, 16, 185, 129))

$g.Dispose()
$bmp.Save($MasterPng, [System.Drawing.Imaging.ImageFormat]::Png)
$bmp.Dispose()
Write-Host "Rendered master icon: $MasterPng"

# Invoke build_icons.ps1 to generate Flutter asset, Windows .ico, and Android mipmaps/adaptive icons
& (Join-Path $PSScriptRoot "build_icons.ps1") -SourcePng $MasterPng
Remove-Item -Force $MasterPng -ErrorAction SilentlyContinue
