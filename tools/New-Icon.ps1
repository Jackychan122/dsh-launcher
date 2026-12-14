<#
.SYNOPSIS
    Generates the DSH Launcher icon (src\Assets\icon.png and src\Assets\icon.ico).
.DESCRIPTION
    The artwork is original: a rounded square in the project's blue with a white "play" mark. It
    deliberately does not reuse the DeepSeek whale, which is DeepSeek's trademark (see README).
.PARAMETER Supersample
    How many times larger than the base picture it is drawn, before it is reduced for clean edges.
.PARAMETER OutputDirectory
    Where icon.png and icon.ico go. Default: src\Assets next to the repository root.
.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools/New-Icon.ps1
#>
param(
    [int]$Supersample = 4,
    [string]$OutputDirectory = (Join-Path (Split-Path $PSScriptRoot -Parent) 'src\Assets')
)
$ErrorActionPreference = 'Stop'
# PowerShell 7 has the drawing types in System.Drawing.Common, Windows PowerShell in System.Drawing.
$drawing = if ($PSVersionTable.PSEdition -eq 'Core') { 'System.Drawing.Common' } else { 'System.Drawing' }
Add-Type -AssemblyName $drawing

$Base = 1024
$Size = $Base * $Supersample          # drawn large, reduced in halves for clean edges at every size

# ---------------------------------------------------------------- artwork
$bitmap = New-Object System.Drawing.Bitmap $Size, $Size, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
$g = [System.Drawing.Graphics]::FromImage($bitmap)
$g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
$g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
$g.Clear([System.Drawing.Color]::Transparent)

function New-RoundedSquare([float]$radius) {
    $d = $radius * 2
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $path.AddArc(0, 0, $d, $d, 180, 90)
    $path.AddArc($Size - $d, 0, $d, $d, 270, 90)
    $path.AddArc($Size - $d, $Size - $d, $d, $d, 0, 90)
    $path.AddArc(0, $Size - $d, $d, $d, 90, 90)
    $path.CloseFigure()
    return $path
}

$plate = New-RoundedSquare ($Size * 0.225)
$top = [System.Drawing.Color]::FromArgb(255, 0x7C, 0x9A, 0xFF)
$bottom = [System.Drawing.Color]::FromArgb(255, 0x3B, 0x52, 0xE6)
$brush = New-Object System.Drawing.Drawing2D.LinearGradientBrush (New-Object System.Drawing.Rectangle 0, 0, $Size, $Size), $top, $bottom, ([System.Drawing.Drawing2D.LinearGradientMode]::ForwardDiagonal)
$g.FillPath($brush, $plate)

# Equilateral triangle pointing right; a thick round-joined stroke rounds its corners.
$cx = $Size * 0.52
$cy = $Size * 0.50
$r = $Size * 0.27
$corner = $Size * 0.045
$h = [Math]::Sqrt(3) / 2 * $r
$points = [System.Drawing.PointF[]]@(
    (New-Object System.Drawing.PointF ([float]($cx + $r)), ([float]$cy)),
    (New-Object System.Drawing.PointF ([float]($cx - $r / 2)), ([float]($cy - $h))),
    (New-Object System.Drawing.PointF ([float]($cx - $r / 2)), ([float]($cy + $h)))
)
$triangle = New-Object System.Drawing.Drawing2D.GraphicsPath
$triangle.AddPolygon($points)
$white = [System.Drawing.Brushes]::White
$g.FillPath($white, $triangle)
$pen = New-Object System.Drawing.Pen ([System.Drawing.Color]::White), ([float]($corner * 2))
$pen.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
$g.DrawPath($pen, $triangle)
$g.Dispose()

function Resize-Stepwise([System.Drawing.Bitmap]$source, [int]$target) {
    $current = $source
    while ($current.Width -gt $target * 2) {
        $next = New-Object System.Drawing.Bitmap ([int]($current.Width / 2)), ([int]($current.Height / 2))
        $gg = [System.Drawing.Graphics]::FromImage($next)
        $gg.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $gg.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $gg.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
        $gg.DrawImage($current, 0, 0, $next.Width, $next.Height)
        $gg.Dispose()
        if (-not [object]::ReferenceEquals($current, $source)) { $current.Dispose() }
        $current = $next
    }
    $result = New-Object System.Drawing.Bitmap $target, $target, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g2 = [System.Drawing.Graphics]::FromImage($result)
    $g2.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g2.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g2.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
    $g2.Clear([System.Drawing.Color]::Transparent)
    $g2.DrawImage($current, (New-Object System.Drawing.Rectangle 0, 0, $target, $target), 0, 0, $current.Width, $current.Height, [System.Drawing.GraphicsUnit]::Pixel)
    $g2.Dispose()
    if (-not [object]::ReferenceEquals($current, $source)) { $current.Dispose() }
    return ,$result
}

