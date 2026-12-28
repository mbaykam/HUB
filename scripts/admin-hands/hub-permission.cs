// Windows shows its permission prompt ("Do you want to allow this app to make
// changes?") and its lock screen on a desktop of their own, which only Windows
// itself can open. This one small program runs as Windows (SYSTEM), so that the
// owner can see and answer those screens in the PC screen of the iPhone app.
//
// It works only on that protected desktop, keeps no record of what it shows or
// types, opens no network port, and ends when the phone stops watching. Like
// hub-hands it answers HUB's own program of this Windows user.
// Written for the C# 5 compiler that ships with Windows.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.IO.Pipes;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using Map = System.Collections.Generic.Dictionary<string, object>;

/** From the background, where Windows starts it, into the owner's session, where the screen is. */
public static class HubPermission {
  [StructLayout(LayoutKind.Sequential)] struct SESSION { public int Id; public IntPtr Name; public int State; }
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct STARTUP { public int Size; public string Reserved, Desktop, Title; public int X, Y, Width, Height, XChars, YChars, Fill, Flags; public short Show, More; public IntPtr MoreData, In, Out, Error; }
  [StructLayout(LayoutKind.Sequential)] struct PROCESS { public IntPtr Process, Thread; public int Id, ThreadId; }
  [DllImport("wtsapi32.dll")] static extern bool WTSEnumerateSessions(IntPtr server, int reserved, int version, out IntPtr sessions, out int count);
  [DllImport("wtsapi32.dll")] static extern bool WTSQueryUserToken(int session, out IntPtr token);
  [DllImport("wtsapi32.dll")] static extern void WTSFreeMemory(IntPtr memory);
  [DllImport("advapi32.dll")] static extern bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);
  [DllImport("advapi32.dll")] static extern bool DuplicateTokenEx(IntPtr token, uint access, IntPtr security, int level, int kind, out IntPtr made);
  [DllImport("advapi32.dll")] static extern bool SetTokenInformation(IntPtr token, int info, ref int value, int size);
  [DllImport("advapi32.dll", CharSet = CharSet.Unicode)] static extern bool CreateProcessAsUser(IntPtr token, string program, StringBuilder command, IntPtr security, IntPtr threadSecurity, bool inherit, uint flags, IntPtr environment, string folder, ref STARTUP startup, out PROCESS made);
  [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
  [DllImport("kernel32.dll")] static extern uint WaitForSingleObject(IntPtr handle, uint ms);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);

  /** hub-permission.exe run|serve <pipe name> <owner> <HUB folder up to "app-", or one exact program> */
  static int Main(string[] args) {
    if (args.Length != 4) return 2;
    return args[0] == "run" ? Launch(args) : args[0] == "serve" ? Screens.Serve(args[1], args[2], args[3]) : 2;
  }
  static int Launch(string[] args) {
    int session = OwnersSession(args[2]); if (session < 0) return 4;
    IntPtr own, token; if (!OpenProcessToken(GetCurrentProcess(), 0x2, out own)) return 5;
    if (!DuplicateTokenEx(own, 0x2000000, IntPtr.Zero, 2, 1, out token) || !SetTokenInformation(token, 12, ref session, 4)) return 5;
    var startup = new STARTUP(); startup.Size = Marshal.SizeOf(typeof(STARTUP)); startup.Desktop = "winsta0\\winlogon"; PROCESS made;
    var program = Process.GetCurrentProcess().MainModule.FileName; var command = new StringBuilder("\"" + program + "\" serve \"" + args[1] + "\" " + args[2] + " \"" + args[3] + "\"");
    if (!CreateProcessAsUser(token, program, command, IntPtr.Zero, IntPtr.Zero, false, 0x08000000, IntPtr.Zero, Path.GetDirectoryName(program), ref startup, out made)) return 6;
    WaitForSingleObject(made.Process, 0xFFFFFFFF); return 0;
  }
  /** The session somebody uses right now, if it is the owner's; -1 otherwise. */
  static int OwnersSession(string owner) {
    IntPtr list; int count, found = -1; if (!WTSEnumerateSessions(IntPtr.Zero, 0, 1, out list, out count)) return -1;
    try {
      for (int i = 0; i < count && found < 0; i++) {
        var one = (SESSION)Marshal.PtrToStructure(IntPtr.Add(list, i * Marshal.SizeOf(typeof(SESSION))), typeof(SESSION)); IntPtr token;
        if (one.State != 0 || !WTSQueryUserToken(one.Id, out token)) continue;
        try { using (var who = new WindowsIdentity(token)) if (who.User.Value == owner) found = one.Id; } finally { CloseHandle(token); }
      }
    } finally { WTSFreeMemory(list); }
    return found;
  }
}

