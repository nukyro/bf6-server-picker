function Read-Bf6Image([byte[]]$Bytes) {
    $stream = [IO.MemoryStream]::new($Bytes, $false)
    try {
        $decoder = [Windows.Media.Imaging.BitmapDecoder]::Create(
            $stream, [Windows.Media.Imaging.BitmapCreateOptions]::IgnoreColorProfile,
            [Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
        $decoder.Frames[0]
    } finally { $stream.Dispose() }
}

function Get-Bf6OcrWords([Windows.Media.Imaging.BitmapSource]$Image, [string]$Language = 'en-US') {
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    $engineType = [Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType=WindowsRuntime]
    $resultType = [Windows.Media.Ocr.OcrResult, Windows.Foundation, ContentType=WindowsRuntime]
    $softwareBitmapType = [Windows.Graphics.Imaging.SoftwareBitmap, Windows.Foundation, ContentType=WindowsRuntime]
    $culture = [Windows.Globalization.Language, Windows.Foundation, ContentType=WindowsRuntime]::new($Language)
    $engine = $engineType::TryCreateFromLanguage($culture)
    if (!$engine) { $engine = $engineType::TryCreateFromUserProfileLanguages() }
    if (!$engine) { throw 'Install the English OCR language pack in Windows Settings.' }
    $dimension = [Math]::Max($Image.PixelWidth, $Image.PixelHeight)
    if ($dimension -lt 600) { throw 'Show the entire server list, including names and ping.' }
    $scale = [Math]::Min(1900.0, $engineType::MaxImageDimension) / $dimension
    if ([Math]::Abs($scale - 1) -gt 0.05) {
        $Image = [Windows.Media.Imaging.TransformedBitmap]::new($Image, [Windows.Media.ScaleTransform]::new($scale, $scale))
    }
    $format = [Windows.Media.PixelFormats]::Bgra32
    $pixels = [Windows.Media.Imaging.FormatConvertedBitmap]::new($Image, $format, $null, 0)
    $stride = $pixels.PixelWidth * 4
    $bytes = [byte[]]::new($stride * $pixels.PixelHeight)
    $pixels.CopyPixels($bytes, $stride, 0)
    $buffer = [System.Runtime.InteropServices.WindowsRuntime.WindowsRuntimeBufferExtensions]::AsBuffer($bytes)
    $bitmap = $softwareBitmapType::CreateCopyFromBuffer($buffer,
        [Windows.Graphics.Imaging.BitmapPixelFormat, Windows.Foundation, ContentType=WindowsRuntime]::Bgra8,
        $pixels.PixelWidth, $pixels.PixelHeight)
    try {
        $asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
            $_.Name -eq 'AsTask' -and $_.IsGenericMethodDefinition -and $_.GetParameters().Length -eq 1 -and
            $_.GetGenericArguments().Length -eq 1
        } | Select-Object -First 1
        $task = $asTask.MakeGenericMethod($resultType).Invoke($null, @($engine.RecognizeAsync($bitmap)))
        $result = $task.GetAwaiter().GetResult()
        $words = foreach ($line in $result.Lines) {
            foreach ($word in $line.Words) {
                $bounds = $word.BoundingRect
                [pscustomobject]@{
                    Text = $word.Text; X = $bounds.X; Y = $bounds.Y; Width = $bounds.Width; Height = $bounds.Height
                }
            }
        }
        [pscustomobject]@{ Text = $result.Text; Width = $pixels.PixelWidth; Height = $pixels.PixelHeight; Words = @($words) }
    } finally { $bitmap.Dispose() }
}

function Test-Bf6BrowserTitle([string]$Text) {
    # Also recognize the Russian in-game heading when the game and picker use different languages.
    $localizedTitle = '(?:\u0441\u043f\u0438\u0441\u043e\u043a|\u0431\u0440\u0430\u0443\u0437\u0435\u0440|\u043f\u043e\u0438\u0441\u043a|\u043f\u0440\u043e\u0441\u043c\u043e\u0442\u0440|\u043e\u0431\u0437\u043e\u0440)\s+\u0441\u0435\u0440\u0432\u0435\u0440\u043e\u0432'
    $Text -match "(?i)\b(?:browse\s+servers|server\s+browser|$localizedTitle)\b"
}

function Get-Bf6ServerRows($Ocr, $Alternate) {
    if (!(Test-Bf6BrowserTitle $Ocr.Text)) {
        throw 'Open the Battlefield 6 server browser and keep the title and server list visible.'
    }
    $width = $Ocr.Width
    $anchors = @(foreach ($word in $Ocr.Words) {
        if ($word.X -lt $width * 0.30 -or $word.X -gt $width * 0.74 -or $word.Y -lt $Ocr.Height * 0.12) { continue }
        if ($word.Text -match '^\d{1,3}[/／]\d{1,3}$') { $word; continue }
        if ($word.Text -notmatch '^(?:\d{1,3})?[/／]$') { continue }
        $right = $Ocr.Words | Where-Object {
            [Math]::Abs($_.Y - $word.Y) -lt $word.Height -and $_.X -ge $word.X + $word.Width -and
                $_.X -lt $word.X + $word.Width + $width * 0.025 -and $_.Text -match '^\d{1,3}$'
        } | Sort-Object X | Select-Object -First 1
        if (!$right -or [int]$right.Text -lt 2 -or [int]$right.Text -gt 256) { continue }
        $left = $word
        if ($word.Text -match '^[/／]$') {
            $left = $Ocr.Words | Where-Object {
                [Math]::Abs($_.Y - $word.Y) -lt $word.Height -and $_.X + $_.Width -le $word.X + 2 -and
                    $_.X + $_.Width -gt $word.X - $width * 0.023 -and $_.Text -match '\d'
            } | Sort-Object X -Descending | Select-Object -First 1
        }
        if ($left) {
            [pscustomobject]@{
                X = $left.X; Y = $left.Y; Height = $left.Height; Width = $right.X + $right.Width - $left.X
                Text = "$($left.Text.TrimEnd('/','／'))/$($right.Text)"
            }
        }
    })
    if ($anchors.Count) {
        # A vertical run of player counts identifies the ping column immediately to its right.
        $best = $anchors | Sort-Object -Descending -Property @{
            Expression = { $mark = $_; @($anchors | Where-Object { [Math]::Abs($_.X - $mark.X) -lt $width * 0.025 }).Count }
        } | Select-Object -First 1
        $anchors = @($anchors | Where-Object { [Math]::Abs($_.X - $best.X) -lt $width * 0.025 })
    }
    foreach ($anchor in ($anchors | Sort-Object Y)) {
        $center = $anchor.Y + $anchor.Height / 2
        $sameRow = @($Ocr.Words | Where-Object { [Math]::Abs($_.Y + $_.Height / 2 - $center) -le $anchor.Height * 0.70 })
        $pingCandidates = $sameRow | Where-Object {
            $_.X -gt $anchor.X + $anchor.Width + $width * 0.008 -and $_.X -lt $anchor.X + $width * 0.135 -and
                $_.Text -match '^\d{1,3}$' -and [int]$_.Text -gt 0
        }
        $ping = $pingCandidates | Sort-Object X | Select-Object -First 1
        if (!$ping -and $Alternate -and $Alternate.Width -eq $width) {
            # A second OCR language can recognize digits that the first pass merged with the signal icon.
            $ping = $Alternate.Words | Where-Object {
                [Math]::Abs($_.Y + $_.Height / 2 - $center) -le $anchor.Height * 0.70 -and
                    $_.X -gt $anchor.X + $anchor.Width + $width * 0.022 -and $_.X -lt $anchor.X + $width * 0.12 -and
                    $_.Text -match '^\d{1,3}$' -and [int]$_.Text -gt 0
            } | Sort-Object X | Select-Object -First 1
        }
        $nameWords = @($sameRow | Where-Object {
            $_.X -gt $width * 0.045 -and $_.X -lt $anchor.X - $width * 0.015
        } | Sort-Object X)
        $name = ($nameWords | ForEach-Object Text) -join ' '
        if ($ping -and $name) {
            $players = if ($anchor.Text -match '^\d{1,3}[/／]\d{1,3}$') { $anchor.Text } else { '' }
            $subtitle = ($Ocr.Words | Where-Object {
                $_.X -ge $nameWords[0].X - 5 -and $_.X -lt $anchor.X - $width * 0.03 -and
                    $_.Y -gt $center + 0.59 * $anchor.Height -and $_.Y -lt $center + 2.15 * $anchor.Height
            } | Sort-Object X | ForEach-Object Text) -join ' '
            [pscustomobject]@{ Name = $name; Milliseconds = [int]$ping.Text; RowY = $center; Players = $players; Subtitle = $subtitle }
        }
    }
}

function Get-Bf6NameKey([string]$Name) {
    [regex]::Replace($Name.ToUpperInvariant(), '[^\p{L}\p{N}]', '')
}

function Get-Bf6VisibleServerRows([Windows.Media.Imaging.BitmapSource]$Image) {
    $english = Get-Bf6OcrWords $Image
    $russian = Get-Bf6OcrWords $Image 'ru'
    if (Test-Bf6BrowserTitle $english.Text) {
        $rows = @(Get-Bf6ServerRows $english $russian)
        if ($rows.Count) { $rows; return }
    }
    if (Test-Bf6BrowserTitle $russian.Text) { Get-Bf6ServerRows $russian $english }
}