# ---------------------------------------------------------------- outputs
New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
$png = Resize-Stepwise $bitmap 512
$png.Save((Join-Path $OutputDirectory 'icon.png'), [System.Drawing.Imaging.ImageFormat]::Png)
$png.Dispose()

function Get-BmpFrame([System.Drawing.Bitmap]$image) {
    $w = $image.Width; $height = $image.Height
    $locked = $image.LockBits((New-Object System.Drawing.Rectangle 0, 0, $w, $height), [System.Drawing.Imaging.ImageLockMode]::ReadOnly, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $pixels = New-Object byte[] ($locked.Stride * $height)
    [System.Runtime.InteropServices.Marshal]::Copy($locked.Scan0, $pixels, 0, $pixels.Length)
    $stride = $locked.Stride
    $image.UnlockBits($locked)

    $andStride = [int]([Math]::Floor(($w + 31) / 32)) * 4
    $xorSize = $w * 4 * $height
    $andSize = $andStride * $height
    $stream = New-Object System.IO.MemoryStream
    $writer = New-Object System.IO.BinaryWriter $stream
    $writer.Write([uint32]40); $writer.Write([int32]$w); $writer.Write([int32]($height * 2))
    $writer.Write([uint16]1); $writer.Write([uint16]32); $writer.Write([uint32]0); $writer.Write([uint32]($xorSize + $andSize))
    $writer.Write([int32]0); $writer.Write([int32]0); $writer.Write([uint32]0); $writer.Write([uint32]0)
    for ($y = $height - 1; $y -ge 0; $y--) { $writer.Write($pixels, $y * $stride, $w * 4) }
    $writer.Write((New-Object byte[] $andSize), 0, $andSize)
    $writer.Flush()
    $bytes = $stream.ToArray()
    $writer.Dispose(); $stream.Dispose()
    return ,$bytes
}

# Windows convention: uncompressed frames that every decoder understands up to 64 px,
# PNG frames for the large sizes.
$sizes = 16, 20, 24, 32, 40, 48, 64, 128, 256
$frames = @()
foreach ($s in $sizes) {
    $frame = Resize-Stepwise $bitmap $s
    if ($s -le 64) {
        $bytes = Get-BmpFrame $frame
    } else {
        $stream = New-Object System.IO.MemoryStream
        $frame.Save($stream, [System.Drawing.Imaging.ImageFormat]::Png)
        $bytes = $stream.ToArray()
        $stream.Dispose()
    }
    $frames += , @{ Size = $s; Bytes = $bytes }
    $frame.Dispose()
}
$bitmap.Dispose()

$ico = New-Object System.IO.MemoryStream
$writer = New-Object System.IO.BinaryWriter $ico
$writer.Write([uint16]0); $writer.Write([uint16]1); $writer.Write([uint16]$frames.Count)
$offset = 6 + 16 * $frames.Count
foreach ($f in $frames) {
    $dim = if ($f.Size -ge 256) { 0 } else { $f.Size }
    $writer.Write([byte]$dim); $writer.Write([byte]$dim); $writer.Write([byte]0); $writer.Write([byte]0)
    $writer.Write([uint16]1); $writer.Write([uint16]32)
    $writer.Write([uint32]$f.Bytes.Length); $writer.Write([uint32]$offset)
    $offset += $f.Bytes.Length
}
foreach ($f in $frames) { $writer.Write($f.Bytes) }
$writer.Flush()
[System.IO.File]::WriteAllBytes((Join-Path $OutputDirectory 'icon.ico'), $ico.ToArray())
$writer.Dispose(); $ico.Dispose()

'wrote {0}' -f (Join-Path $OutputDirectory 'icon.png')
'wrote {0} ({1} frames: {2})' -f (Join-Path $OutputDirectory 'icon.ico'), $frames.Count, ($sizes -join ', ')