/** The protected desktop: its picture, and the owner's taps on it. */
public static class Screens {
  [StructLayout(LayoutKind.Sequential)] struct MOUSEINPUT { public int dx; public int dy; public uint mouseData; public uint dwFlags; public uint time; public IntPtr dwExtraInfo; }
  [StructLayout(LayoutKind.Sequential)] struct KEYBDINPUT { public ushort wVk; public ushort wScan; public uint dwFlags; public uint time; public IntPtr dwExtraInfo; }
  [StructLayout(LayoutKind.Explicit)] struct INPUTUNION { [FieldOffset(0)] public MOUSEINPUT mi; [FieldOffset(0)] public KEYBDINPUT ki; }
  [StructLayout(LayoutKind.Sequential)] struct INPUT { public uint type; public INPUTUNION u; }
  [StructLayout(LayoutKind.Sequential)] struct CURSORINFO { public int Size, Flags; public IntPtr Cursor; public int X, Y; }
  [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] static extern int GetSystemMetrics(int index);
  [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] static extern bool GetCursorInfo(ref CURSORINFO info);
  [DllImport("user32.dll")] static extern IntPtr LoadCursor(IntPtr instance, int name);
  [DllImport("user32.dll")] static extern uint SendInput(uint count, INPUT[] inputs, int size);
  [DllImport("user32.dll")] static extern uint MapVirtualKey(uint code, uint type);
  [DllImport("user32.dll")] static extern IntPtr OpenInputDesktop(uint flags, bool inherit, uint access);
  [DllImport("user32.dll")] static extern bool SetThreadDesktop(IntPtr desktop);
  [DllImport("user32.dll")] static extern bool CloseDesktop(IntPtr desktop);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool GetUserObjectInformation(IntPtr h, int index, StringBuilder text, int bytes, out int needed);
  [DllImport("kernel32.dll")] static extern bool GetNamedPipeClientProcessId(IntPtr pipe, out uint pid);
  [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool QueryFullProcessImageName(IntPtr process, uint flags, StringBuilder name, ref int size);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);

  const int WaitMs = 10000, QuietMs = 12000, LongestLine = 32768;
  static readonly Stopwatch clock = Stopwatch.StartNew();
  static long heard;

