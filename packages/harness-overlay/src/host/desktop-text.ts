import {spawn} from "node:child_process";
import {randomUUID} from "node:crypto";
import {mkdir, rm, writeFile} from "node:fs/promises";
import {join} from "node:path";

/** One line of text in a picture of the screen, in that picture's pixels. */
export interface ScreenText {text: string; left: number; top: number; width: number; height: number}

// Windows' own text reader: on this PC, no model and no network.
const READER = String.raw`param([string]$Path)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null = [Windows.Storage.StorageFile, Windows.Storage, ContentType = WindowsRuntime]
$null = [Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType = WindowsRuntime]
$null = [Windows.Graphics.Imaging.BitmapDecoder, Windows.Foundation, ContentType = WindowsRuntime]
$asTask = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation${"`"}1' })[0]
function Wait-Async($operation, [Type]$type) { $task = $asTask.MakeGenericMethod($type).Invoke($null, @($operation)); if (-not $task.Wait(8000)) { throw 'Too slow' }; $task.Result }
$engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
if ($null -eq $engine) { '[]'; exit 0 }
$file = Wait-Async ([Windows.Storage.StorageFile]::GetFileFromPathAsync($Path)) ([Windows.Storage.StorageFile])
$stream = Wait-Async ($file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
try {
  $decoder = Wait-Async ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
  $bitmap = Wait-Async ($decoder.GetSoftwareBitmapAsync([Windows.Graphics.Imaging.BitmapPixelFormat]::Bgra8, [Windows.Graphics.Imaging.BitmapAlphaMode]::Premultiplied)) ([Windows.Graphics.Imaging.SoftwareBitmap])
  $result = Wait-Async ($engine.RecognizeAsync($bitmap)) ([Windows.Media.Ocr.OcrResult])
  $lines = @(foreach ($line in $result.Lines) {
    $l = 1e9; $t = 1e9; $r = 0; $b = 0
    foreach ($w in $line.Words) { $q = $w.BoundingRect; $l = [Math]::Min($l, $q.Left); $t = [Math]::Min($t, $q.Top); $r = [Math]::Max($r, $q.Right); $b = [Math]::Max($b, $q.Bottom) }
    @{ text = $line.Text; left = [int]$l; top = [int]$t; width = [int]($r - $l); height = [int]($b - $t) }
  })
  ConvertTo-Json -InputObject $lines -Compress
} finally { $stream.Dispose() }
`;

/** The lines of text in a picture; empty when Windows has no reader for the language. */
export async function readScreenText(root: string, picture: Buffer, signal: AbortSignal): Promise<ScreenText[]> {
  await mkdir(root, {recursive: true});
  const name = join(root, "hub-read-" + randomUUID()), script = name + ".ps1", file = name + ".png";
  try {
    await Promise.all([writeFile(script, "\ufeff" + READER, "utf8"), writeFile(file, picture)]);
    const text = await new Promise<string>((resolve, reject) => {
      const child = spawn("powershell.exe", ["-NoLogo", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", script, file], {windowsHide: true, signal: AbortSignal.any([signal, AbortSignal.timeout(12_000)])});
      const out: Buffer[] = []; let complaint = "";
      child.stdout.on("data", part => out.push(part)); child.stderr.on("data", part => { complaint = (complaint + part).slice(-300); });
      child.once("error", reject);
      child.once("close", code => code === 0 ? resolve(Buffer.concat(out).toString("utf8")) : reject(new Error("Windows could not read the text. " + complaint.trim())));
    });
    const lines = JSON.parse(text.replace(/^\ufeff/, "").trim() || "[]");
    return (Array.isArray(lines) ? lines : []).filter((l: any) => typeof l?.text === "string" && l.text.trim() && l.width > 0 && l.height > 0);
  } finally { await Promise.all([script, file].map(one => rm(one, {force: true}).catch(() => {}))); }
}
