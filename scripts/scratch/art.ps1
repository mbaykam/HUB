param($file, [int]$x0 = 0, [int]$y0 = 0, [int]$x1 = 1024, [int]$y1 = 768, [int]$cols = 110, [int]$rows = 40)
Add-Type -AssemblyName System.Drawing
$b = New-Object Drawing.Bitmap $file; $s = New-Object Drawing.Bitmap $cols, $rows; $g = [Drawing.Graphics]::FromImage($s); $g.InterpolationMode = 'HighQualityBicubic'; $g.DrawImage($b, (New-Object Drawing.Rectangle 0, 0, $cols, $rows), (New-Object Drawing.Rectangle $x0, $y0, ($x1 - $x0), ($y1 - $y0)), 'Pixel')
"$($b.Width)x$($b.Height)"; $c = ' .:-=+*#%@'
if ($cols -eq 110) { exit }
for ($y = 0; $y -lt $rows; $y++) { $l = ''; for ($x = 0; $x -lt $cols; $x++) { $l += $c[[int][math]::Floor($s.GetPixel($x, $y).GetBrightness() * 9.99)] }; $l }
