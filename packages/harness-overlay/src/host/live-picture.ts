import {spawn, type ChildProcessWithoutNullStreams} from "node:child_process";
import {createHash} from "node:crypto";
import {mkdir, readdir, rm, writeFile} from "node:fs/promises";
import {join} from "node:path";

/**
 * The moving picture of this PC's screen. Windows tells the helper when the
 * screen changes (desktop duplication, which also works with no monitor), and
 * the helper answers each request with only the parts that changed since the
 * last answer to that viewer. Without desktop duplication it copies the screen.
 * Written for the C# 5 compiler that ships with Windows.
 */
const HELPER = String.raw`
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

public static class HubLivePicture {
  [StructLayout(LayoutKind.Sequential)] public struct TEXTURE { public int Width, Height, Mips, Array, Format, Samples, Quality, Usage, Bind, Cpu, Misc; }
  [StructLayout(LayoutKind.Sequential)] public struct FRAMEINFO { public long Present, Mouse; public int Frames, Coalesced, Masked, X, Y, Visible, Metadata, Shape; }
  [StructLayout(LayoutKind.Sequential)] public struct MAPPED { public IntPtr Data; public int Pitch, Depth; }
  [StructLayout(LayoutKind.Sequential)] public struct CURSORINFO { public int Size, Flags; public IntPtr Cursor; public int X, Y; }
  delegate int Query(IntPtr self, ref Guid id, out IntPtr found);
  delegate int Get(IntPtr self, out IntPtr found);
  delegate int GetAt(IntPtr self, int index, out IntPtr found);
  delegate int Duplicate(IntPtr self, IntPtr device, out IntPtr found);
  delegate int Acquire(IntPtr self, int ms, out FRAMEINFO info, out IntPtr resource);
  delegate int Plain(IntPtr self);
  delegate int MakeTexture(IntPtr self, ref TEXTURE wanted, IntPtr initial, out IntPtr made);
  delegate void CopyAll(IntPtr self, IntPtr to, IntPtr from);
  delegate void DescribeTexture(IntPtr self, out TEXTURE texture);
  delegate int MapIt(IntPtr self, IntPtr resource, int sub, int kind, int flags, out MAPPED mapped);
  delegate void UnmapIt(IntPtr self, IntPtr resource, int sub);
  [DllImport("d3d11.dll")] static extern int D3D11CreateDevice(IntPtr adapter, int kind, IntPtr software, uint flags, IntPtr levels, uint count, uint sdk, out IntPtr device, out int level, out IntPtr context);
  [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] static extern int GetSystemMetrics(int index);
  [DllImport("user32.dll")] static extern bool GetCursorInfo(ref CURSORINFO info);
  [DllImport("user32.dll")] static extern IntPtr LoadCursor(IntPtr instance, int name);
  [DllImport("user32.dll")] static extern IntPtr OpenInputDesktop(uint flags, bool inherit, uint access);
  [DllImport("user32.dll")] static extern bool SetThreadDesktop(IntPtr desktop);
  [DllImport("user32.dll")] static extern bool CloseDesktop(IntPtr desktop);
  [DllImport("kernel32.dll")] static extern uint SetThreadExecutionState(uint flags);
  [DllImport("msvcrt.dll", CallingConvention = CallingConvention.Cdecl)] static extern int memcmp(IntPtr a, IntPtr b, IntPtr bytes);
  static T Slot<T>(IntPtr o, int slot) { return (T)(object)Marshal.GetDelegateForFunctionPointer(Marshal.ReadIntPtr(Marshal.ReadIntPtr(o), slot * IntPtr.Size), typeof(T)); }
  static void Drop(ref IntPtr o) { if (o != IntPtr.Zero) { Marshal.Release(o); o = IntPtr.Zero; } }

  // ---- The newest picture of the screen, shared by every viewer ----------
  static readonly object gate = new object();
  static int[] pixels; static int width, height; static long version = 0; static string trouble = ""; static bool guarded = false;
  static int pointerX, pointerY, pointerKind;
  static readonly Stopwatch clock = Stopwatch.StartNew();
  static long wantedAt = -100000;
  static readonly AutoResetEvent wanted = new AutoResetEvent(false);

  static IntPtr device, context, output, copy, staging; static int stagingWidth, stagingHeight;
  static void Close() { Drop(ref copy); Drop(ref output); Drop(ref staging); Drop(ref context); Drop(ref device); }
  static bool Open() {
    Close(); IntPtr dxgi = IntPtr.Zero, adapter = IntPtr.Zero, any = IntPtr.Zero;
    try {
      int level; if (D3D11CreateDevice(IntPtr.Zero, 1, IntPtr.Zero, 0x20, IntPtr.Zero, 0, 7, out device, out level, out context) != 0) return false;
      var id = new Guid("54ec77fa-1377-44e6-8c32-88fd5f44c84c"); if (Slot<Query>(device, 0)(device, ref id, out dxgi) != 0) return false;
      if (Slot<Get>(dxgi, 7)(dxgi, out adapter) != 0) return false;
      if (Slot<GetAt>(adapter, 7)(adapter, 0, out any) != 0) return false;
      id = new Guid("00cddea8-939b-4b83-a340-a685226666cc"); if (Slot<Query>(any, 0)(any, ref id, out output) != 0) return false;
      return Slot<Duplicate>(output, 22)(output, device, out copy) == 0;
    } finally { Drop(ref any); Drop(ref adapter); Drop(ref dxgi); if (copy == IntPtr.Zero) Close(); }
  }
  /** True when the picture was read; false when nothing changed. Throws when the duplicate is lost. */
  static bool Next(int ms) {
    FRAMEINFO info; IntPtr resource; int code = Slot<Acquire>(copy, 8)(copy, ms, out info, out resource);
    if ((uint)code == 0x887A0027) return false;
    if (code != 0) throw new Exception("lost");
    IntPtr texture = IntPtr.Zero;
    try {
      if (info.Present == 0) return false;
      var id = new Guid("6f15aaf2-d208-4e89-9ab4-489535d34f9c"); if (Slot<Query>(resource, 0)(resource, ref id, out texture) != 0) throw new Exception("lost");
      TEXTURE t; Slot<DescribeTexture>(texture, 10)(texture, out t);
      if (t.Format != 87 || t.Width != GetSystemMetrics(0) || t.Height != GetSystemMetrics(1)) throw new Exception("shape");
      if (staging == IntPtr.Zero || stagingWidth != t.Width || stagingHeight != t.Height) {
        Drop(ref staging); var wantedTexture = new TEXTURE { Width = t.Width, Height = t.Height, Mips = 1, Array = 1, Format = 87, Samples = 1, Usage = 3, Cpu = 0x20000 };
        if (Slot<MakeTexture>(device, 5)(device, ref wantedTexture, IntPtr.Zero, out staging) != 0) throw new Exception("lost");
        stagingWidth = t.Width; stagingHeight = t.Height;
      }
      Slot<CopyAll>(context, 47)(context, staging, texture);
      MAPPED mapped; if (Slot<MapIt>(context, 14)(context, staging, 0, 1, 0, out mapped) != 0) throw new Exception("lost");
      try {
        var read = new int[t.Width * t.Height];
        for (int y = 0; y < t.Height; y++) Marshal.Copy(IntPtr.Add(mapped.Data, y * mapped.Pitch), read, y * t.Width, t.Width);
        if (Guarded()) throw new Exception("lost");
        Publish(read, t.Width, t.Height);
      } finally { Slot<UnmapIt>(context, 15)(context, staging, 0); }
      return true;
    } finally { Drop(ref texture); Drop(ref resource); Slot<Plain>(copy, 14)(copy); }
  }
  static void Publish(int[] read, int w, int h) { lock (gate) { pixels = read; width = w; height = h; version++; trouble = ""; guarded = false; Monitor.PulseAll(gate); } }
  static void Trouble(string text, bool behind) { lock (gate) { if (trouble != text) { trouble = text; guarded = behind; Monitor.PulseAll(gate); } } }
  /** Windows shows its permission prompt or lock screen, on a desktop that HUB may not open. A copy of the screen is black then. */
  static bool Guarded() { var shown = OpenInputDesktop(0, false, 0x1); if (shown == IntPtr.Zero) return true; CloseDesktop(shown); return false; }
  static void CopyScreen() {
    int w = GetSystemMetrics(0), h = GetSystemMetrics(1); if (w < 1 || h < 1) throw new Exception("Windows has no display to draw on right now.");
    using (var picture = new Bitmap(w, h, PixelFormat.Format32bppRgb)) {
      using (var g = Graphics.FromImage(picture)) g.CopyFromScreen(0, 0, 0, 0, new Size(w, h), CopyPixelOperation.SourceCopy);
      var data = picture.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format32bppRgb); var read = new int[w * h];
      try { Marshal.Copy(data.Scan0, read, 0, read.Length); } finally { picture.UnlockBits(data); }
      bool same; lock (gate) same = pixels != null && pixels.Length == read.Length && width == w && trouble == "" && Same(pixels, read);
      if (Guarded()) throw new Exception("guarded");
      if (!same) Publish(read, w, h);
    }
  }
  static bool Same(int[] a, int[] b) {
    var x = GCHandle.Alloc(a, GCHandleType.Pinned); var y = GCHandle.Alloc(b, GCHandleType.Pinned);
    try { return memcmp(x.AddrOfPinnedObject(), y.AddrOfPinnedObject(), new IntPtr((long)a.Length * 4)) == 0; } finally { x.Free(); y.Free(); }
  }
  static readonly IntPtr beam = LoadCursor(IntPtr.Zero, 32513), hand = LoadCursor(IntPtr.Zero, 32649), wide = LoadCursor(IntPtr.Zero, 32644), tall = LoadCursor(IntPtr.Zero, 32645), wait = LoadCursor(IntPtr.Zero, 32514), start = LoadCursor(IntPtr.Zero, 32650);
  static void Pointer() {
    var info = new CURSORINFO(); info.Size = Marshal.SizeOf(typeof(CURSORINFO)); if (!GetCursorInfo(ref info)) return;
    int kind = info.Cursor == beam ? 2 : info.Cursor == hand ? 3 : info.Cursor == wide ? 4 : info.Cursor == tall ? 5 : info.Cursor == wait || info.Cursor == start ? 6 : 1;
    lock (gate) if (info.X != pointerX || info.Y != pointerY || kind != pointerKind) { pointerX = info.X; pointerY = info.Y; pointerKind = kind; Monitor.PulseAll(gate); }
  }
  /** Watches the screen while somebody asks for it, and lets go of it 5 seconds after the last question. */
  static void Watch() {
    bool open = false; long openAfter = 0; IntPtr joined = IntPtr.Zero;
    while (true) {
      if (clock.ElapsedMilliseconds - Interlocked.Read(ref wantedAt) > 5000) {
        if (open) { Close(); open = false; } SetThreadExecutionState(0x80000000); lock (gate) pixels = null; wanted.WaitOne(); openAfter = 0;
      }
      // Keeps the screen saver away while the screen is watched.
      SetThreadExecutionState(0x80000000 | 0x1 | 0x2);
      if (Guarded()) {
        if (open) { Close(); open = false; } openAfter = 0;
        Trouble("Windows is showing a permission or sign-in screen. HUB can only show it with its small extra program for administrator windows, installed once on the PC.", true); Thread.Sleep(100); continue;
      }
      try {
        if (!open && clock.ElapsedMilliseconds >= openAfter) {
          // The visible desktop is another one while the screen saver or the lock screen shows.
          var shown = OpenInputDesktop(0, false, 0x1ff);
          if (shown != IntPtr.Zero) { if (SetThreadDesktop(shown)) { if (joined != IntPtr.Zero) CloseDesktop(joined); joined = shown; } else CloseDesktop(shown); }
          open = Open(); openAfter = clock.ElapsedMilliseconds + 3000;
        }
        if (open) Next(15); else { CopyScreen(); Thread.Sleep(30); }
        Pointer();
      } catch (Exception e) {
        bool lost = open; Close(); open = false;
        if (lost) openAfter = clock.ElapsedMilliseconds + (e.Message == "shape" ? 3000 : 100);
        else if (!Guarded()) { Trouble("The PC screen cannot be captured right now.", false); Thread.Sleep(400); }
      }
    }
  }

  // ---- What each viewer has already been sent ----------------------------
  const int Side = 32;
  class Viewer { public int[] Sent; public int Width, Height; public long Seen = -1; public bool[] Rough; public long ChangedAt; public int X, Y, Kind; public string Trouble = ""; public int Limit; }
  static readonly Dictionary<int, Viewer> viewers = new Dictionary<int, Viewer>();
  static readonly ImageCodecInfo jpeg = ImageCodecInfo.GetImageEncoders().First(e => e.MimeType == "image/jpeg");

  static bool[] Compare(int[] now, int[] before, int w, int h, out int count) {
    int across = (w + Side - 1) / Side, down = (h + Side - 1) / Side; var changed = new bool[across * down]; count = 0;
    var a = GCHandle.Alloc(now, GCHandleType.Pinned); var b = GCHandle.Alloc(before, GCHandleType.Pinned);
    try {
      long x = a.AddrOfPinnedObject().ToInt64(), y = b.AddrOfPinnedObject().ToInt64(); var line = new IntPtr((long)w * 4);
      for (int row = 0; row < h; row++) {
        long at = (long)row * w * 4; if (memcmp(new IntPtr(x + at), new IntPtr(y + at), line) == 0) continue;
        for (int t = 0; t < across; t++) { int k = row / Side * across + t; if (changed[k]) continue; int left = t * Side, wide = Math.Min(Side, w - left);
          if (memcmp(new IntPtr(x + at + left * 4), new IntPtr(y + at + left * 4), new IntPtr(wide * 4)) != 0) { changed[k] = true; count++; } }
      }
    } finally { a.Free(); b.Free(); }
    return changed;
  }
  /** Joins changed squares into a few rectangles. */
  static List<Rectangle> Areas(bool[] changed, int w, int h) {
    int across = (w + Side - 1) / Side, down = (h + Side - 1) / Side; var done = new List<Rectangle>();
    for (int y = 0; y < down; y++) for (int x = 0; x < across; x++) {
      if (!changed[y * across + x]) continue;
      int from = x, to = x; for (int next = x + 1; next < across && next <= to + 3; next++) if (changed[y * across + next]) to = next; x = to;
      var run = new Rectangle(from, y, to - from + 1, 1); done.Add(run);
    }
    // Every area costs some 600 bytes of its own, so near ones are joined and
    // far ones are not: a few spinners must not resend everything between them.
    for (int i = 0; i < done.Count; i++) for (int k = done.Count - 1; k > i; k--) {
      var both = Rectangle.Union(done[i], done[k]); if (!done[i].IntersectsWith(done[k]) && both.Width * both.Height > done[i].Width * done[i].Height + done[k].Width * done[k].Height + 6) continue;
      done[i] = both; done.RemoveAt(k); k = done.Count;
    }
    if (done.Count > 40 || done.Sum(r => r.Width * r.Height) * 10 > across * down * 8) { var all = done.Aggregate(Rectangle.Union); done.Clear(); done.Add(all); }
    return done.Select(r => Rectangle.Intersect(new Rectangle(r.X * Side, r.Y * Side, r.Width * Side, r.Height * Side), new Rectangle(0, 0, w, h))).ToList();
  }
  static byte[] Encode(Bitmap picture, int quality) {
    using (var options = new EncoderParameters(1)) using (var memory = new MemoryStream()) { options.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, (long)quality); picture.Save(memory, jpeg, options); return memory.ToArray(); }
  }
  static byte[] Answer(int id, int limit, int quality, int waitMs, bool whole) {
    Viewer v; lock (viewers) { if (!viewers.TryGetValue(id, out v)) viewers[id] = v = new Viewer(); }
    int[] now; int w, h; long seen; string problem; bool behind; long until = clock.ElapsedMilliseconds + waitMs; if (v.Limit != limit) whole = true;
    lock (gate) {
      while (true) {
        bool fine = pixels != null && trouble == ""; bool fresh = fine && version != v.Seen;
        bool rough = fine && v.Rough != null && clock.ElapsedMilliseconds - v.ChangedAt > 350;
        bool moved = fine && (pointerX != v.X || pointerY != v.Y || pointerKind != v.Kind);
        if (fresh || rough || moved || (whole && fine) || (trouble != "" && trouble != v.Trouble)) break;
        long left = until - clock.ElapsedMilliseconds; if (left <= 0) break;
        Monitor.Wait(gate, (int)Math.Min(left, v.Rough != null ? 100 : left)); Interlocked.Exchange(ref wantedAt, clock.ElapsedMilliseconds);
      }
      now = pixels; w = width; h = height; seen = version; problem = pixels == null && trouble == "" ? "The PC screen is starting." : trouble; behind = guarded; v.X = pointerX; v.Y = pointerY; v.Kind = pointerKind; v.Trouble = trouble;
    }
    if (problem != "") { v.Sent = null; v.Seen = -1; var text = Encoding.UTF8.GetBytes(problem); var said = new byte[text.Length + 1]; said[0] = (byte)(behind ? 0x81 : 0x80); text.CopyTo(said, 1); return said; }
    v.Limit = limit; whole = whole || v.Sent == null || v.Width != w || v.Height != h;
    double scale = limit > 0 && limit < w ? (double)limit / w : 1; int outWidth = Math.Max(1, (int)(w * scale)), outHeight = Math.Max(1, (int)(h * scale));
    var areas = new List<Rectangle>(); var all = new Rectangle(0, 0, w, h); int used = quality;
    if (whole) { areas.Add(all); v.Rough = null; v.ChangedAt = clock.ElapsedMilliseconds; }
    else if (seen != v.Seen) {
      int count; var changed = Compare(now, v.Sent, w, h, out count);
      if (count > 0) { v.ChangedAt = clock.ElapsedMilliseconds; if (scale < 1) areas.Add(all); else { areas = Areas(changed, w, h); if (areas.Sum(r => (long)r.Width * r.Height) * 4 > (long)w * h) used = Math.Min(used, 45); if (used < 70) { if (v.Rough == null) v.Rough = new bool[changed.Length]; for (int i = 0; i < changed.Length; i++) v.Rough[i] |= changed[i]; } } }
    }
    if (whole && quality < 70 && scale == 1) v.Rough = Enumerable.Repeat(true, ((w + Side - 1) / Side) * ((h + Side - 1) / Side)).ToArray();
    // The screen is still: send what was coarse again, in good quality.
    if (areas.Count == 0 && v.Rough != null && clock.ElapsedMilliseconds - v.ChangedAt > 350) { areas = Areas(v.Rough, w, h); v.Rough = null; used = 80; }
    v.Sent = now; v.Width = w; v.Height = h; v.Seen = seen;
    using (var memory = new MemoryStream()) using (var o = new BinaryWriter(memory)) {
      o.Write((byte)(whole ? 1 : 0)); o.Write((ushort)w); o.Write((ushort)h); o.Write((ushort)outWidth); o.Write((ushort)outHeight); o.Write((short)v.X); o.Write((short)v.Y); o.Write((byte)v.Kind); o.Write((byte)areas.Count);
      if (areas.Count > 0) {
        var pin = GCHandle.Alloc(now, GCHandleType.Pinned);
        try {
          foreach (var r in areas) using (var source = new Bitmap(r.Width, r.Height, w * 4, PixelFormat.Format32bppRgb, new IntPtr(pin.AddrOfPinnedObject().ToInt64() + ((long)r.Y * w + r.X) * 4))) {
            byte[] data; var place = r;
            if (scale < 1) { place = new Rectangle(0, 0, outWidth, outHeight); using (var small = new Bitmap(outWidth, outHeight, PixelFormat.Format24bppRgb)) { using (var g = Graphics.FromImage(small)) { g.InterpolationMode = InterpolationMode.HighQualityBilinear; g.PixelOffsetMode = PixelOffsetMode.Half; g.DrawImage(source, 0, 0, outWidth, outHeight); } data = Encode(small, used); } }
            else data = Encode(source, used);
            o.Write((ushort)place.X); o.Write((ushort)place.Y); o.Write((ushort)place.Width); o.Write((ushort)place.Height); o.Write(data.Length); o.Write(data);
          }
        } finally { pin.Free(); }
      }
      o.Flush(); return memory.ToArray();
    }
  }

  // ---- Messages: a line in, a length, a number and bytes out --------------
  static Stream answers; static readonly object writing = new object();
  static void Write(int request, byte[] body) { lock (writing) { answers.Write(BitConverter.GetBytes(body.Length + 4), 0, 4); answers.Write(BitConverter.GetBytes(request), 0, 4); answers.Write(body, 0, body.Length); answers.Flush(); } }
  public static void Run() {
    SetProcessDPIAware(); ThreadPool.SetMinThreads(8, 8); answers = Console.OpenStandardOutput();
    var watch = new Thread(Watch); watch.IsBackground = true; watch.Start(); Write(0, new byte[0]);
    var input = new StreamReader(Console.OpenStandardInput(), new UTF8Encoding(false)); string line;
    while ((line = input.ReadLine()) != null) {
      var part = line.Split(' ');
      if (part[0] == "forget") { lock (viewers) viewers.Remove(int.Parse(part[1])); continue; }
      if (part[0] != "next") continue;
      int request = int.Parse(part[1]), id = int.Parse(part[2]), limit = int.Parse(part[3]), quality = int.Parse(part[4]), wait = int.Parse(part[5]); bool whole = part[6] == "1";
      Interlocked.Exchange(ref wantedAt, clock.ElapsedMilliseconds); wanted.Set();
      ThreadPool.QueueUserWorkItem(_ => { byte[] body; try { body = Answer(id, limit, quality, wait, whole); } catch (Exception e) { var text = Encoding.UTF8.GetBytes("The PC screen could not be read: " + e.Message); body = new byte[text.Length + 1]; body[0] = 0x80; text.CopyTo(body, 1); } try { Write(request, body); } catch { Environment.Exit(0); } });
    }
    Environment.Exit(0);
  }
}
`;

