import {spawn, type ChildProcessWithoutNullStreams} from "node:child_process";
import {createHash} from "node:crypto";
import {mkdir, readdir, rm, writeFile} from "node:fs/promises";
import {join} from "node:path";
import {createInterface} from "node:readline";

export interface DesktopWindow {
  handle: string;
  title: string;
  process: string;
  left: number;
  top: number;
  width: number;
  height: number;
  focused: boolean;
  minimized: boolean;
  /** Handle of the window this one belongs to: a dialog or a floating panel. */
  owner?: string;
}

/** A button, field or other control, in physical screen pixels. */
export interface DesktopControl {
  kind: string; name: string; left: number; top: number; width: number; height: number;
  /** "on", "off" or "selected" when the control says so. */
  state?: string;
}

/** What is at one point of the screen, or has the keyboard. */
export interface DesktopTarget {
  /** The control and what it sits in, innermost first. Empty when the app does not say. */
  path: {kind: string; name: string}[];
  password: boolean;
  handle: string;
  window: string;
  process: string;
}

export interface DesktopChange {
  /** False when the picture is the same as before the action. */
  changed: boolean;
  left: number; top: number; width: number; height: number;
  /** Part of the screen that is different, 0 to 1. */
  share: number;
}

export interface DesktopPicture {data: Buffer; mediaType: "image/png" | "image/jpeg"; width: number; height: number; tag: string}

export interface DesktopInputPort {
  /** Named controls of the front window and its open menus; empty when the app offers none or answers too slowly. */
  controls?(signal: AbortSignal): Promise<DesktopControl[]>;
  info(signal: AbortSignal): Promise<{width: number; height: number; cursorX: number; cursorY: number}>;
  windows(signal: AbortSignal): Promise<DesktopWindow[]>;
  run(command: DesktopCommand, signal: AbortSignal): Promise<{typed?: "seen" | "not seen" | "unknown"} | void>;
  at?(x: number, y: number, signal: AbortSignal): Promise<DesktopTarget | null>;
  focused?(signal: AbortSignal): Promise<DesktopTarget | null>;
  /** Remembers how the screen looks now, so settle can tell what an action changed. */
  mark?(signal: AbortSignal): Promise<void>;
  /** Waits at least minMs, then until the picture stops moving. */
  settle?(minMs: number, signal: AbortSignal): Promise<DesktopChange>;
  capture?(signal: AbortSignal, options?: CaptureOptions): Promise<DesktopPicture>;
  /** Whether a window title or a name in the front window contains this text. */
  sees?(text: string, signal: AbortSignal): Promise<boolean>;
  /** Closes a running screen saver so the screen can be captured; true when one was closed. */
  wake?(signal: AbortSignal): Promise<boolean>;
  dispose(): void;
}

/** One movement of the owner's own hand, sent from the phone. Points are physical screen pixels. */
export type DesktopHand =
  | {kind: "move"; x: number; y: number}
  /** "holding" keeps modifier keys (virtual-key codes) down until this button comes up. */
  | {kind: "down"; button: "left" | "right" | "middle"; holding?: number[]}
  | {kind: "up"; button: "left" | "right" | "middle"}
  /** 120 is one notch of a mouse wheel; smaller numbers scroll smoothly. */
  | {kind: "wheel"; delta: number; horizontal: boolean}
  | {kind: "text"; text: string}
  | {kind: "keys"; keys: number[]; extended: boolean[]}
  /** Lets go of every held button and modifier key. */
  | {kind: "release"};

/** area is the part of the screen wanted, in physical pixels; a small one comes back enlarged. */
export interface CaptureOptions {maxPixels?: number; jpeg?: boolean; area?: {left: number; top: number; width: number; height: number}}

export type DesktopCommand =
  /** With named, the control of that kind and name is pressed through Windows itself; the mouse is used when it cannot be. */
  | {op: "click"; x: number; y: number; button: "left" | "right" | "middle"; count: number; named?: {kind: string; name: string}}
  | {op: "move"; x: number; y: number}
  | {op: "drag"; x: number; y: number; x2: number; y2: number}
  | {op: "scroll"; x: number; y: number; amount: number; horizontal: boolean}
  | {op: "type"; text: string}
  | {op: "keys"; keys: number[]; extended: boolean[]}
  | {op: "focus"; handle: string}
  /** A web address, an existing file or folder, or shell:AppsFolder\\<id> for an installed program. */
  | {op: "open"; target: string}
  | {op: "window"; handle: string; to: "close" | "minimize" | "maximize" | "restore"};

/** The screen cannot be used at all right now; another way of taking the picture will not help. */
export class DesktopUnavailable extends Error {}
/** A window with administrator rights is in front; showing the desktop gets past it. */
export class DesktopBehind extends DesktopUnavailable {}

/**
 * The Windows side. Actions run one after another on their own thread; reading
 * the screen runs beside them, so the live view keeps moving while the
 * assistant types, and "stop" is heard in the middle of an action.
 * Written for the C# 5 compiler that ships with Windows.
 */
