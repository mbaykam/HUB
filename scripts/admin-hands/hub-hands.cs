// HUB's hands for administrator windows. Windows ignores clicks and keys that a
// normal program sends to a window with administrator rights, so this one small
// program has those rights. It can only move the pointer, click, scroll and
// type. It cannot start programs, open files or read anything.
//
// It runs only while the owner uses the PC from the iPhone, answers only to
// HUB's own program on this PC, and ends when HUB goes quiet.
// Written for the C# 5 compiler that ships with Windows.
using System;
using System.Collections.Generic;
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

public static class HubHands {
  [StructLayout(LayoutKind.Sequential)] struct MOUSEINPUT { public int dx; public int dy; public uint mouseData; public uint dwFlags; public uint time; public IntPtr dwExtraInfo; }
  [StructLayout(LayoutKind.Sequential)] struct KEYBDINPUT { public ushort wVk; public ushort wScan; public uint dwFlags; public uint time; public IntPtr dwExtraInfo; }
  [StructLayout(LayoutKind.Explicit)] struct INPUTUNION { [FieldOffset(0)] public MOUSEINPUT mi; [FieldOffset(0)] public KEYBDINPUT ki; }
  [StructLayout(LayoutKind.Sequential)] struct INPUT { public uint type; public INPUTUNION u; }
  [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll", SetLastError = true)] static extern uint SendInput(uint count, INPUT[] inputs, int size);
  [DllImport("user32.dll")] static extern uint MapVirtualKey(uint code, uint type);
  [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetNamedPipeClientProcessId(IntPtr pipe, out uint pid);
  [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool QueryFullProcessImageName(IntPtr process, uint flags, StringBuilder name, ref int size);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);

  const int WaitMs = 20000, QuietMs = 15000, LongestLine = 32768;
  static long heard;
  static readonly object hands = new object();
  static readonly HashSet<string> buttons = new HashSet<string>();
  static readonly List<ushort> heldKeys = new List<ushort>();

  /** hub-hands.exe <pipe name> <HUB folder up to "app-", or one exact program> */
  static int Main(string[] args) {
    if (args.Length != 2) return 2;
    SetProcessDPIAware();
    NamedPipeServerStream pipe;
    // One instance: when the name is already taken, this is not the one HUB talks to.
    try { pipe = new NamedPipeServerStream(args[0], PipeDirection.InOut, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous, 4096, 65536, Rights()); }
    catch { return 3; }
    var watch = new Thread(() => { for (;;) { Thread.Sleep(1000); if (pipe.IsConnected && Now() - Interlocked.Read(ref heard) > QuietMs) { LetGo(); Environment.Exit(0); } } });
    watch.IsBackground = true; watch.Start();
    for (;;) {
      var waiting = pipe.BeginWaitForConnection(null, null);
      if (!waiting.AsyncWaitHandle.WaitOne(WaitMs)) return 0;
      Interlocked.Exchange(ref heard, Now());
      try { pipe.EndWaitForConnection(waiting); if (IsHub(pipe, args[1])) Serve(pipe); } catch (IOException) { } catch (ObjectDisposedException) { return 0; }
      LetGo();
      try { pipe.Disconnect(); } catch (InvalidOperationException) { } catch (IOException) { }
    }
  }
  static long Now() { return Environment.TickCount & 0x7fffffff; }

  /** Only this Windows user, and never from another computer. */
  static PipeSecurity Rights() {
    var rights = new PipeSecurity();
    rights.AddAccessRule(new PipeAccessRule(new SecurityIdentifier(WellKnownSidType.NetworkSid, null), PipeAccessRights.FullControl, AccessControlType.Deny));
    rights.AddAccessRule(new PipeAccessRule(WindowsIdentity.GetCurrent().User, PipeAccessRights.ReadWrite, AccessControlType.Allow));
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

  static void Serve(NamedPipeServerStream pipe) {
    var json = new JavaScriptSerializer(); var output = new StreamWriter(pipe, new UTF8Encoding(false)); output.AutoFlush = true;
    output.WriteLine("{\"ready\":true}");
    var input = new StreamReader(pipe, new UTF8Encoding(false)); string line;
    while ((line = input.ReadLine()) != null) {
      Interlocked.Exchange(ref heard, Now());
      if (line.Length == 0 || line.Length > LongestLine) continue;
      try {
        var c = json.Deserialize<Map>(line);
        if ((string)c["kind"] == "beat") output.WriteLine("{\"beat\":true}"); else lock (hands) Hand(c);
      } catch (IOException) { throw; } catch { }
    }
  }

  // ---- Mouse and keyboard ------------------------------------------------
  static void Send(params INPUT[] inputs) { SendInput((uint)inputs.Length, inputs, Marshal.SizeOf(typeof(INPUT))); }
  static INPUT Mouse(uint flags, uint data) { var i = new INPUT(); i.type = 0; i.u.mi.dwFlags = flags; i.u.mi.mouseData = data; return i; }
  static INPUT Key(ushort vk, ushort scan, uint flags) { var i = new INPUT(); i.type = 1; i.u.ki.wVk = vk; i.u.ki.wScan = scan; i.u.ki.dwFlags = flags; return i; }
  static uint Flag(string button, bool down) { return button == "right" ? (down ? 0x8u : 0x10u) : button == "middle" ? (down ? 0x20u : 0x40u) : (down ? 0x2u : 0x4u); }
  static int I(Map c, string key) { return Convert.ToInt32(c[key]); }
  static object[] List(object list) { return ((System.Collections.ArrayList)list).Cast<object>().ToArray(); }
  static void LetGo() {
    lock (hands) {
      foreach (var key in heldKeys) Send(Key(key, (ushort)MapVirtualKey(key, 0), 2));
      heldKeys.Clear();
      foreach (var button in buttons) Send(Mouse(Flag(button, false), 0));
      buttons.Clear();
    }
  }
  static void Hand(Map c) {
    switch ((string)c["kind"]) {
      case "move": SetCursorPos(I(c, "x"), I(c, "y")); return;
      case "down":
        if (c.ContainsKey("holding")) foreach (var one in List(c["holding"])) { var key = Convert.ToUInt16(one); heldKeys.Add(key); Send(Key(key, (ushort)MapVirtualKey(key, 0), 0)); }
        buttons.Add((string)c["button"]); Send(Mouse(Flag((string)c["button"], true), 0)); return;
      case "up":
        buttons.Remove((string)c["button"]); Send(Mouse(Flag((string)c["button"], false), 0));
        foreach (var key in heldKeys) Send(Key(key, (ushort)MapVirtualKey(key, 0), 2));
        heldKeys.Clear(); return;
      case "wheel": Send(Mouse(true.Equals(c["horizontal"]) ? 0x1000u : 0x800u, unchecked((uint)I(c, "delta")))); return;
      case "text":
        foreach (char letter in (string)c["text"]) { if (letter == '\n') Send(Key(0x0D, 0x1C, 0), Key(0x0D, 0x1C, 2)); else if (letter != '\r') Send(Key(0, letter, 4), Key(0, letter, 6)); }
        return;
      case "keys": {
        var keys = List(c["keys"]).Select(Convert.ToUInt16).ToArray(); var extended = List(c["extended"]).Select(Convert.ToBoolean).ToArray();
        var down = new List<INPUT>(); var up = new List<INPUT>();
        for (int i = 0; i < keys.Length; i++) { ushort scan = (ushort)MapVirtualKey(keys[i], 0); uint flags = extended[i] ? 1u : 0u; down.Add(Key(keys[i], scan, flags)); up.Insert(0, Key(keys[i], scan, flags | 2u)); }
        Send(down.ToArray()); Thread.Sleep(25); Send(up.ToArray()); return;
      }
      case "release": LetGo(); return;
    }
  }
}
