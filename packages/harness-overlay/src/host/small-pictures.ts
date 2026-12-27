// Small pictures of files for the phone's lists. Windows makes them itself:
// photos (also from an iPhone), videos and the first page of a PDF. Each is
// made once and kept until the file changes.

import { spawn } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdir, readdir, readFile, rm, stat } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";

const SHOWN = /\.(jpe?g|png|gif|webp|heic|heif|avif|bmp|tiff?|mp4|m4v|mov|avi|mkv|webm|pdf)$/i, BATCH = 24, KEEP = 6000;
/** Makes the pictures: one file each, or none where Windows has none to give. */
export type PictureMaker = (jobs: { path: string; target: string }[]) => Promise<void>;
interface Wanted { path: string; target: string; done: () => void }

export class SmallPictures {
  #waiting: Wanted[] = [];
  #making = new Map<string, Promise<void>>();
  #running = false;
  #none = new Set<string>();
  #swept = 0;
  constructor(readonly folder = join(homedir(), ".dsh", "hub-small-pictures"), readonly make: PictureMaker = windowsPictures) {}

  /** A JPEG, or nothing for a file without a picture. The caller checked `path`. */
  async get(path: string): Promise<Buffer | undefined> {
    if (!SHOWN.test(path)) return undefined;
    const info = await stat(path).catch(() => undefined);
    if (!info?.isFile()) return undefined;
    const key = createHash("sha256").update([path, info.size, Math.round(info.mtimeMs)].join("\n")).digest("hex"), target = join(this.folder, key + ".jpg");
    const kept = await readFile(target).catch(() => undefined);
    if (kept?.length) return kept;
    if (this.#none.has(key)) return undefined;
    let work = this.#making.get(key);
    if (!work) {
      work = new Promise<void>(done => this.#waiting.push({ path, target, done })).finally(() => this.#making.delete(key));
      this.#making.set(key, work); void this.#run();
    }
    await work;
    const made = await readFile(target).catch(() => undefined);
    if (!made?.length) { if (this.#none.size > 5000) this.#none.clear(); this.#none.add(key); return undefined; }
    return made;
  }

  /** One helper at a time; what is asked for meanwhile goes together in the next. */
  async #run() {
    if (this.#running) return; this.#running = true;
    try {
      await mkdir(this.folder, { recursive: true, mode: 0o700 }); void this.#sweep();
      await new Promise(done => setTimeout(done, 20));
      while (this.#waiting.length) {
        // The newest wishes first: that is what the phone shows now.
        const jobs = this.#waiting.splice(-BATCH);
        await this.make(jobs.map(({ path, target }) => ({ path, target }))).catch(() => {});
        for (const job of jobs) job.done();
      }
    } catch { for (const job of this.#waiting.splice(0)) job.done(); }
    finally { this.#running = false; if (this.#waiting.length) void this.#run(); }
  }

  async #sweep() {
    if (Date.now() - this.#swept < 24 * 3600_000) return; this.#swept = Date.now();
    const names = (await readdir(this.folder).catch(() => [] as string[])).filter(name => /^[a-f0-9]{64}\.jpg$/.test(name));
    if (names.length <= KEEP) return;
    const dated = await Promise.all(names.map(async name => ({ name, at: (await stat(join(this.folder, name)).catch(() => undefined))?.mtimeMs ?? 0 })));
    for (const { name } of dated.sort((a, b) => a.at - b.at).slice(0, names.length - KEEP / 2)) await rm(join(this.folder, name), { force: true }).catch(() => {});
  }
}

const SCRIPT = String.raw`
$ErrorActionPreference='Stop'
[Console]::InputEncoding=[Text.UTF8Encoding]::new($false)
Add-Type -AssemblyName System.Runtime.WindowsRuntime,System.Drawing
$null=[Windows.Storage.StorageFile,Windows.Storage,ContentType=WindowsRuntime]
$null=[Windows.Storage.FileProperties.StorageItemThumbnail,Windows.Storage,ContentType=WindowsRuntime]
$methods=[WindowsRuntimeSystemExtensions].GetMethods()|Where-Object{$_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1}
$asTask=@($methods|Where-Object{$_.GetParameters()[0].ParameterType.Name -like 'IAsyncOperation?1'})[0]
$asPlain=@($methods|Where-Object{$_.GetParameters()[0].ParameterType.Name -eq 'IAsyncAction'})[0]
function Wait-Result($operation,$type){$task=$asTask.MakeGenericMethod($type).Invoke($null,@($operation));if(-not $task.Wait(8000)){throw 'slow'};$task.Result}
function Save-Picture($stream,$target){
  $net=[IO.WindowsRuntimeStreamExtensions]::AsStreamForRead($stream);$image=[Drawing.Image]::FromStream($net)
  $flat=[Drawing.Bitmap]::new($image.Width,$image.Height);$draw=[Drawing.Graphics]::FromImage($flat)
  $draw.Clear([Drawing.Color]::White);$draw.DrawImage($image,0,0,$image.Width,$image.Height);$draw.Dispose();$image.Dispose()
  $flat.Save($target+'.tmp',[Drawing.Imaging.ImageFormat]::Jpeg);$flat.Dispose();Move-Item -LiteralPath ($target+'.tmp') -Destination $target -Force
}
while($null -ne ($line=[Console]::In.ReadLine())){
  $parts=$line.Split([char]9);if($parts.Count -ne 2){continue}
  try{
    $file=Wait-Result ([Windows.Storage.StorageFile]::GetFileFromPathAsync($parts[0])) ([Windows.Storage.StorageFile])
    if($parts[0] -like '*.pdf'){
      $null=[Windows.Data.Pdf.PdfDocument,Windows.Data.Pdf,ContentType=WindowsRuntime]
      $null=[Windows.Storage.Streams.InMemoryRandomAccessStream,Windows.Storage.Streams,ContentType=WindowsRuntime]
      $document=Wait-Result ([Windows.Data.Pdf.PdfDocument]::LoadFromFileAsync($file)) ([Windows.Data.Pdf.PdfDocument])
      $page=$document.GetPage(0);$stream=[Windows.Storage.Streams.InMemoryRandomAccessStream]::new()
      try{
        $options=[Windows.Data.Pdf.PdfPageRenderOptions]::new();$scale=320/[Math]::Max($page.Size.Width,$page.Size.Height)
        $options.DestinationWidth=[uint32]($page.Size.Width*$scale);$options.DestinationHeight=[uint32]($page.Size.Height*$scale)
        if($asPlain.Invoke($null,@($page.RenderToStreamAsync($stream,$options))).Wait(8000)){$stream.Seek(0);Save-Picture $stream $parts[1]}
      }finally{$stream.Dispose();$page.Dispose()}
    }else{
      $small=Wait-Result ($file.GetThumbnailAsync([Windows.Storage.FileProperties.ThumbnailMode]::SingleItem,320,[Windows.Storage.FileProperties.ThumbnailOptions]::ResizeThumbnail)) ([Windows.Storage.FileProperties.StorageItemThumbnail])
      if($null -ne $small){try{if($small.Type -eq 'Image'){Save-Picture $small $parts[1]}}finally{$small.Dispose()}}
    }
  }catch{}
}`;

export const windowsPictures: PictureMaker = jobs => new Promise((done, fail) => {
  if (process.platform !== "win32") { done(); return; }
  const child = spawn("powershell.exe", ["-NoLogo", "-NoProfile", "-NonInteractive", "-EncodedCommand", Buffer.from(SCRIPT, "utf16le").toString("base64")], { windowsHide: true, stdio: ["pipe", "ignore", "ignore"] });
  const timer = setTimeout(() => child.kill(), 60_000);
  child.on("error", error => { clearTimeout(timer); fail(error); }); child.on("close", () => { clearTimeout(timer); done(); });
  child.stdin.on("error", () => {}); child.stdin.end(jobs.map(job => job.path + "\t" + job.target).join("\n") + "\n", "utf8");
});