const HELPER = String.raw`
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Automation;
using System.Windows.Automation.Text;
using Map = System.Collections.Generic.Dictionary<string, object>;

public class Unavailable : Exception { public Unavailable(string message) : base(message) { } }
/** A window with administrator rights is in front: Windows ignores everything HUB does until another one is. */
public class Behind : Unavailable { public Behind(string message) : base(message) { } }

public static class HubDesktop {
  [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X; public int Y; }
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
  [StructLayout(LayoutKind.Sequential)] public struct MOUSEINPUT { public int dx; public int dy; public uint mouseData; public uint dwFlags; public uint time; public IntPtr dwExtraInfo; }
  [StructLayout(LayoutKind.Sequential)] public struct KEYBDINPUT { public ushort wVk; public ushort wScan; public uint dwFlags; public uint time; public IntPtr dwExtraInfo; }
  [StructLayout(LayoutKind.Explicit)] public struct INPUTUNION { [FieldOffset(0)] public MOUSEINPUT mi; [FieldOffset(0)] public KEYBDINPUT ki; }
  [StructLayout(LayoutKind.Sequential)] public struct INPUT { public uint type; public INPUTUNION u; }
  delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] static extern int GetSystemMetrics(int index);
  [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] static extern bool GetCursorPos(out POINT p);
  [DllImport("user32.dll", SetLastError = true)] static extern uint SendInput(uint count, INPUT[] inputs, int size);
  [DllImport("user32.dll")] static extern uint MapVirtualKey(uint code, uint type);
  [StructLayout(LayoutKind.Sequential)] struct GUITHREAD { public int Size, Flags; public IntPtr Active, Focus, Capture, Menu, Move, Caret; public RECT Rect; }
  [DllImport("user32.dll")] static extern bool GetGUIThreadInfo(uint thread, ref GUITHREAD info);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessageTimeout(IntPtr h, uint message, IntPtr w, string text, uint flags, uint ms, out IntPtr result);
  [DllImport("user32.dll")] static extern short GetAsyncKeyState(int key);
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] static extern bool BringWindowToTop(IntPtr h);
  [DllImport("user32.dll")] static extern void SwitchToThisWindow(IntPtr h, bool altTab);
  [DllImport("user32.dll")] static extern bool AttachThreadInput(uint from, uint to, bool attach);
  [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
  [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int command);
  [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] static extern bool IsWindow(IntPtr h);
  [DllImport("user32.dll")] static extern IntPtr GetLastActivePopup(IntPtr h);
  [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(POINT p);
  [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr h, uint flags);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder text, int max);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder text, int max);
  [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT rect);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint command);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc callback, IntPtr l);
  [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int attribute, out int value, int size);
  [DllImport("user32.dll")] static extern bool SystemParametersInfo(uint action, uint param, ref bool value, uint ini);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr OpenDesktop(string name, uint flags, bool inherit, uint access);
  [DllImport("user32.dll")] static extern IntPtr OpenInputDesktop(uint flags, bool inherit, uint access);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool GetUserObjectInformation(IntPtr h, int index, StringBuilder text, int bytes, out int needed);
  [DllImport("user32.dll")] static extern IntPtr GetThreadDesktop(uint thread);
  [DllImport("user32.dll")] static extern bool CloseDesktop(IntPtr desktop);
  [DllImport("user32.dll")] static extern bool EnumDesktopWindows(IntPtr desktop, EnumProc callback, IntPtr l);
  [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint message, IntPtr w, IntPtr l);
  [DllImport("kernel32.dll")] static extern uint SetThreadExecutionState(uint flags);
  [DllImport("winmm.dll")] static extern uint timeBeginPeriod(uint ms);
  [DllImport("winmm.dll")] static extern uint timeEndPeriod(uint ms);
  [DllImport("wtsapi32.dll", CharSet = CharSet.Unicode)] static extern bool WTSQuerySessionInformation(IntPtr server, int session, int info, out IntPtr buffer, out int bytes);
  [DllImport("wtsapi32.dll")] static extern void WTSFreeMemory(IntPtr memory);
  [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
  [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
  [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);
  [DllImport("advapi32.dll")] static extern bool GetTokenInformation(IntPtr token, int info, out int value, int size, out int needed);

  // ---- Messages ----------------------------------------------------------
  static readonly object outLock = new object();
  static StreamWriter output;
  static volatile int stopped = 0;
  static int current = 0;
  static readonly BlockingCollection<Map> actions = new BlockingCollection<Map>();
  static JavaScriptSerializer Json() { return new JavaScriptSerializer { MaxJsonLength = int.MaxValue }; }
  static void Write(string line) { lock (outLock) { output.WriteLine(line); output.Flush(); } }
  static void Reply(Map c) {
    var answer = new Map(); answer["id"] = c["id"];
    try { answer["value"] = Do((string)c["op"], c); answer["ok"] = true; }
    catch (Exception e) { answer["ok"] = false; answer["error"] = e.Message; answer["unavailable"] = e is Unavailable; answer["behind"] = e is Behind; }
    Write(Json().Serialize(answer));
  }
  static readonly HashSet<string> queued = new HashSet<string> { "click", "move", "drag", "scroll", "type", "keys", "focus", "wake", "mark", "settle", "aside", "open", "window" };
  public static void Run() {
    SetProcessDPIAware();
    output = new StreamWriter(Console.OpenStandardOutput(), new UTF8Encoding(false));
    ThreadPool.SetMinThreads(8, 8);
    var worker = new Thread(() => { foreach (var c in actions.GetConsumingEnumerable()) { current = Convert.ToInt32(c["id"]); Reply(c); current = 0; } });
    worker.IsBackground = true; worker.Start();
    Write("{\"ready\":true}");
    var input = new StreamReader(Console.OpenStandardInput(), new UTF8Encoding(false));
    string line;
    while ((line = input.ReadLine()) != null) {
      if (line.Trim().Length == 0) continue;
      var c = Json().Deserialize<Map>(line); var op = (string)c["op"];
      if (op == "stop") { stopped = Convert.ToInt32(c["target"]); continue; }
      if (op == "hand") { Hand(c); continue; }
      if (queued.Contains(op)) actions.Add(c); else ThreadPool.QueueUserWorkItem(_ => Reply(c));
    }
    // HUB has gone: let go of anything still held.
    Release(); Environment.Exit(0);
  }
  static int I(Map c, string key) { return Convert.ToInt32(c[key]); }
  static object Do(string op, Map c) {
    switch (op) {
      case "info": { POINT p; GetCursorPos(out p); return new Map { {"width", GetSystemMetrics(0)}, {"height", GetSystemMetrics(1)}, {"cursorX", p.X}, {"cursorY", p.Y} }; }
      case "windows": return Windows();
      case "controls": return HubControls.List(I(c, "budget"));
      case "at": return Limited(() => HubControls.At(I(c, "x"), I(c, "y")), 900);
      case "focused": return Limited(() => HubControls.Focused(), 900);
      case "frame": return Frame(I(c, "maxPixels"), (bool)c["jpeg"], c.ContainsKey("width") ? new Rectangle(I(c, "left"), I(c, "top"), I(c, "width"), I(c, "height")) : Rectangle.Empty);
      case "sees": return true.Equals(Limited(() => TitleHas((string)c["text"]) || HubControls.Sees((string)c["text"]), 2500));
      case "wake": return Wake();
      case "aside": Ready(false); return Aside();
      case "mark": Ready(false); marked = Tiles(); wrote = false; return null;
      case "settle": return Settle(I(c, "min"));
      case "click": Ready(true); if (c.ContainsKey("named") && Press(I(c, "x"), I(c, "y"), (Map)c["named"])) return null; Click(I(c, "x"), I(c, "y"), (string)c["button"], I(c, "count")); return null;
      case "move": Ready(false); MoveTo(I(c, "x"), I(c, "y")); return null;
      case "drag": Ready(true); Drag(I(c, "x"), I(c, "y"), I(c, "x2"), I(c, "y2")); return null;
      case "scroll": Ready(true); Scroll(I(c, "x"), I(c, "y"), I(c, "amount"), (bool)c["horizontal"]); return null;
      case "type": Ready(true); wrote = true; return Type((string)c["text"]);
      case "keys": Ready(true); wrote = true; Keys(Numbers(c["keys"]), Flags(c["extended"])); return null;
      case "focus": Ready(false); Focus(Convert.ToInt64(c["handle"])); return null;
      case "open": Ready(false); Open((string)c["target"]); return null;
      case "window": Ready(false); Change(Convert.ToInt64(c["handle"]), (string)c["to"]); return null;
      default: throw new Exception("Unknown desktop operation");
    }
  }
  // An app that hangs would hang the question too, so it is given up on.
  static object Limited(Func<object> ask, int ms) {
    object found = null; var worker = new Thread(() => { try { found = ask(); } catch { } });
    worker.IsBackground = true; worker.Start(); worker.Join(ms); return found;
  }
  static void Check() { if (current != 0 && stopped == current) { Release(); throw new Exception("Stopped."); } }
  static void Pause(int ms) { for (int left = ms; left > 0; left -= 20) { Check(); Thread.Sleep(Math.Min(20, left)); } Check(); }

  // ---- Can the screen be used? -------------------------------------------
  static string Name(IntPtr desktop) { var text = new StringBuilder(256); int needed; return GetUserObjectInformation(desktop, 2, text, 512, out needed) ? text.ToString() : ""; }
  static bool Disconnected() {
    IntPtr buffer; int bytes; bool gone = false;
    if (WTSQuerySessionInformation(IntPtr.Zero, -1, 8, out buffer, out bytes)) { gone = Marshal.ReadInt32(buffer) == 4; WTSFreeMemory(buffer); }
    return gone;
  }
  static void Ready(bool acts) {
    Check();
    if (ScreenSaverRunning()) Wake();
    // Keeps the screen saver away while the assistant works.
    SetThreadExecutionState(0x1 | 0x2);
    var shown = OpenInputDesktop(0, false, 0x1); var name = shown == IntPtr.Zero ? "Winlogon" : Name(shown); if (shown != IntPtr.Zero) CloseDesktop(shown);
    if (name.Length > 0 && !String.Equals(name, Name(GetThreadDesktop(GetCurrentThreadId())), StringComparison.OrdinalIgnoreCase))
      throw new Unavailable("Windows is showing its lock, sign-in or permission screen. No program can see or press anything there, so nothing was done. It has to be answered by the user.");
    if (Disconnected()) throw new Unavailable("The Windows session on this PC is disconnected (a remote desktop window was closed), so it has no screen. Nothing was done. It works again after a restart or a new remote desktop connection.");
    if (GetSystemMetrics(0) < 1 || GetSystemMetrics(80) < 1) throw new Unavailable("Windows has no display to draw on right now. Nothing was done.");
    if (acts) {
      if (Blocked()) throw new Behind("The window in front runs as administrator, and Windows ignores clicks and keys from HUB there. Nothing was done. Bring another window to the front, or tell the user.");
    }
  }
  static bool Blocked() { uint pid; GetWindowThreadProcessId(GetForegroundWindow(), out pid); return pid != 0 && Elevated(pid) && !Elevated(0); }
  // While such a window is in front not even the pointer can be moved. Windows
  // Explorer can still show the desktop when asked, as its own button does.
  // The window stays open; the taskbar brings it back.
  static bool Aside() {
    if (!Blocked()) return false;
    var worker = new Thread(() => { try { var type = System.Type.GetTypeFromProgID("Shell.Application"); var shell = Activator.CreateInstance(type); type.InvokeMember("ToggleDesktop", System.Reflection.BindingFlags.InvokeMethod, null, shell, null); } catch { } });
    worker.SetApartmentState(ApartmentState.STA); worker.IsBackground = true; worker.Start(); worker.Join(3000);
    for (int i = 0; i < 60 && Blocked(); i++) Pause(25);
    if (Blocked()) throw new Behind("The administrator window stayed in front. It has to be closed on the PC.");
    return true;
  }
  static bool Elevated(uint pid) {
    var process = pid == 0 ? GetCurrentProcess() : OpenProcess(0x1000, false, pid);
    if (process == IntPtr.Zero) return false;
    try {
      IntPtr token; if (!OpenProcessToken(process, 0x8, out token)) return pid != 0 && Marshal.GetLastWin32Error() == 5;
      try { int value, needed; return GetTokenInformation(token, 20, out value, 4, out needed) && value != 0; } finally { CloseHandle(token); }
    } finally { if (pid != 0) CloseHandle(process); }
  }
  static bool ScreenSaverRunning() { bool running = false; SystemParametersInfo(0x0072, 0, ref running, 0); return running; }
  // While the screen saver runs, it owns its own desktop and every capture of
  // the screen fails. Closing it is what moving the mouse would do. A screen
  // saver that locks the PC still ends at the lock screen.
  static bool Wake() {
    if (!ScreenSaverRunning()) return false;
    var desktop = OpenDesktop("Screen-saver", 0, false, 0x0001 | 0x0040 | 0x0080);
    if (desktop != IntPtr.Zero) {
      try { EnumDesktopWindows(desktop, (h, l) => { if (IsWindowVisible(h)) PostMessage(h, 0x0010, IntPtr.Zero, IntPtr.Zero); return true; }, IntPtr.Zero); }
      finally { CloseDesktop(desktop); }
    }
    for (int i = 0; i < 40 && ScreenSaverRunning(); i++) Thread.Sleep(50);
    if (ScreenSaverRunning()) throw new Unavailable("The screen saver did not close, so the screen cannot be captured.");
    Thread.Sleep(250);
    return true;
  }

  // ---- Mouse and keyboard ------------------------------------------------
  static void Send(params INPUT[] inputs) {
    if (SendInput((uint)inputs.Length, inputs, Marshal.SizeOf(typeof(INPUT))) != inputs.Length)
      throw new Exception("Windows refused the input. The screen may be locked or a higher-privilege window is in front.");
  }
  static INPUT Mouse(uint flags, uint data) { var i = new INPUT(); i.type = 0; i.u.mi.dwFlags = flags; i.u.mi.mouseData = data; return i; }
  static INPUT Key(ushort vk, ushort scan, uint flags) { var i = new INPUT(); i.type = 1; i.u.ki.wVk = vk; i.u.ki.wScan = scan; i.u.ki.dwFlags = flags; return i; }
  static bool holding = false;
  // Modifier keys pressed for one click of the owner's hand.
  static readonly List<ushort> heldKeys = new List<ushort>();
  static void DropKeys() { var keys = heldKeys.ToArray(); heldKeys.Clear(); foreach (var key in keys) try { Send(Key(key, (ushort)MapVirtualKey(key, 0), 2)); } catch { } }
  static void Release() {
    DropKeys();
    if (holding) { holding = false; try { Send(Mouse(0x4, 0)); } catch { } }
    foreach (var key in new ushort[] { 0x10, 0x11, 0x12, 0x5B }) if ((GetAsyncKeyState(key) & 0x8000) != 0) try { Send(Key(key, 0, 2)); } catch { }
  }
  static void MoveTo(int x, int y) { if (!SetCursorPos(x, y)) throw new Exception("Windows did not move the pointer."); }
  static void Click(int x, int y, string button, int count) {
    MoveTo(x, y); Pause(30);
    uint down = button == "right" ? 0x8u : button == "middle" ? 0x20u : 0x2u;
    uint up = button == "right" ? 0x10u : button == "middle" ? 0x40u : 0x4u;
    for (int n = 0; n < count; n++) { if (n > 0) Thread.Sleep(40); Send(Mouse(down, 0), Mouse(up, 0)); }
  }
  // The pointer goes there too, so that whoever watches sees what is pressed.
  // A button that opens a question only answers once that is closed: it was
  // pressed, so it is not pressed a second time with the mouse.
  static bool Press(int x, int y, Map named) {
    MoveTo(x, y); Pause(30); var press = Limited(() => HubControls.Presser(x, y, (string)named["kind"], (string)named["name"]), 900) as Action; if (press == null) return false;
    bool refused = false; var worker = new Thread(() => { try { press(); } catch (ElementNotEnabledException) { refused = true; } catch (ElementNotAvailableException) { refused = true; } catch (InvalidOperationException) { refused = true; } catch { } });
    Check(); worker.IsBackground = true; worker.Start(); worker.Join(1200); return !refused;
  }
  static bool TitleHas(string text) { bool found = false; EnumWindows((h, l) => { if (Shown(h) && Text(h).IndexOf(text, StringComparison.CurrentCultureIgnoreCase) >= 0) found = true; return !found; }, IntPtr.Zero); return found; }
  static void Drag(int x, int y, int x2, int y2) {
    MoveTo(x, y); Pause(40); Send(Mouse(0x2, 0)); holding = true;
    try {
      Pause(60);
      for (int s = 1; s <= 20; s++) { MoveTo(x + (x2 - x) * s / 20, y + (y2 - y) * s / 20); Pause(12); }
      Pause(80);
    } finally { if (holding) { holding = false; Send(Mouse(0x4, 0)); } }
  }
  static void Scroll(int x, int y, int amount, bool horizontal) {
    MoveTo(x, y); Pause(20);
    for (int n = 0; n < Math.Abs(amount); n++) { Check(); Send(Mouse(horizontal ? 0x1000u : 0x800u, unchecked((uint)(Math.Sign(amount) * 120)))); Thread.Sleep(8); }
  }
  // One movement of the owner's hand, straight from the phone: no checks and
  // no waiting. Failures answer; success stays silent so a stream stays fast.
  static void Hand(Map c) {
    try {
      var kind = (string)c["kind"];
      if (kind == "ready") Ready(true);
      else if (kind == "move") MoveTo(I(c, "x"), I(c, "y"));
      else if (kind == "down" || kind == "up") {
        var button = (string)c["button"]; bool down = kind == "down";
        bool pressed = false;
        try {
          if (down && c.ContainsKey("holding")) foreach (var key in Numbers(c["holding"])) { heldKeys.Add((ushort)key); Send(Key((ushort)key, (ushort)MapVirtualKey((uint)key, 0), 0)); }
          Send(Mouse(button == "right" ? (down ? 0x8u : 0x10u) : button == "middle" ? (down ? 0x20u : 0x40u) : (down ? 0x2u : 0x4u), 0)); pressed = down;
          if (button != "right" && button != "middle") holding = down;
        } finally { if (!pressed) DropKeys(); }
      } else if (kind == "wheel") Send(Mouse((bool)c["horizontal"] ? 0x1000u : 0x800u, unchecked((uint)I(c, "delta"))));
      else if (kind == "text") foreach (char letter in (string)c["text"]) { if (letter == '\n') Send(Key(0x0D, 0x1C, 0), Key(0x0D, 0x1C, 2)); else if (letter != '\r') Send(Key(0, letter, 4), Key(0, letter, 6)); }
      else if (kind == "keys") Keys(Numbers(c["keys"]), Flags(c["extended"]));
      else if (kind == "release") Release();
      if (c.ContainsKey("id")) Write(Json().Serialize(new Map { {"id", c["id"]}, {"ok", true} }));
    } catch (Exception e) { if (c.ContainsKey("id")) Write(Json().Serialize(new Map { {"id", c["id"]}, {"ok", false}, {"error", e.Message}, {"unavailable", e is Unavailable}, {"behind", e is Behind} })); }
  }
  static int[] Numbers(object list) { return ((System.Collections.ArrayList)list).Cast<object>().Select(Convert.ToInt32).ToArray(); }
  static bool[] Flags(object list) { return ((System.Collections.ArrayList)list).Cast<object>().Select(Convert.ToBoolean).ToArray(); }
  static object Type(string text) {
    var front = GetForegroundWindow(); var part = new List<INPUT>(); int typed = 0; uint owner;
    var gui = new GUITHREAD(); gui.Size = Marshal.SizeOf(gui); GetGUIThreadInfo(GetWindowThreadProcessId(front, out owner), ref gui);
    // Notepad mixes up letters that come faster than it draws, even at ten a
    // second. Its text field takes whole pieces of text instead, at the cursor.
    var field = Class(gui.Focus); bool whole = field == "RichEditD2DPT", slow = field.StartsWith("Windows.UI") || field.StartsWith("Microsoft.UI");
    if (whole) {
      var plain = text.Replace("\r\n", "\n").Replace('\n', '\r');
      for (int from = 0; from < plain.Length; ) {
        int count = Math.Min(400, plain.Length - from); if (from + count < plain.Length && Char.IsHighSurrogate(plain[from + count - 1])) count--;
        Check(); if (GetForegroundWindow() != front) throw new Exception("Another window came to the front after " + from + " of " + text.Length + " characters, so typing stopped there.");
        IntPtr done; if (SendMessageTimeout(gui.Focus, 0xC2, new IntPtr(1), plain.Substring(from, count), 2, 4000, out done) == IntPtr.Zero) throw new Exception("The app did not take the text. " + from + " of " + text.Length + " characters were typed.");
        from += count;
      }
      return Typed(text);
    }    timeBeginPeriod(1);
    try {
      for (int i = 0; i < text.Length; i++) {
        char c = text[i]; typed++;
        if (c == '\r') continue;
        if (c == '\n') { part.Add(Key(0x0D, 0x1C, 0)); part.Add(Key(0x0D, 0x1C, 2)); }
        else if (c == '\t') { part.Add(Key(0x09, 0x0F, 0)); part.Add(Key(0x09, 0x0F, 2)); }
        else { part.Add(Key(0, c, 4)); part.Add(Key(0, c, 6)); }
        // Both halves of an emoji have to go together.
        if (Char.IsHighSurrogate(c) || (part.Count < 8 && !slow && c != '\n' && i < text.Length - 1)) continue;
        Check();
        if (GetForegroundWindow() != front) throw new Exception("Another window came to the front after about " + typed + " of " + text.Length + " characters, so typing stopped there.");
        Send(part.ToArray()); part.Clear(); Thread.Sleep(slow ? 30 : c == '\n' ? 12 : 4);
      }
    } finally { timeEndPeriod(1); }
    return Typed(text);
  }
  static object Typed(string wanted) {
    object seen = null;
    if (wanted.Trim().Length > 0) for (int n = 0; n < 5 && !true.Equals(seen); n++) { Pause(40); seen = Limited(() => HubControls.Holds(wanted), 500); }
    return new Map { {"typed", seen == null ? "unknown" : (bool)seen ? "seen" : "not seen"} };
  }
  static void Keys(int[] keys, bool[] extended) {
    var down = new List<INPUT>(); var up = new List<INPUT>();
    for (int i = 0; i < keys.Length; i++) {
      ushort scan = (ushort)MapVirtualKey((uint)keys[i], 0); uint flags = extended[i] ? 1u : 0u;
      down.Add(Key((ushort)keys[i], scan, flags)); up.Insert(0, Key((ushort)keys[i], scan, flags | 2u));
    }
    Send(down.ToArray()); Thread.Sleep(25); Send(up.ToArray());
  }
  static void Focus(long handle) {
    var h = new IntPtr(handle);
    if (!IsWindow(h)) throw new Exception("That window is gone. Look again for the current window list.");
    if (GetForegroundWindow() != h) Aside();
    if (IsIconic(h)) ShowWindow(h, 9);
    // A window that shows a dialog cannot come forward itself; its dialog does.
    var target = GetLastActivePopup(h); if (target == IntPtr.Zero || !IsWindowVisible(target)) target = h;
    for (int attempt = 0; attempt < 3; attempt++) {
      if (GetForegroundWindow() == target) return;
      // Windows only lets the program that made the last input do this. Key 0xE8 means nothing to any app.
      Send(Key(0xE8, 0, 0), Key(0xE8, 0, 2));
      if (attempt == 0) SetForegroundWindow(target);
      else if (attempt == 1) {
        uint pid, other = GetWindowThreadProcessId(GetForegroundWindow(), out pid), mine = GetCurrentThreadId();
        bool joined = other != 0 && other != mine && AttachThreadInput(mine, other, true);
        BringWindowToTop(target); SetForegroundWindow(target);
        if (joined) AttachThreadInput(mine, other, false);
      } else SwitchToThisWindow(target, true);
      for (int i = 0; i < 20 && GetForegroundWindow() != target; i++) Pause(20);
    }
    if (GetForegroundWindow() != target) throw new Exception("Windows did not bring that window to the front. Try clicking it instead.");
  }

  // Windows Explorer starts it, as if it were clicked there, so it does not end with HUB.
  static void Open(string target) {
    if (target.IndexOf('"') >= 0) throw new Exception("That address or path cannot be opened.");
    bool web = target.StartsWith("http://", StringComparison.OrdinalIgnoreCase) || target.StartsWith("https://", StringComparison.OrdinalIgnoreCase), app = target.StartsWith("shell:AppsFolder\\", StringComparison.OrdinalIgnoreCase);
    if (!web && !app && !File.Exists(target) && !Directory.Exists(target)) throw new Exception("There is no such file or folder on this PC.");
    using (System.Diagnostics.Process.Start("explorer.exe", "\"" + target + "\"")) { }
  }
  // Asked the way the window's own buttons do it, so a program can still say "save first?".
  static void Change(long handle, string to) {
    var h = new IntPtr(handle);
    if (!IsWindow(h)) throw new Exception("That window is gone. Look again for the current window list.");
    int command = to == "minimize" ? 0xF020 : to == "maximize" ? 0xF030 : to == "restore" ? 0xF120 : 0xF060;
    if (!PostMessage(h, command == 0xF060 ? 0x10u : 0x112u, command == 0xF060 ? IntPtr.Zero : new IntPtr(command), IntPtr.Zero)) throw new Exception("Windows did not let HUB change that window. It may run as administrator.");
  }

  // ---- Windows -----------------------------------------------------------
  static string Text(IntPtr h) { var text = new StringBuilder(512); GetWindowText(h, text, 512); return text.ToString(); }
  static string Class(IntPtr h) { var text = new StringBuilder(128); GetClassName(h, text, 128); return text.ToString(); }
  static readonly ConcurrentDictionary<uint, string> names = new ConcurrentDictionary<uint, string>();
  static string ProcessName(uint pid) { return names.GetOrAdd(pid, id => { try { return System.Diagnostics.Process.GetProcessById((int)id).ProcessName; } catch { return ""; } }); }
  static bool Shown(IntPtr h) { int cloaked; return IsWindowVisible(h) && !(DwmGetWindowAttribute(h, 14, out cloaked, 4) == 0 && cloaked != 0); }
  static object Windows() {
    var list = new List<Map>(); var front = GetForegroundWindow();
    EnumWindows((h, l) => {
      if (!Shown(h)) return true;
      var title = Text(h); if (title.Length == 0 || Class(h) == "Progman") return true;
      RECT r; GetWindowRect(h, out r); uint pid; GetWindowThreadProcessId(h, out pid);
      if (r.Right <= r.Left || r.Bottom <= r.Top) return true;
      var w = new Map { {"handle", h.ToInt64().ToString()}, {"process", ProcessName(pid)}, {"left", r.Left}, {"top", r.Top}, {"width", r.Right - r.Left}, {"height", r.Bottom - r.Top}, {"focused", h == front}, {"minimized", IsIconic(h)}, {"title", title} };
      var owner = GetWindow(h, 4); if (owner != IntPtr.Zero && IsWindowVisible(owner)) w["owner"] = owner.ToInt64().ToString();
      list.Add(w);
      return list.Count < 60;
    }, IntPtr.Zero);
    return list;
  }
  /** The front window, after any open menu or dropdown that belongs to it. */
  public static List<IntPtr> Roots() {
    var front = GetForegroundWindow(); var roots = new List<IntPtr>(); uint mine; GetWindowThreadProcessId(front, out mine);
    if (front == IntPtr.Zero) return roots;
    EnumWindows((h, l) => {
      if (h == front) return false;
      uint pid; GetWindowThreadProcessId(h, out pid); RECT r;
      if (pid == mine && Shown(h) && GetWindowRect(h, out r) && r.Right - r.Left > 8 && r.Bottom - r.Top > 8 && Class(h).IndexOf("tooltip", StringComparison.OrdinalIgnoreCase) < 0) roots.Add(h);
      return roots.Count < 5;
    }, IntPtr.Zero);
    roots.Add(front); return roots;
  }
  public static Map Place(IntPtr window) {
    var root = window == IntPtr.Zero ? window : GetAncestor(window, 2); uint pid; GetWindowThreadProcessId(root, out pid);
    return new Map { {"handle", root.ToInt64().ToString()}, {"window", Text(root)}, {"process", pid == 0 ? "" : ProcessName(pid)} };
  }
  public static IntPtr WindowAt(int x, int y) { POINT p; p.X = x; p.Y = y; return WindowFromPoint(p); }
  public static IntPtr Front() { return GetForegroundWindow(); }
  [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr h, EnumProc callback, IntPtr l);
  [DllImport("user32.dll")] static extern IntPtr SendMessageTimeout(IntPtr h, uint message, IntPtr w, IntPtr l, uint flags, uint ms, out IntPtr result);
  static readonly HashSet<IntPtr> asked = new HashSet<IntPtr>();
  /** Asks a Chromium window to describe its page; false for other windows and when it was asked before. */
  public static bool AskPage(IntPtr window) {
    if (!Class(window).StartsWith("Chrome_WidgetWin")) return false; bool fresh = false;
    EnumChildWindows(window, (h, l) => { if (Class(h) == "Chrome_RenderWidgetHostHWND") { lock (asked) fresh |= asked.Add(h); IntPtr r; SendMessageTimeout(h, 0x3D, IntPtr.Zero, new IntPtr(1), 2, 300, out r); SendMessageTimeout(h, 0x3D, IntPtr.Zero, new IntPtr(-4), 2, 300, out r); } return true; }, IntPtr.Zero);
    return fresh;
  }

  // ---- Pictures ----------------------------------------------------------
  static Bitmap Grab() {
    int width = GetSystemMetrics(0), height = GetSystemMetrics(1);
    var picture = new Bitmap(width, height, PixelFormat.Format32bppRgb);
    try { using (var g = Graphics.FromImage(picture)) g.CopyFromScreen(0, 0, 0, 0, new Size(width, height), CopyPixelOperation.SourceCopy); return picture; }
    catch { picture.Dispose(); throw; }
  }
  static int[] Pixels(Bitmap picture) {
    var data = picture.LockBits(new Rectangle(0, 0, picture.Width, picture.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppRgb);
    try { var pixels = new int[picture.Width * picture.Height]; Marshal.Copy(data.Scan0, pixels, 0, pixels.Length); return pixels; } finally { picture.UnlockBits(data); }
  }
  static Bitmap Part(Rectangle area) {
    var whole = Grab(); area.Intersect(new Rectangle(0, 0, whole.Width, whole.Height)); if (area.Width < 8 || area.Height < 8) return whole;
    // Small print is easier to read twice or three times as large.
    int times = Math.Max(1, Math.Min(3, Math.Min(1600 / area.Width, 1200 / area.Height))); var part = new Bitmap(area.Width * times, area.Height * times, PixelFormat.Format32bppRgb);
    using (whole) using (var g = Graphics.FromImage(part)) { g.InterpolationMode = InterpolationMode.HighQualityBicubic; g.PixelOffsetMode = PixelOffsetMode.HighQuality; g.DrawImage(whole, new Rectangle(0, 0, part.Width, part.Height), area, GraphicsUnit.Pixel); }
    return part;
  }
  static object Frame(int maxPixels, bool jpeg, Rectangle area) {
    Ready(false);
    using (var full = area.IsEmpty ? Grab() : Part(area)) {
      var pixels = Pixels(full); uint tag = 2166136261; bool blank = true;
      for (int i = 0; i < pixels.Length; i++) { tag = (tag ^ (uint)pixels[i]) * 16777619; if (((pixels[i] ^ pixels[0]) & 0xFFFFFF) != 0) blank = false; }
      if (blank && area.IsEmpty) throw new Exception("Windows returned a blank desktop image");
      double scale = Math.Min(1, Math.Sqrt((double)maxPixels / pixels.Length));
      int width = Math.Max(1, (int)(full.Width * scale)), height = Math.Max(1, (int)(full.Height * scale));
      Bitmap sized = full;
      if (scale < 1) { sized = new Bitmap(width, height, PixelFormat.Format24bppRgb); using (var g = Graphics.FromImage(sized)) { g.InterpolationMode = InterpolationMode.HighQualityBicubic; g.PixelOffsetMode = PixelOffsetMode.HighQuality; g.DrawImage(full, 0, 0, width, height); } }
      try {
        using (var memory = new MemoryStream()) {
          if (jpeg) { var options = new EncoderParameters(1); options.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, 72L); sized.Save(memory, ImageCodecInfo.GetImageEncoders().First(e => e.MimeType == "image/jpeg"), options); }
          else using (var flat = sized.Clone(new Rectangle(0, 0, width, height), PixelFormat.Format24bppRgb)) flat.Save(memory, ImageFormat.Png);
          return new Map { {"data", Convert.ToBase64String(memory.GetBuffer(), 0, (int)memory.Length)}, {"width", width}, {"height", height}, {"tag", tag.ToString("x8")} };
        }
      } finally { if (!Object.ReferenceEquals(sized, full)) sized.Dispose(); }
    }
  }
  // The screen as fingerprints of small squares, to see what an action changed.
  const int Side = 24;
  class Tiled { public int Across; public int Down; public uint[] Sum; public int Width; public int Height; }
  static Tiled marked;
  static Tiled Tiles() {
    using (var picture = Grab()) {
      var pixels = Pixels(picture); var t = new Tiled { Width = picture.Width, Height = picture.Height, Across = (picture.Width + Side - 1) / Side, Down = (picture.Height + Side - 1) / Side };
      t.Sum = new uint[t.Across * t.Down];
      for (int y = 0, i = 0; y < t.Height; y++) for (int x = 0; x < t.Width; x++, i++) { int k = y / Side * t.Across + x / Side; t.Sum[k] = (t.Sum[k] ^ (uint)pixels[i]) * 16777619; }
      return t;
    }
  }
  // Squares that move by themselves, such as a playing video or a spinner, say
  // nothing about the action. Counts how many looks in a row each one changed.
  static int[] restless = new int[0];
  static int Differ(Tiled a, Tiled b, HashSet<int> ignore, out Rectangle where) {
    where = Rectangle.Empty; if (a == null || a.Sum.Length != b.Sum.Length) { where = new Rectangle(0, 0, b.Width, b.Height); return b.Sum.Length; }
    int count = 0; for (int k = 0; k < b.Sum.Length; k++) if (a.Sum[k] != b.Sum[k] && !ignore.Contains(k)) { var r = new Rectangle(k % b.Across * Side, k / b.Across * Side, Side, Side); where = count++ == 0 ? r : Rectangle.Union(where, r); }
    return count;
  }
  [StructLayout(LayoutKind.Sequential)] struct GUITHREADINFO { public int cbSize; public int flags; public IntPtr active, focus, capture, menuOwner, moveSize, caret; public RECT rcCaret; }
  [DllImport("user32.dll")] static extern bool GetGUIThreadInfo(uint thread, ref GUITHREADINFO info);
  [DllImport("user32.dll")] static extern bool ClientToScreen(IntPtr h, ref POINT p);
  static HashSet<int> Moving(Tiled t) {
    var squares = new HashSet<int>(); for (int k = 0; k < restless.Length; k++) if (restless[k] >= 3) squares.Add(k);
    // A blinking text cursor is no change either, unless something was typed.
    var info = new GUITHREADINFO(); info.cbSize = Marshal.SizeOf(typeof(GUITHREADINFO));
    if (!wrote && GetGUIThreadInfo(0, ref info) && info.caret != IntPtr.Zero) {
      POINT p; p.X = info.rcCaret.Left; p.Y = info.rcCaret.Top; ClientToScreen(info.caret, ref p);
      for (int y = p.Y; y <= p.Y + info.rcCaret.Bottom - info.rcCaret.Top; y += 8) for (int x = p.X; x <= p.X + 2; x += 2) if (x >= 0 && y >= 0 && x < t.Width && y < t.Height) squares.Add(y / Side * t.Across + x / Side);
    }
    return squares;
  }
  static bool wrote = false;
  static object Settle(int min) {
    Pause(min); var clock = System.Diagnostics.Stopwatch.StartNew(); Rectangle where; int changed, calm = 0; var last = Tiles();
    if (restless.Length != last.Sum.Length) restless = new int[last.Sum.Length];
    while (clock.ElapsedMilliseconds < 1500) {
      changed = Differ(marked, last, Moving(last), out where);
      if (calm >= 2 && (changed > 0 || clock.ElapsedMilliseconds + min >= 400)) break;
      Pause(50); var next = Tiles();
      int moving = last.Sum.Length == next.Sum.Length ? 0 : 99;
      if (moving == 0) for (int k = 0; k < next.Sum.Length; k++) if (last.Sum[k] != next.Sum[k]) { if (++restless[k] < 3) moving++; } else restless[k] = Math.Max(0, restless[k] - 1);
      calm = moving <= 2 ? calm + 1 : 0; last = next;
    }
    changed = Differ(marked, last, Moving(last), out where);
    return new Map { {"changed", changed > 0}, {"left", where.Left}, {"top", where.Top}, {"width", where.Width}, {"height", where.Height}, {"share", (double)changed / last.Sum.Length} };
  }
}
// Reads the names of controls through Windows' accessibility service. Text in
// fields is never listed; Holds only answers whether typed text arrived.
public static class HubControls {
  static readonly ControlType[] Kinds = { ControlType.Button, ControlType.Edit, ControlType.Document, ControlType.CheckBox, ControlType.RadioButton, ControlType.ComboBox,
    ControlType.MenuItem, ControlType.TabItem, ControlType.ListItem, ControlType.DataItem, ControlType.TreeItem, ControlType.Hyperlink, ControlType.SplitButton, ControlType.Slider };
  static int busy = 0;
  static string Clean(string name) { name = (name ?? "").Replace("\t", " ").Replace("\r", " ").Replace("\n", " ").Trim(); return name.Length > 80 ? name.Substring(0, 80) : name; }
  static string Kind(ControlType type) { return type.ProgrammaticName.Replace("ControlType.", "").ToLowerInvariant(); }
  public static object List(int budget) {
    var found = new List<Dictionary<string, object>>();
    if (Interlocked.CompareExchange(ref busy, 1, 0) != 0) return found;
    var worker = new Thread(() => { try { foreach (var root in HubDesktop.Roots()) try {
      int start; lock (found) start = found.Count; Read(root, found);
      // Chrome and Edge only describe a page once they are asked to, and need a moment.
      bool page; lock (found) page = found.Any(f => (string)f["kind"] == "document");
      if (page || !HubDesktop.AskPage(root)) continue;
      for (int n = 0; n < 4 && !page; n++) { Thread.Sleep(150); var again = new List<Dictionary<string, object>>(); Read(root, again); page = again.Any(f => (string)f["kind"] == "document"); if (page) lock (found) { found.RemoveRange(start, found.Count - start); found.AddRange(again); } }
    } catch { } } finally { Interlocked.Exchange(ref busy, 0); } });
    worker.IsBackground = true; worker.Start(); worker.Join(budget);
    lock (found) return found.ToList();
  }
  static void Read(IntPtr window, List<Dictionary<string, object>> found) {
    var any = Kinds.Select(k => (Condition)new PropertyCondition(AutomationElement.ControlTypeProperty, k)).ToArray();
    var wanted = new AndCondition(new OrCondition(any), new PropertyCondition(AutomationElement.IsOffscreenProperty, false), new PropertyCondition(AutomationElement.IsEnabledProperty, true));
    var cache = new CacheRequest(); cache.AutomationElementMode = AutomationElementMode.None;
    cache.Add(AutomationElement.NameProperty); cache.Add(AutomationElement.ControlTypeProperty); cache.Add(AutomationElement.BoundingRectangleProperty); cache.Add(AutomationElement.IsPasswordProperty);
    cache.Add(TogglePattern.ToggleStateProperty); cache.Add(SelectionItemPattern.IsSelectedProperty);
    var root = AutomationElement.FromHandle(window);
    using (cache.Activate()) {
      foreach (AutomationElement e in root.FindAll(TreeScope.Descendants, wanted)) {
        var r = e.Cached.BoundingRectangle; var kind = Kind(e.Cached.ControlType); var name = Clean(e.Cached.Name); if (e.Cached.IsPassword) kind = "password";
        if (r.IsEmpty || r.Width < 4 || r.Height < 4 || (name.Length == 0 && kind != "edit" && kind != "combobox" && kind != "document" && kind != "password")) continue;
        var item = new Dictionary<string, object> { {"kind", kind}, {"name", name}, {"left", (int)r.Left}, {"top", (int)r.Top}, {"width", (int)r.Width}, {"height", (int)r.Height} };
        var toggle = e.GetCachedPropertyValue(TogglePattern.ToggleStateProperty, true); var chosen = e.GetCachedPropertyValue(SelectionItemPattern.IsSelectedProperty, true);
        if (toggle is ToggleState) item["state"] = (ToggleState)toggle == ToggleState.On ? "on" : (ToggleState)toggle == ToggleState.Off ? "off" : "partly on"; else if (true.Equals(chosen)) item["state"] = "selected";
        lock (found) { found.Add(item); if (found.Count >= 400) return; }
      }
    }
  }
  /** What presses this control the way Windows offers it, or null when the mouse has to. */
  public static object Presser(int x, int y, string kind, string name) {
    AutomationElement e = null; try { e = AutomationElement.FromPoint(new System.Windows.Point(x, y)); } catch { }
    for (int depth = 0; e != null && depth < 5; depth++) { if (Kind(e.Current.ControlType) == kind && Clean(e.Current.Name) == name) break; e = TreeWalker.ControlViewWalker.GetParent(e); if (depth == 4) e = null; }
    if (e == null) { e = Smallest(HubDesktop.WindowAt(x, y), x, y); if (e == null || Kind(e.Current.ControlType) != kind || Clean(e.Current.Name) != name) return null; }
    if (!e.Current.IsEnabled) return null;
    object p;
    if (kind == "checkbox" && e.TryGetCurrentPattern(TogglePattern.Pattern, out p)) { var toggle = (TogglePattern)p; return (Action)(() => toggle.Toggle()); }
    if ((kind == "radiobutton" || kind == "tabitem") && e.TryGetCurrentPattern(SelectionItemPattern.Pattern, out p)) { var choose = (SelectionItemPattern)p; return (Action)(() => choose.Select()); }
    if ((kind == "button" || kind == "menuitem" || kind == "hyperlink" || kind == "splitbutton") && e.TryGetCurrentPattern(InvokePattern.Pattern, out p)) { var invoke = (InvokePattern)p; return (Action)(() => invoke.Invoke()); }
    return null;
  }
  /** Names only, as everywhere here: what is written in a field is not looked at. */
  public static bool Sees(string text) {
    foreach (var window in HubDesktop.Roots()) try {
      // Found before the cache is on: an element found with it cannot be searched.
      HubDesktop.AskPage(window); var root = AutomationElement.FromHandle(window); var cache = new CacheRequest(); cache.AutomationElementMode = AutomationElementMode.None; cache.Add(AutomationElement.NameProperty);
      using (cache.Activate()) foreach (AutomationElement e in root.FindAll(TreeScope.Descendants, new PropertyCondition(AutomationElement.IsOffscreenProperty, false)))
        if ((e.Cached.Name ?? "").IndexOf(text, StringComparison.CurrentCultureIgnoreCase) >= 0) return true;
    } catch { }
    return false;
  }
  static object Describe(AutomationElement e, IntPtr window) {
    var place = HubDesktop.Place(window); var path = new List<Dictionary<string, object>>(); bool password = false;
    for (int depth = 0; e != null && depth < 8; depth++) {
      var type = e.Current.ControlType; if (type == ControlType.Window) break;
      path.Add(new Dictionary<string, object> { {"kind", Kind(type)}, {"name", Clean(e.Current.Name)} }); if (depth == 0) password = e.Current.IsPassword;
      e = TreeWalker.ControlViewWalker.GetParent(e);
    }
    place["path"] = path; place["password"] = password; return place;
  }
  public static object At(int x, int y) {
    var window = HubDesktop.WindowAt(x, y); AutomationElement e = null;
    try { e = AutomationElement.FromPoint(new System.Windows.Point(x, y)); } catch { }
    try { if (e == null || e.Current.ControlType == ControlType.Pane || e.Current.ControlType == ControlType.Window) e = Smallest(window, x, y) ?? e; } catch { }
    return Describe(e, window);
  }
  /** Some newer apps only answer "a pane" for a point, but do list their controls. */
  static AutomationElement Smallest(IntPtr window, int x, int y) {
    var any = new OrCondition(Kinds.Select(k => (Condition)new PropertyCondition(AutomationElement.ControlTypeProperty, k)).ToArray());
    var cache = new CacheRequest(); cache.Add(AutomationElement.BoundingRectangleProperty); AutomationElement best = null; double size = Double.MaxValue; var root = AutomationElement.FromHandle(window);
    using (cache.Activate()) foreach (AutomationElement e in root.FindAll(TreeScope.Descendants, new AndCondition(any, new PropertyCondition(AutomationElement.IsOffscreenProperty, false)))) {
      var r = e.Cached.BoundingRectangle;
      if (!r.IsEmpty && r.Contains(x, y) && r.Width * r.Height < size) { size = r.Width * r.Height; best = e; }
    }
    return best;
  }
  public static object Focused() { AutomationElement e = null; try { e = AutomationElement.FocusedElement; } catch { } return Describe(e, HubDesktop.Front()); }
  static string Plain(string text) { return new string(text.Where(c => !Char.IsWhiteSpace(c) && c != '\u200b' && c != '\ufffc').ToArray()); }
  public static object Holds(string text) {
    var e = AutomationElement.FocusedElement; if (e == null || e.Current.IsPassword) return null;
    object pattern; string value = null;
    if (e.TryGetCurrentPattern(ValuePattern.Pattern, out pattern)) value = ((ValuePattern)pattern).Current.Value;
    if (String.IsNullOrEmpty(value) && e.TryGetCurrentPattern(TextPattern.Pattern, out pattern)) value = ((TextPattern)pattern).DocumentRange.GetText(200000);
    if (value == null) return null;
    return Plain(value).Contains(Plain(text));
  }
}
`;

