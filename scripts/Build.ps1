$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$automation = Join-Path $env:WINDIR 'Microsoft.NET\assembly\GAC_MSIL\System.Management.Automation\v4.0_3.0.0.0__31bf3856ad364e35\System.Management.Automation.dll'
foreach ($required in @($compiler, $automation)) {
    if (!(Test-Path -LiteralPath $required -PathType Leaf)) { throw "Windows component missing: $required" }
}

$iconFile = Join-Path ([IO.Path]::GetTempPath()) ("bf6-picker-{0}.ico" -f [guid]::NewGuid().ToString('N'))
$root = Split-Path -Parent $PSScriptRoot
Push-Location -LiteralPath (Join-Path $root 'src')
try {
    $sizes = @(16, 32, 48, 64, 128)
    $images = foreach ($size in $sizes) {
        $bitmap = [Drawing.Bitmap]::new($size, $size)
        $graphics = [Drawing.Graphics]::FromImage($bitmap)
        $font = [Drawing.Font]::new('Segoe UI', ($size * 0.41), [Drawing.FontStyle]::Bold, [Drawing.GraphicsUnit]::Pixel)
        $background = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(12, 12, 12))
        $ink = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(249, 249, 249))
        $alignment = [Drawing.StringFormat]::new()
        $png = [IO.MemoryStream]::new()
        try {
            $graphics.SmoothingMode = 'AntiAlias'
            $graphics.TextRenderingHint = 'AntiAliasGridFit'
            $corner = [int]($size * 0.17)
            $last = $size - 1
            [Drawing.Point[]]$shape = @(
                [Drawing.Point]::new($corner, 0), [Drawing.Point]::new($last, 0),
                [Drawing.Point]::new($last, ($last - $corner)), [Drawing.Point]::new(($last - $corner), $last),
                [Drawing.Point]::new(0, $last), [Drawing.Point]::new(0, $corner)
            )
            $graphics.FillPolygon($background, $shape)
            $alignment.Alignment = 'Center'
            $alignment.LineAlignment = 'Center'
            $label = if ($size -eq 16) { '6' } else { 'BF6' }
            $graphics.DrawString($label, $font, $ink, [Drawing.RectangleF]::new(0, 0, $size, $size), $alignment)
            $bitmap.Save($png, [Drawing.Imaging.ImageFormat]::Png)
            @{ Size = $size; Data = $png.ToArray() }
        } finally {
            $png.Dispose()
            $alignment.Dispose()
            $ink.Dispose()
            $background.Dispose()
            $font.Dispose()
            $graphics.Dispose()
            $bitmap.Dispose()
        }
    }

    $writer = [IO.BinaryWriter]::new([IO.File]::Open($iconFile, [IO.FileMode]::CreateNew))
    try {
        $writer.Write([uint16]0)
        $writer.Write([uint16]1)
        $writer.Write([uint16]$images.Count)
        $offset = 6 + 16 * $images.Count
        foreach ($entry in $images) {
            $writer.Write([byte]$entry.Size)
            $writer.Write([byte]$entry.Size)
            $writer.Write([byte]0)
            $writer.Write([byte]0)
            $writer.Write([uint16]1)
            $writer.Write([uint16]32)
            $writer.Write([uint32]$entry.Data.Length)
            $writer.Write([uint32]$offset)
            $offset += $entry.Data.Length
        }
        foreach ($entry in $images) { $writer.Write([byte[]]$entry.Data) }
    } finally { $writer.Dispose() }

    $output = Join-Path $root 'BF6 Server Picker.exe'
    $options = @(
        '/nologo', '/target:winexe', '/platform:anycpu', '/optimize+', '/codepage:65001',
        "/out:$output", "/win32icon:$iconFile", "/reference:$automation",
        '/reference:System.Windows.Forms.dll', '/reference:System.Net.Http.dll', '/reference:System.Drawing.dll'
    )
    $resources = foreach ($file in 'MainWindow.ps1','ServerBrowserOcr.ps1','MainWindow.xaml','locations.json','MatchmakingFilter.ps1','FirewallRules.ps1','aws-ec2-ranges.json') { "/resource:$file,$file" }
    & $compiler @options @resources Launcher.cs GameCapture.cs AddressPlan.cs LatencyProbe.cs
    if ($LASTEXITCODE -ne 0) { throw "C# compilation failed ($LASTEXITCODE)." }
    Get-Item -LiteralPath $output
} finally {
    Pop-Location
    if (Test-Path -LiteralPath $iconFile) { Remove-Item -LiteralPath $iconFile }
}