export interface PictureWish {
  /** Widest picture wanted; 0 is the screen's own size. */
  width: number;
  /** JPEG quality, 20 to 90. */
  quality: number;
  /** How long to wait for a change before answering "nothing new". */
  waitMs: number;
  /** Send everything, not only what changed. */
  whole?: boolean;
}

/** Where the picture comes from; tests use a scripted one. */
export interface PicturePort {
  /** The next picture for this viewer in the form the phone reads. Throws PictureTrouble when there is none. */
  next(viewer: number, wish: PictureWish): Promise<Buffer>;
  forget(viewer: number): void;
  dispose(): void;
}

/** The screen cannot be shown right now; the message is for the owner. */
export class PictureTrouble extends Error {}
/** Windows shows a screen of its own (a permission prompt, the lock screen), which HUB cannot see. */
export class PictureGuarded extends PictureTrouble {}

const REFERENCES = "System.Drawing, System.Core";
const launcher = (name: string) => `$ErrorActionPreference = 'Stop'
$dll = Join-Path $PSScriptRoot '${name}.dll'
Add-Type -AssemblyName ${REFERENCES}
if (-not (Test-Path $dll)) {
  $made = Join-Path $PSScriptRoot ('${name}-' + $PID + '.tmp.dll')
  Add-Type -ReferencedAssemblies ${REFERENCES} -OutputAssembly $made -OutputType Library -TypeDefinition ([IO.File]::ReadAllText((Join-Path $PSScriptRoot '${name}.cs')))
  try { Move-Item $made $dll -ErrorAction Stop } catch { if (-not (Test-Path $dll)) { throw } }
}
Add-Type -Path $dll
[HubLivePicture]::Run()
`;