  public static int Serve(string name, string owner, string allowed) {
    SetProcessDPIAware(); NamedPipeServerStream pipe;
    try { pipe = new NamedPipeServerStream(name, PipeDirection.InOut, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous, 4096, 262144, Rights(owner)); } catch (IOException) { return 3; } catch (UnauthorizedAccessException) { return 3; }
    var watch = new Thread(() => { for (;;) { Thread.Sleep(500); if (pipe.IsConnected && clock.ElapsedMilliseconds - Interlocked.Read(ref heard) > QuietMs) Environment.Exit(0); } });
    watch.IsBackground = true; watch.Start();
    for (;;) {
      var waiting = pipe.BeginWaitForConnection(null, null);
      if (!waiting.AsyncWaitHandle.WaitOne(WaitMs)) return 0;
      Interlocked.Exchange(ref heard, clock.ElapsedMilliseconds);
      try { pipe.EndWaitForConnection(waiting); if (IsHub(pipe, allowed)) Talk(pipe); } catch (IOException) { } catch (ObjectDisposedException) { }
      fingers.Add(LetGo);
      try { pipe.Disconnect(); } catch (InvalidOperationException) { } catch (IOException) { }
    }
  }
  /** Only this Windows user, and never from another computer. */
  static PipeSecurity Rights(string owner) {
    var rights = new PipeSecurity();
    rights.AddAccessRule(new PipeAccessRule(new SecurityIdentifier(WellKnownSidType.NetworkSid, null), PipeAccessRights.FullControl, AccessControlType.Deny));
    rights.AddAccessRule(new PipeAccessRule(WindowsIdentity.GetCurrent().User, PipeAccessRights.FullControl, AccessControlType.Allow));
    rights.AddAccessRule(new PipeAccessRule(new SecurityIdentifier(owner), PipeAccessRights.ReadWrite, AccessControlType.Allow));
    return rights;
  }
  static bool IsHub(NamedPipeServerStream pipe, string allowed) {
    uint pid; if (!GetNamedPipeClientProcessId(pipe.SafePipeHandle.DangerousGetHandle(), out pid)) return false;
    var process = OpenProcess(0x1000, false, pid); if (process == IntPtr.Zero) return false;
    try {
      var text = new StringBuilder(2048); int size = 2048; if (!QueryFullProcessImageName(process, 0, text, ref size)) return false;
      var path = text.ToString();
      if (String.Equals(path, allowed, StringComparison.OrdinalIgnoreCase)) return true;
      if (!allowed.EndsWith("\\app-") || !path.StartsWith(allowed, StringComparison.OrdinalIgnoreCase)) return false;
      var rest = path.Substring(allowed.Length).Split('\\');
      return rest.Length == 2 && String.Equals(rest[1], "HUB.exe", StringComparison.OrdinalIgnoreCase);
    } finally { CloseHandle(process); }
  }

  // ---- A line in; a length and bytes out ------------------------------------
  static void Put(Stream to, byte[] body) { var whole = new byte[body.Length + 4]; BitConverter.GetBytes(body.Length).CopyTo(whole, 0); body.CopyTo(whole, 4); to.Write(whole, 0, whole.Length); to.Flush(); }
  static void Talk(Stream pipe) {
    var json = new JavaScriptSerializer(); var view = new View(); bool gone = false; Put(pipe, new byte[] { 0 });
    var input = new StreamReader(pipe, new UTF8Encoding(false)); string line;
    try {
      while ((line = input.ReadLine()) != null) {
        Interlocked.Exchange(ref heard, clock.ElapsedMilliseconds);
        if (line.Length == 0 || line.Length > LongestLine) continue;
        Map c; try { c = json.Deserialize<Map>(line); } catch (ArgumentException) { continue; } catch (InvalidOperationException) { continue; }
        if ((string)c["kind"] != "look") { fingers.Add(() => { if (fingers.Here()) Hand(c); else LetGo(); }); continue; }
        eyes.Add(() => { if (gone) return; try { Put(pipe, view.Look(true.Equals(c["whole"]), I(c, "quality"), I(c, "wait"), () => gone)); } catch (IOException) { } catch (ObjectDisposedException) { } catch (InvalidOperationException) { } });
      }
    } finally { gone = true; }
  }

