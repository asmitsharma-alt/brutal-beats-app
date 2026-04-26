$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Drawing

function New-HexColor {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Hex,
        [int]$Alpha = 255
    )

    $clean = $Hex.TrimStart('#')
    return [System.Drawing.Color]::FromArgb(
        $Alpha,
        [Convert]::ToInt32($clean.Substring(0, 2), 16),
        [Convert]::ToInt32($clean.Substring(2, 2), 16),
        [Convert]::ToInt32($clean.Substring(4, 2), 16)
    )
}

function Initialize-Graphics {
    param([System.Drawing.Graphics]$Graphics)

    $Graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $Graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $Graphics.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $Graphics.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
    $Graphics.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
}

function Draw-GlowOrb {
    param(
        [System.Drawing.Graphics]$Graphics,
        [float]$X,
        [float]$Y,
        [float]$Size,
        [System.Drawing.Color]$CenterColor
    )

    $ellipse = [System.Drawing.RectangleF]::new($X, $Y, $Size, $Size)
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $path.AddEllipse($ellipse)
    $brush = New-Object System.Drawing.Drawing2D.PathGradientBrush($path)
    $brush.CenterColor = $CenterColor
    $brush.SurroundColors = [System.Drawing.Color[]]@([System.Drawing.Color]::FromArgb(0, $CenterColor))
    $Graphics.FillEllipse($brush, $ellipse)
    $brush.Dispose()
    $path.Dispose()
}

function Draw-NoteGlyph {
    param(
        [System.Drawing.Graphics]$Graphics,
        [int]$CanvasSize,
        [System.Drawing.Color]$Color,
        [float]$OffsetX = 0,
        [float]$OffsetY = 0,
        [float]$Scale = 1.0
    )

    $fontSize = [float](620 * $Scale)
    $font = New-Object System.Drawing.Font('Segoe UI Symbol', $fontSize, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
    $format = New-Object System.Drawing.StringFormat
    $format.Alignment = [System.Drawing.StringAlignment]::Center
    $format.LineAlignment = [System.Drawing.StringAlignment]::Center
    $rect = [System.Drawing.RectangleF]::new($OffsetX, $OffsetY - ($CanvasSize * 0.03), $CanvasSize, $CanvasSize)
    $brush = New-Object System.Drawing.SolidBrush($Color)
    $Graphics.DrawString([string][char]0x266A, $font, $brush, $rect, $format)
    $brush.Dispose()
    $format.Dispose()
    $font.Dispose()
}

function Save-Png {
    param(
        [System.Drawing.Bitmap]$Bitmap,
        [string]$Path
    )

    $directory = Split-Path -Parent $Path
    if (-not (Test-Path $directory)) {
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
    }
    $Bitmap.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
}

$projectRoot = Split-Path -Parent $PSScriptRoot
$iconDir = Join-Path $projectRoot 'assets\icon'
$drawableDir = Join-Path $projectRoot 'android\app\src\main\res\drawable'

$masterIconPath = Join-Path $iconDir 'app_icon.png'
$foregroundPath = Join-Path $iconDir 'app_icon_foreground.png'
$storePath = Join-Path $iconDir 'app_icon_store_512.png'
$notificationPath = Join-Path $drawableDir 'notification_icon.png'

$bgStart = New-HexColor '#0F1117'
$bgMid = New-HexColor '#2B1747'
$bgEnd = New-HexColor '#A882FF'
$accentCyan = New-HexColor '#2FE6FF'
$accentPink = New-HexColor '#FF4F8B'
$noteWhite = New-HexColor '#F7F5FF'

$master = New-Object System.Drawing.Bitmap 1024, 1024
$graphics = [System.Drawing.Graphics]::FromImage($master)
Initialize-Graphics $graphics

$backgroundRect = [System.Drawing.RectangleF]::new(0, 0, 1024, 1024)
$gradient = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
    $backgroundRect,
    $bgStart,
    $bgEnd,
    135
)
$blend = New-Object System.Drawing.Drawing2D.ColorBlend
$blend.Colors = [System.Drawing.Color[]]@($bgStart, $bgMid, $bgEnd)
$blend.Positions = [single[]]@(0.0, 0.58, 1.0)
$gradient.InterpolationColors = $blend
$graphics.FillRectangle($gradient, $backgroundRect)

Draw-GlowOrb -Graphics $graphics -X 164 -Y 188 -Size 610 -CenterColor ([System.Drawing.Color]::FromArgb(82, $accentCyan))
Draw-GlowOrb -Graphics $graphics -X 520 -Y 120 -Size 360 -CenterColor ([System.Drawing.Color]::FromArgb(62, $accentPink))
Draw-GlowOrb -Graphics $graphics -X -60 -Y 610 -Size 520 -CenterColor ([System.Drawing.Color]::FromArgb(28, [System.Drawing.Color]::Black))

$outlinePen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(42, [System.Drawing.Color]::White), 10)
$graphics.DrawEllipse($outlinePen, 134, 134, 756, 756)

Draw-NoteGlyph -Graphics $graphics -CanvasSize 1024 -Color ([System.Drawing.Color]::FromArgb(110, [System.Drawing.Color]::Black)) -OffsetX 18 -OffsetY 26 -Scale 1.0
Draw-NoteGlyph -Graphics $graphics -CanvasSize 1024 -Color ([System.Drawing.Color]::FromArgb(210, $accentCyan)) -OffsetX 12 -OffsetY 10 -Scale 1.0
Draw-NoteGlyph -Graphics $graphics -CanvasSize 1024 -Color $noteWhite -Scale 1.0

$gradient.Dispose()
$outlinePen.Dispose()
$graphics.Dispose()
Save-Png -Bitmap $master -Path $masterIconPath

$foreground = New-Object System.Drawing.Bitmap 1024, 1024
$foregroundGraphics = [System.Drawing.Graphics]::FromImage($foreground)
Initialize-Graphics $foregroundGraphics
$foregroundGraphics.Clear([System.Drawing.Color]::Transparent)
Draw-NoteGlyph -Graphics $foregroundGraphics -CanvasSize 1024 -Color ([System.Drawing.Color]::FromArgb(64, $accentCyan)) -OffsetX 10 -OffsetY 8 -Scale 0.84
Draw-NoteGlyph -Graphics $foregroundGraphics -CanvasSize 1024 -Color $noteWhite -Scale 0.84
$foregroundGraphics.Dispose()
Save-Png -Bitmap $foreground -Path $foregroundPath

$store = New-Object System.Drawing.Bitmap 512, 512
$storeGraphics = [System.Drawing.Graphics]::FromImage($store)
Initialize-Graphics $storeGraphics
$storeGraphics.DrawImage($master, 0, 0, 512, 512)
$storeGraphics.Dispose()
Save-Png -Bitmap $store -Path $storePath

$notification = New-Object System.Drawing.Bitmap 96, 96
$notificationGraphics = [System.Drawing.Graphics]::FromImage($notification)
Initialize-Graphics $notificationGraphics
$notificationGraphics.Clear([System.Drawing.Color]::Transparent)
Draw-NoteGlyph -Graphics $notificationGraphics -CanvasSize 96 -Color ([System.Drawing.Color]::White) -Scale 0.88
$notificationGraphics.Dispose()
Save-Png -Bitmap $notification -Path $notificationPath

$master.Dispose()
$foreground.Dispose()
$store.Dispose()
$notification.Dispose()

Write-Output "Generated $masterIconPath"
Write-Output "Generated $foregroundPath"
Write-Output "Generated $storePath"
Write-Output "Generated $notificationPath"