type Waiter = {resolve(value: Buffer): void; reject(error: Error): void; timer: ReturnType<typeof setTimeout>};

/** The Windows picture helper: started when somebody watches, stopped a while after. */
export class WindowsPicture implements PicturePort {
  readonly #root: string;
  readonly #idleMs: number;
  #child?: ChildProcessWithoutNullStreams;
  #ready?: Promise<void>;
  #waiting = new Map<number, Waiter>();
  #next = 1;
  #idle?: ReturnType<typeof setTimeout>;

  constructor(root: string, idleMs = 60_000) { this.#root = root; this.#idleMs = idleMs; }

  #start(): Promise<void> {
    const starting = this.#ready ??= this.#launch();
    starting.catch(() => { if (this.#ready === starting) this.dispose(); });
    return starting;
  }

  async #launch(): Promise<void> {
    await mkdir(this.#root, {recursive: true});
    const name = "hub-live-" + createHash("sha256").update(HELPER).digest("hex").slice(0, 12);
    for (const old of await readdir(this.#root)) if (/^hub-live-/.test(old) && !old.startsWith(name)) await rm(join(this.#root, old), {force: true}).catch(() => {});
    await writeFile(join(this.#root, name + ".cs"), HELPER, "utf8");
    const script = join(this.#root, name + ".ps1");
    await writeFile(script, "\ufeff" + launcher(name), "utf8");
    const child = spawn("powershell.exe", ["-NoLogo", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", script], {windowsHide: true});
    this.#child = child;
    let complaint = "";
    child.stderr.on("data", chunk => { complaint = (complaint + chunk).slice(-600); });
    child.stdin.on("error", () => {});
    await new Promise<void>((resolve, reject) => {
      const timer = setTimeout(() => { reject(new PictureTrouble("The PC screen could not be started.")); child.kill(); }, 30_000);
      let parts: Buffer[] = [], held = 0;
      child.stdout.on("data", (chunk: Buffer) => {
        parts.push(chunk); held += chunk.length;
        while (held >= 4) {
          if (parts[0]!.length < 4) parts = [Buffer.concat(parts)];
          const size = parts[0]!.readUInt32LE(0);
          if (held < size + 4) return;
          const all = parts.length === 1 ? parts[0]! : Buffer.concat(parts), request = all.readUInt32LE(4), body = all.subarray(8, size + 4);
          held -= size + 4; parts = held ? [all.subarray(size + 4)] : [];
          if (!request) { clearTimeout(timer); resolve(); continue; }
          const waiter = this.#waiting.get(request);
          if (!waiter) continue;
          this.#waiting.delete(request); clearTimeout(waiter.timer);
          if (body[0]! & 0x80) waiter.reject(new (body[0] === 0x81 ? PictureGuarded : PictureTrouble)(body.subarray(1).toString("utf8")));
          else waiter.resolve(body);
        }
      });
      const gone = () => {
        clearTimeout(timer);
        const error = new PictureTrouble("The PC screen stopped." + (complaint ? " " + complaint.trim().split("\n")[0] : ""));
        reject(error);
        if (this.#child !== child) return;
        this.#child = undefined; this.#ready = undefined; this.#fail(error);
      };
      child.once("exit", gone); child.once("error", gone);
    });
  }
  #fail(error: Error) { for (const waiter of this.#waiting.values()) { clearTimeout(waiter.timer); waiter.reject(error); } this.#waiting.clear(); }

  async next(viewer: number, wish: PictureWish): Promise<Buffer> {
    clearTimeout(this.#idle);
    await this.#start();
    const child = this.#child, request = this.#next++;
    if (!child) throw new PictureTrouble("The PC screen stopped.");
    try {
      return await new Promise((resolve, reject) => {
        const timer = setTimeout(() => { this.#waiting.delete(request); reject(new PictureTrouble("The PC screen did not answer.")); child.kill(); }, wish.waitMs + 8_000);
        this.#waiting.set(request, {resolve, reject, timer});
        child.stdin.write(`next ${request} ${viewer} ${Math.trunc(wish.width)} ${Math.trunc(wish.quality)} ${Math.trunc(wish.waitMs)} ${wish.whole ? 1 : 0}\n`);
      });
    } finally {
      clearTimeout(this.#idle);
      if (!this.#waiting.size) { this.#idle = setTimeout(() => this.dispose(), this.#idleMs); this.#idle.unref?.(); }
    }
  }
  forget(viewer: number) { this.#child?.stdin.write(`forget ${viewer}\n`); }
  dispose() {
    clearTimeout(this.#idle);
    const child = this.#child; this.#child = undefined; this.#ready = undefined;
    this.#fail(new PictureTrouble("The PC screen stopped."));
    child?.stdin.end(); child?.kill();
  }
}