  // Pictures and taps each have one thread, which moves to the protected desktop.
  class Worker {
    readonly Queue<Action> waiting = new Queue<Action>(); IntPtr joined;
    public Worker() { var thread = new Thread(Work); thread.IsBackground = true; thread.Start(); }
    public void Add(Action one) { lock (waiting) { waiting.Enqueue(one); Monitor.Pulse(waiting); } }
    void Work() { for (;;) { Action one; lock (waiting) { while (waiting.Count == 0) Monitor.Wait(waiting); one = waiting.Dequeue(); } try { one(); } catch (Exception) { } } }
    /** Moves to the desktop that shows right now; true when it is the protected one. */
    public bool Here() {
      var shown = OpenInputDesktop(0, false, 0x1ff); if (shown == IntPtr.Zero) return false;
      if (!SetThreadDesktop(shown)) { CloseDesktop(shown); return false; }
      if (joined != IntPtr.Zero) CloseDesktop(joined); joined = shown;
      var text = new StringBuilder(256); int needed; return GetUserObjectInformation(shown, 2, text, 512, out needed) && String.Equals(text.ToString(), "Winlogon", StringComparison.OrdinalIgnoreCase);
    }
  }
  static readonly Worker eyes = new Worker(), fingers = new Worker();

  // ---- The picture ----------------------------------------------------------
  static readonly ImageCodecInfo jpeg = ImageCodecInfo.GetImageEncoders().First(e => e.MimeType == "image/jpeg");
  static readonly IntPtr beam = LoadCursor(IntPtr.Zero, 32513), hand = LoadCursor(IntPtr.Zero, 32649);

