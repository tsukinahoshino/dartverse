# Regenerate the platform icons from the supplied original on Windows.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
if (-not ('DartverseIconPixels' -as [type])) {
    $drawingAssembly = [System.Drawing.Bitmap].Assembly.Location
    $colorAssembly = [System.Drawing.Color].Assembly.Location
    Add-Type -ReferencedAssemblies @($drawingAssembly, $colorAssembly) -TypeDefinition @'
using System;
using System.Drawing;

public static class DartverseIconPixels {
    public static void PlaceForeground(Bitmap tile, Bitmap canvas) {
        for (int y = 0; y < 294; y++) {
            for (int x = 0; x < 294; x++) {
                double dx = (x + 0.5 - 147) / 294.0;
                double dy = (y + 0.5 - 147) / 294.0;
                double radius = Math.Sqrt(dx * dx + dy * dy);
                int alpha = (int)(255 * Math.Max(0.0, Math.Min(1.0, (0.50 - radius) / 0.05)));
                if (alpha == 0) continue;
                Color color = tile.GetPixel(x, y);
                canvas.SetPixel(x + 69, y + 69, Color.FromArgb(alpha, color.R, color.G, color.B));
            }
        }
    }
}
'@
}
$root = Split-Path -Parent $PSScriptRoot
$source = [System.Drawing.Image]::FromFile((Join-Path $root 'assets/branding/app-icon-original.png'))

function Save-ResizedIcon([System.Drawing.Image] $image, [int] $size, [string] $path) {
    $directory = Split-Path -Parent $path
    [System.IO.Directory]::CreateDirectory($directory) | Out-Null
    $bitmap = [System.Drawing.Bitmap]::new($size, $size, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $graphics.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $graphics.DrawImage($image, 0, 0, $size, $size)
        $bitmap.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $graphics.Dispose()
        $bitmap.Dispose()
    }
}

try {
    if ($source.Width -ne $source.Height) { throw 'The original icon must be square.' }
    Save-ResizedIcon $source 1024 (Join-Path $root 'assets/branding/app-icon-1024.png')
    $densities = @{ mdpi = 48; hdpi = 72; xhdpi = 96; xxhdpi = 144; xxxhdpi = 192 }
    foreach ($density in $densities.Keys) {
        Save-ResizedIcon $source $densities[$density] (Join-Path $root "android/app/src/main/res/mipmap-$density/ic_launcher.png")
    }
    $ios = Join-Path $root 'ios/Runner/Assets.xcassets/AppIcon.appiconset'
    $catalog = Get-Content -Raw (Join-Path $ios 'Contents.json') | ConvertFrom-Json
    $written = @{}
    foreach ($entry in $catalog.images) {
        if (-not $entry.filename -or $written.ContainsKey($entry.filename)) { continue }
        $points = [double]($entry.size.Split('x')[0])
        $scale = [int]($entry.scale.TrimEnd('x'))
        Save-ResizedIcon $source ([int]($points * $scale)) (Join-Path $ios $entry.filename)
        $written[$entry.filename] = $true
    }

    # Keep the original artwork within the adaptive icon's 66/108 safe circle.
    # Fade only the outer background of the source into the solid layer.
    $canvas = [System.Drawing.Bitmap]::new(432, 432, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $tile = [System.Drawing.Bitmap]::new(294, 294, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $tileGraphics = [System.Drawing.Graphics]::FromImage($tile)
    try {
        $tileGraphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $tileGraphics.DrawImage($source, 0, 0, 294, 294)
        $tileGraphics.Dispose()
        [DartverseIconPixels]::PlaceForeground($tile, $canvas)
        $output = Join-Path $root 'android/app/src/main/res/drawable-nodpi'
        [System.IO.Directory]::CreateDirectory($output) | Out-Null
        $canvas.Save((Join-Path $output 'ic_launcher_foreground.png'), [System.Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $tileGraphics.Dispose()
        $tile.Dispose()
        $canvas.Dispose()
    }
} finally {
    $source.Dispose()
}