const TOOLS_ASSEMBLIES = ["UIAutomationClient", "UIAutomationTypes", "WindowsBase", "System.Web.Extensions", "System.Drawing", "System.Core"];

/** Compiles the helper once per version, then only loads it. */
function launcher(name: string): string {
  const assemblies = TOOLS_ASSEMBLIES.join(", ");
  return `$ErrorActionPreference = 'Stop'
$dll = Join-Path $PSScriptRoot '${name}.dll'
Add-Type -AssemblyName ${assemblies}
if (-not (Test-Path $dll)) {
  $made = Join-Path $PSScriptRoot ('${name}-' + $PID + '.tmp.dll')
  Add-Type -ReferencedAssemblies ${assemblies} -OutputAssembly $made -OutputType Library -TypeDefinition ([IO.File]::ReadAllText((Join-Path $PSScriptRoot '${name}.cs')))
  try { Move-Item $made $dll -ErrorAction Stop } catch { if (-not (Test-Path $dll)) { throw } }
}
Add-Type -Path $dll
[HubDesktop]::Run()
`;
}

const SHARED = Symbol.for("hub.desktopInput");
/** One helper process for everything in HUB that uses this PC's screen. */
export function sharedDesktopInput(root: string): WindowsDesktopInput {
  const place = globalThis as {[SHARED]?: WindowsDesktopInput};
  return place[SHARED] ??= new WindowsDesktopInput(root);
}