  class View {
    int[] sent; int width, height, x, y; byte kind;
    /** What changed, in the form the phone reads (see live-picture.ts); nothing at all when the normal desktop is back. */
    public byte[] Look(bool whole, int quality, int waitMs, Func<bool> gone) {
      long until = clock.ElapsedMilliseconds + waitMs;
      for (;;) {
        if (!eyes.Here()) { sent = null; return new byte[0]; }
        int w = GetSystemMetrics(0), h = GetSystemMetrics(1); whole = whole || sent == null || w != width || h != height;
        var read = new int[w * h];
        using (var picture = new Bitmap(w, h, PixelFormat.Format32bppRgb)) {
          // Fails when Windows changes the desktop in that very moment; then look again where we are.
          try { using (var g = Graphics.FromImage(picture)) g.CopyFromScreen(0, 0, 0, 0, new Size(w, h), CopyPixelOperation.SourceCopy); }
          catch (Exception) { if (gone() || clock.ElapsedMilliseconds > until + 2000) return new byte[0]; Thread.Sleep(20); continue; }
          var data = picture.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format32bppRgb);
          try { Marshal.Copy(data.Scan0, read, 0, read.Length); } finally { picture.UnlockBits(data); }
          var area = whole ? new Rectangle(0, 0, w, h) : Changed(sent, read, w, h);
          var info = new CURSORINFO(); info.Size = Marshal.SizeOf(typeof(CURSORINFO)); GetCursorInfo(ref info); byte now = (byte)(info.Cursor == beam ? 2 : info.Cursor == hand ? 3 : 1);
          if (area.IsEmpty && info.X == x && info.Y == y && now == kind && clock.ElapsedMilliseconds < until && !gone()) { Thread.Sleep(50); continue; }
          // Gone while it was being read: what was read may be black.
          if (!eyes.Here()) { sent = null; return new byte[0]; }
          x = info.X; y = info.Y; kind = now; sent = read; width = w; height = h;
          using (var memory = new MemoryStream()) using (var o = new BinaryWriter(memory)) {
            o.Write((byte)(whole ? 1 : 0)); o.Write((ushort)w); o.Write((ushort)h); o.Write((ushort)w); o.Write((ushort)h); o.Write((short)x); o.Write((short)y); o.Write(kind); o.Write((byte)(area.IsEmpty ? 0 : 1));
            if (!area.IsEmpty) using (var part = picture.Clone(area, PixelFormat.Format24bppRgb)) using (var options = new EncoderParameters(1)) using (var made = new MemoryStream()) {
              options.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, (long)quality); part.Save(made, jpeg, options);
              o.Write((ushort)area.X); o.Write((ushort)area.Y); o.Write((ushort)area.Width); o.Write((ushort)area.Height); o.Write((int)made.Length); o.Write(made.ToArray());
            }
            o.Flush(); return memory.ToArray();
          }
        }
      }
    }
    static Rectangle Changed(int[] a, int[] b, int w, int h) {
      int left = w, right = -1, top = h, bottom = -1;
      for (int row = 0, at = 0; row < h; row++) for (int column = 0; column < w; column++, at++) if (a[at] != b[at]) { if (column < left) left = column; if (column > right) right = column; if (row < top) top = row; bottom = row; }
      return right < 0 ? Rectangle.Empty : Rectangle.FromLTRB(left, top, right + 1, bottom + 1);
    }
  }

  // ---- Mouse and keyboard, as in hub-hands -----------------------------------
  static readonly HashSet<string> buttons = new HashSet<string>(); static readonly List<ushort> heldKeys = new List<ushort>();
  static void Send(params INPUT[] inputs) { SendInput((uint)inputs.Length, inputs, Marshal.SizeOf(typeof(INPUT))); }
  static INPUT Mouse(uint flags, uint data) { var i = new INPUT(); i.type = 0; i.u.mi.dwFlags = flags; i.u.mi.mouseData = data; return i; }
  static INPUT Key(ushort vk, ushort scan, uint flags) { var i = new INPUT(); i.type = 1; i.u.ki.wVk = vk; i.u.ki.wScan = scan; i.u.ki.dwFlags = flags; return i; }
  static INPUT Press(ushort vk, uint flags) { return Key(vk, (ushort)MapVirtualKey(vk, 0), flags); }
  static uint Flag(string button, bool down) { return button == "right" ? (down ? 0x8u : 0x10u) : button == "middle" ? (down ? 0x20u : 0x40u) : (down ? 0x2u : 0x4u); }
  static int I(Map c, string key) { return Convert.ToInt32(c[key]); }
  static object[] List(object list) { return ((System.Collections.ArrayList)list).Cast<object>().ToArray(); }
  /** On whatever desktop shows now: the prompt may have closed under the finger. */
  static void LetGo() {
    if (buttons.Count + heldKeys.Count == 0) return; fingers.Here();
    foreach (var key in heldKeys) Send(Press(key, 2)); heldKeys.Clear();
    foreach (var button in buttons) Send(Mouse(Flag(button, false), 0)); buttons.Clear();
  }
  static void Hand(Map c) {
    switch ((string)c["kind"]) {
      case "move": SetCursorPos(I(c, "x"), I(c, "y")); return;
      case "down":
        if (c.ContainsKey("holding")) foreach (var one in List(c["holding"])) { var key = Convert.ToUInt16(one); heldKeys.Add(key); Send(Press(key, 0)); }
        buttons.Add((string)c["button"]); Send(Mouse(Flag((string)c["button"], true), 0)); return;
      case "up":
        if (buttons.Remove((string)c["button"])) Send(Mouse(Flag((string)c["button"], false), 0));
        foreach (var key in heldKeys) Send(Press(key, 2)); heldKeys.Clear(); return;
      case "wheel": Send(Mouse(true.Equals(c["horizontal"]) ? 0x1000u : 0x800u, unchecked((uint)I(c, "delta")))); return;
      case "text":
        foreach (char letter in (string)c["text"]) { if (letter == '\n') Send(Press(0x0D, 0), Press(0x0D, 2)); else if (letter != '\r') Send(Key(0, letter, 4), Key(0, letter, 6)); }
        return;
      case "keys": {
        var keys = List(c["keys"]).Select(Convert.ToUInt16).ToArray(); var extended = List(c["extended"]).Select(one => Convert.ToBoolean(one) ? 1u : 0u).ToArray();
        Send(keys.Select((key, i) => Press(key, extended[i])).ToArray()); Thread.Sleep(25); Send(keys.Select((key, i) => Press(key, extended[i] | 2u)).Reverse().ToArray()); return;
      }
      case "release": LetGo(); return;
    }
  }
}
