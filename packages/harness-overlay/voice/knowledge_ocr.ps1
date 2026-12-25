# Reads the text in one image, or on scanned PDF pages, with Windows' built-in
# OCR (no model call, no network). Prints the recognized lines as UTF-8; prints
# nothing when no OCR language is installed or the image has no text.
# With -Pages "0,4,5" (from zero) each page starts with a form feed and its number.
param([Parameter(Mandatory = $true)][string]$Path, [string]$Pages = '')
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null = [Windows.Storage.StorageFile, Windows.Storage, ContentType = WindowsRuntime]
$null = [Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType = WindowsRuntime]
$null = [Windows.Graphics.Imaging.BitmapDecoder, Windows.Foundation, ContentType = WindowsRuntime]
$methods = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 }
$asTask = ($methods | Where-Object { $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]
$asPlainTask = ($methods | Where-Object { $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncAction' })[0]
function Wait-Async($operation, [Type]$type) {
    $task = $asTask.MakeGenericMethod($type).Invoke($null, @($operation))
    if (-not $task.Wait(20000)) { throw 'OCR timed out' }
    $task.Result
}
$engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
if ($null -eq $engine) { exit 0 }
function Read-Picture($stream) {
    $decoder = Wait-Async ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
    # Turn the photo upright as the camera noted, and shrink what the engine cannot take.
    $transform = [Windows.Graphics.Imaging.BitmapTransform]::new()
    $longest = [Math]::Max($decoder.PixelWidth, $decoder.PixelHeight); $most = [Windows.Media.Ocr.OcrEngine]::MaxImageDimension
    if ($longest -gt $most) {
        $transform.InterpolationMode = [Windows.Graphics.Imaging.BitmapInterpolationMode]::Fant
        $transform.ScaledWidth = [uint32][Math]::Max(1, [Math]::Floor($decoder.PixelWidth * $most / $longest))
        $transform.ScaledHeight = [uint32][Math]::Max(1, [Math]::Floor($decoder.PixelHeight * $most / $longest))
    }
    $bitmap = Wait-Async ($decoder.GetSoftwareBitmapAsync([Windows.Graphics.Imaging.BitmapPixelFormat]::Bgra8, [Windows.Graphics.Imaging.BitmapAlphaMode]::Premultiplied,
        $transform, [Windows.Graphics.Imaging.ExifOrientationMode]::RespectExifOrientation, [Windows.Graphics.Imaging.ColorManagementMode]::DoNotColorManage)) ([Windows.Graphics.Imaging.SoftwareBitmap])
    try {
        $result = Wait-Async ($engine.RecognizeAsync($bitmap)) ([Windows.Media.Ocr.OcrResult])
        foreach ($line in $result.Lines) { [Console]::Out.WriteLine($line.Text) }
    } finally { $bitmap.Dispose() }
}
$file = Wait-Async ([Windows.Storage.StorageFile]::GetFileFromPathAsync((Resolve-Path -LiteralPath $Path).ProviderPath)) ([Windows.Storage.StorageFile])
if ($Pages) {
    $null = [Windows.Data.Pdf.PdfDocument, Windows.Data.Pdf, ContentType = WindowsRuntime]
    $null = [Windows.Storage.Streams.InMemoryRandomAccessStream, Windows.Storage.Streams, ContentType = WindowsRuntime]
    $document = Wait-Async ([Windows.Data.Pdf.PdfDocument]::LoadFromFileAsync($file)) ([Windows.Data.Pdf.PdfDocument])
    foreach ($number in $Pages.Split(',')) {
        if ([uint32]$number -ge $document.PageCount) { continue }
        [Console]::Out.Write([char]12 + $number + "`n")
        $page = $document.GetPage([uint32]$number); $stream = [Windows.Storage.Streams.InMemoryRandomAccessStream]::new()
        try {
            # About 200 dots per inch for a normal page; the longest side stays within the engine's limit.
            $options = [Windows.Data.Pdf.PdfPageRenderOptions]::new()
            $scale = [Math]::Min(2.1, 4000 / [Math]::Max($page.Size.Width, $page.Size.Height))
            $options.DestinationWidth = [uint32]($page.Size.Width * $scale); $options.DestinationHeight = [uint32]($page.Size.Height * $scale)
            $task = $asPlainTask.Invoke($null, @($page.RenderToStreamAsync($stream, $options)))
            if ($task.Wait(20000)) { Read-Picture $stream }
        } catch { } finally { $stream.Dispose(); $page.Dispose() }
    }
    exit 0
}
$stream = Wait-Async ($file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
try { Read-Picture $stream } finally { $stream.Dispose() }