type Waiter = {resolve(value: any): void; reject(error: Error): void};

/** The real Windows input helper, started on first use and kept alive. */
export class WindowsDesktopInput implements DesktopInputPort {
  #child?: ChildProcessWithoutNullStreams;
  #ready?: Promise<void>;
  #pending = new Map<number, Waiter>();
  #next = 1;
  #actions: Promise<unknown> = Promise.resolve();
  readonly #root: string;

  constructor(root: string) { this.#root = root; }

  async #start(): Promise<void> {
    if (this.#ready) return this.#ready;
    const starting = this.#ready = this.#launch();
    try { await starting; }
    catch (error) { if (this.#ready === starting) { this.#ready = undefined; this.#child?.kill(); this.#child = undefined; } throw error; }
  }

  async #launch(): Promise<void> {
    await mkdir(this.#root, {recursive: true});
    const name = "hub-desktop-" + createHash("sha256").update(HELPER).digest("hex").slice(0, 12);
    // Leftovers of earlier versions; one that is still in use stays.
    for (const old of await readdir(this.#root)) if (/^hub-desktop-/.test(old) && !old.startsWith(name)) await rm(join(this.#root, old), {force: true}).catch(() => {});
    await writeFile(join(this.#root, name + ".cs"), HELPER, "utf8");
    const script = join(this.#root, name + ".ps1");
    await writeFile(script, "\ufeff" + launcher(name), "utf8");
    const child = spawn("powershell.exe", ["-NoLogo", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", script], {windowsHide: true});
    this.#child = child;
    let complaint = "";
    child.stderr.on("data", chunk => { complaint = (complaint + chunk).slice(-600); });
    child.stdin.on("error", () => {});
    const lines = createInterface({input: child.stdout});
    await new Promise<void>((resolve, reject) => {
      const timer = setTimeout(() => { reject(new Error("The Windows input helper did not start.")); child.kill(); }, 30_000);
      lines.on("line", line => {
        let message: any;
        try { message = JSON.parse(line.replace(/^\ufeff/, "")); } catch { return; }
        if (message.ready) { clearTimeout(timer); resolve(); return; }
        const waiter = this.#pending.get(message.id);
        if (!waiter) return;
        this.#pending.delete(message.id);
        const text = String(message.error ?? "Desktop action failed.");
        if (message.ok) waiter.resolve(message.value); else waiter.reject(message.behind ? new DesktopBehind(text) : message.unavailable ? new DesktopUnavailable(text) : new Error(text));
      });
      const gone = () => {
        clearTimeout(timer);
        const error = new Error("The Windows input helper stopped." + (complaint ? " " + complaint.trim().split("\n")[0] : ""));
        reject(error);
        if (this.#child !== child) return;
        this.#child = undefined; this.#ready = undefined;
        for (const waiter of this.#pending.values()) waiter.reject(error);
        this.#pending.clear();
      };
      child.once("exit", gone);
      child.once("error", gone);
    });
  }

  async #ask(command: Record<string, unknown>, signal: AbortSignal, timeoutMs: number): Promise<any> {
    signal.throwIfAborted();
    await this.#start();
    signal.throwIfAborted();
    const child = this.#child, id = this.#next++;
    if (!child) throw new Error("The Windows input helper stopped.");
    return await new Promise((resolve, reject) => {
      let late: ReturnType<typeof setTimeout> | undefined;
      const finish = () => { clearTimeout(timer); clearTimeout(late); signal.removeEventListener("abort", stop); };
      // Heard in the middle of typing or a drag; the held button is let go.
      const stop = () => {
        child.stdin.write(JSON.stringify({op: "stop", target: id}) + "\n");
        late = setTimeout(() => { this.#pending.delete(id); finish(); reject(signal.reason as Error); }, 300);
      };
      const timer = setTimeout(() => {
        this.#pending.delete(id); finish();
        reject(new Error("The desktop action timed out."));
        // A helper that does not answer would block every later action too.
        child.kill();
      }, timeoutMs);
      this.#pending.set(id, {
        resolve: value => { finish(); if (signal.aborted) reject(signal.reason as Error); else resolve(value); },
        reject: error => { finish(); reject(signal.aborted ? signal.reason as Error : error); },
      });
      signal.addEventListener("abort", stop, {once: true});
      child.stdin.write(JSON.stringify({...command, id}) + "\n");
    });
  }

  /** Actions wait for each other: the screen is one shared surface. */
  #act(command: Record<string, unknown>, signal: AbortSignal, timeoutMs = 20_000): Promise<any> {
    const run = this.#actions.then(() => this.#ask(command, signal, timeoutMs));
    this.#actions = run.catch(() => undefined);
    return run;
  }
  /** Reading the screen waits for actions asked for before it, not for later ones. */
  async #read(command: Record<string, unknown>, signal: AbortSignal, timeoutMs = 10_000): Promise<any> {
    await this.#actions;
    return this.#ask(command, signal, timeoutMs);
  }

  info(signal: AbortSignal) { return this.#read({op: "info"}, signal); }
  async sees(text: string, signal: AbortSignal) { return (await this.#read({op: "sees", text}, signal)) === true; }
  async windows(signal: AbortSignal) { return ((await this.#read({op: "windows"}, signal)) ?? []) as DesktopWindow[]; }
  async controls(signal: AbortSignal) { return ((await this.#read({op: "controls", budget: 1500}, signal)) ?? []) as DesktopControl[]; }
  at(x: number, y: number, signal: AbortSignal) { return this.#read({op: "at", x, y}, signal) as Promise<DesktopTarget | null>; }
  focused(signal: AbortSignal) { return this.#read({op: "focused"}, signal) as Promise<DesktopTarget | null>; }
  async run(command: DesktopCommand, signal: AbortSignal) {
    return (await this.#act({...command}, signal, command.op === "type" ? 20_000 + command.text.length * 5 : 20_000)) ?? undefined;
  }
  async mark(signal: AbortSignal) { await this.#act({op: "mark"}, signal); }
  settle(minMs: number, signal: AbortSignal) { return this.#act({op: "settle", min: minMs}, signal) as Promise<DesktopChange>; }
  /** One picture of the screen. Not held up by an action in progress, so the live view never freezes. */
  async capture(signal: AbortSignal, options: CaptureOptions = {}): Promise<DesktopPicture> {
    const value = await this.#ask({op: "frame", maxPixels: options.maxPixels ?? 20_000_000, jpeg: options.jpeg === true, ...options.area}, signal, 10_000);
    return {data: Buffer.from(value.data, "base64"), mediaType: options.jpeg ? "image/jpeg" : "image/png", width: value.width, height: value.height, tag: value.tag};
  }
  /**
   * The owner's own input from the phone. It runs at once and in order, beside
   * the assistant's queue. Take desktopLock first, call handReady once, then
   * hand for each movement; hand returns immediately.
   */
  async handReady(signal: AbortSignal): Promise<void> { await this.#ask({op: "hand", kind: "ready"}, signal, 5_000); }
  hand(event: DesktopHand): void { this.#child?.stdin.write(JSON.stringify({...event, op: "hand"}) + "\n"); }
  /** Shows the desktop when an administrator window is in front; true when it did. */
  async aside(signal: AbortSignal): Promise<boolean> { return (await this.#ask({op: "aside"}, signal, 8_000)) === true; }
  /** Closes a running screen saver, which otherwise makes every screen capture fail. */
  async wake(signal: AbortSignal): Promise<boolean> { return (await this.#act({op: "wake"}, signal)) === true; }
  dispose() { const child = this.#child; this.#child = undefined; this.#ready = undefined; child?.stdin.end(); child?.kill(); }
}
