// Windows shows its permission prompt ("Do you want to allow this app to make
// changes?") and its lock screen on a desktop of their own, which only Windows
// itself can see. This one small program runs as Windows (SYSTEM), so that the
// owner can see and answer those screens from the iPhone.
//
// Because it can say yes to such a prompt, it trusts nothing on this PC:
//  - It answers one iPhone, whose key was confirmed by typing the code from the
//    phone into this program's own administrator window (Setup below).
//  - Phone and program talk sealed from end to end. HUB only passes the bytes
//    on: it can neither read a picture or a password, nor make up a tap. The
//    same goes for the assistant and for every other program of the user.
//  - It works only on Windows' protected desktop, never on the normal one.
//  - It opens no network port, writes no file and no log while it runs, and
//    ends when the phone goes away.
// Written for the C# 5 compiler that ships with Windows.
using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.Globalization;
using System.IO;
using System.IO.Pipes;
using System.Linq;
using System.Numerics;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using Microsoft.Win32.SafeHandles;
using Map = System.Collections.Generic.Dictionary<string, object>;

/** The keys and the sealed line; the same as HubSealedLine in the iPhone app. */
public static class Seal {
  const string Name = "HUB permission screens 1";
  const string Letters = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";
  static readonly BigInteger P = BigInteger.Parse("0FFFFFFFF00000001000000000000000000000000FFFFFFFFFFFFFFFFFFFFFFFF", NumberStyles.HexNumber, CultureInfo.InvariantCulture);
  static readonly BigInteger B = BigInteger.Parse("05AC635D8AA3A93E7B3EBBD55769886BC651D06B0CC53B0F63BCE3C3E27D2604B", NumberStyles.HexNumber, CultureInfo.InvariantCulture);
  static BigInteger Number(byte[] from, int at) { var turned = new byte[33]; for (int i = 0; i < 32; i++) turned[i] = from[at + 31 - i]; return new BigInteger(turned); }

  /** 65 bytes, 4 and the two halves, and really a point of the curve. */
  public static bool IsKey(byte[] key) {
    if (key == null || key.Length != 65 || key[0] != 4) return false;
    var x = Number(key, 1); var y = Number(key, 33); if (x >= P || y >= P) return false;
    var right = (x * x * x - 3 * x + B) % P; if (right.Sign < 0) right += P;
    return y * y % P == right;
  }
  public static ECDiffieHellmanCng Make() {
    var how = new CngKeyCreationParameters(); how.ExportPolicy = CngExportPolicies.AllowPlaintextExport;
    return new ECDiffieHellmanCng(CngKey.Create(CngAlgorithm.ECDiffieHellmanP256, null, how));
  }
  public static ECDiffieHellmanCng Load(byte[] secret) { return new ECDiffieHellmanCng(CngKey.Import(secret, CngKeyBlobFormat.EccPrivateBlob)); }
  public static byte[] Public(ECDiffieHellmanCng key) { var blob = key.Key.Export(CngKeyBlobFormat.EccPublicBlob); var flat = new byte[65]; flat[0] = 4; Buffer.BlockCopy(blob, 8, flat, 1, 64); return flat; }
  static byte[] Agree(ECDiffieHellmanCng mine, byte[] theirs) {
    var blob = new byte[72]; Encoding.ASCII.GetBytes("ECK1").CopyTo(blob, 0); blob[4] = 32; Buffer.BlockCopy(theirs, 1, blob, 8, 64);
    mine.KeyDerivationFunction = ECDiffieHellmanKeyDerivationFunction.Hash; mine.HashAlgorithm = CngAlgorithm.Sha256;
    using (var key = CngKey.Import(blob, CngKeyBlobFormat.EccPublicBlob)) return mine.DeriveKeyMaterial(key);
  }
  static byte[] Join(params byte[][] parts) { return parts.SelectMany(part => part).ToArray(); }
  static byte[] Mac(byte[] key, byte[] text) { using (var mac = new HMACSHA256(key)) return mac.ComputeHash(text); }

  /** Both keys must be right for both sides to come to the same two: the first for what the phone says, the second for what the PC says. */
  public static byte[][] Keys(ECDiffieHellmanCng pc, byte[] phone, ECDiffieHellmanCng pcOnce, byte[] phoneOnce) {
    byte[] salt; using (var sha = new SHA256Cng()) salt = sha.ComputeHash(Join(Encoding.ASCII.GetBytes(Name), Public(pc), phone, phoneOnce, Public(pcOnce)));
    var start = Mac(salt, Join(Agree(pcOnce, phoneOnce), Agree(pcOnce, phone), Agree(pc, phoneOnce)));
    var first = Mac(start, new byte[] { 1 }); return new[] { first, Mac(start, Join(first, new byte[] { 2 })) };
  }
  /** What the owner reads on the phone and types here. Slow on purpose, so nobody can search for two keys that give the same one. */
  public static string Code(byte[] pc, byte[] phone) {
    byte[] raw; using (var slow = new Rfc2898DeriveBytes(Join(pc, phone), Encoding.ASCII.GetBytes(Name + " code"), 300000, HashAlgorithmName.SHA256)) raw = slow.GetBytes(10);
    var code = new StringBuilder(); int held = 0, bits = 0;
    foreach (var one in raw) { held = held << 8 | one; bits += 8; while (bits >= 5) { bits -= 5; code.Append(Letters[held >> bits & 31]); } held &= 31; }
    return code.ToString();
  }
  /** Typed codes may have spaces, small letters, and O for 0. */
  public static string Tidy(string typed) { return new string((typed ?? "").ToUpperInvariant().Select(c => c == 'O' ? '0' : c == 'I' || c == 'L' || c == '\u0130' || c == '\u0131' ? '1' : c).Where(c => Letters.IndexOf(c) >= 0).ToArray()); }
}

/** One direction of the sealed line: AES-GCM with a number that only goes up, so nothing can be repeated, left out or swapped. */
public class Sealed : IDisposable {
  [StructLayout(LayoutKind.Sequential)] struct INFO { public int Size, Version; public IntPtr Nonce; public int NonceSize; public IntPtr Data; public int DataSize; public IntPtr Tag; public int TagSize; public IntPtr Mac; public int MacSize, More; public long Length; public int Flags; }
  [DllImport("bcrypt.dll", CharSet = CharSet.Unicode)] static extern int BCryptOpenAlgorithmProvider(out IntPtr algorithm, string name, string provider, int flags);
  [DllImport("bcrypt.dll", CharSet = CharSet.Unicode)] static extern int BCryptSetProperty(IntPtr what, string name, string value, int size, int flags);
  [DllImport("bcrypt.dll")] static extern int BCryptGenerateSymmetricKey(IntPtr algorithm, out IntPtr key, IntPtr space, int spaceSize, byte[] secret, int size, int flags);
  [DllImport("bcrypt.dll")] static extern int BCryptEncrypt(IntPtr key, byte[] input, int size, ref INFO info, IntPtr iv, int ivSize, byte[] output, int outputSize, out int done, int flags);
  [DllImport("bcrypt.dll")] static extern int BCryptDecrypt(IntPtr key, byte[] input, int size, ref INFO info, IntPtr iv, int ivSize, byte[] output, int outputSize, out int done, int flags);
  [DllImport("bcrypt.dll")] static extern int BCryptDestroyKey(IntPtr key);
  static readonly IntPtr algorithm = Open();
  static void Must(int code) { if (code != 0) throw new CryptographicException(code); }
  static IntPtr Open() { IntPtr made; Must(BCryptOpenAlgorithmProvider(out made, "AES", null, 0)); Must(BCryptSetProperty(made, "ChainingMode", "ChainingModeGCM", 32, 0)); return made; }
  readonly IntPtr key; long number;
  public Sealed(byte[] secret) { Must(BCryptGenerateSymmetricKey(algorithm, out key, IntPtr.Zero, 0, secret, secret.Length, 0)); }
  public void Dispose() { BCryptDestroyKey(key); }
  byte[] Run(byte[] input, int size, byte[] tag, bool close) {
    var nonce = new byte[12]; for (int i = 0; i < 8; i++) nonce[11 - i] = (byte)(number >> 8 * i); number++;
    var output = new byte[size]; int done; var n = GCHandle.Alloc(nonce, GCHandleType.Pinned); var t = GCHandle.Alloc(tag, GCHandleType.Pinned);
    try {
      var info = new INFO(); info.Size = Marshal.SizeOf(typeof(INFO)); info.Version = 1; info.Nonce = n.AddrOfPinnedObject(); info.NonceSize = 12; info.Tag = t.AddrOfPinnedObject(); info.TagSize = 16;
      Must(close ? BCryptEncrypt(key, input, size, ref info, IntPtr.Zero, 0, output, size, out done, 0) : BCryptDecrypt(key, input, size, ref info, IntPtr.Zero, 0, output, size, out done, 0));
      return output;
    } finally { n.Free(); t.Free(); }
  }
  public byte[] Close(byte[] text) { var tag = new byte[16]; return Run(text, text.Length, tag, true).Concat(tag).ToArray(); }
  /** Throws for anything the other side did not say just now. */
  public byte[] Unseal(byte[] body) { if (body.Length < 16) throw new CryptographicException(); var tag = new byte[16]; Buffer.BlockCopy(body, body.Length - 16, tag, 0, 16); return Run(body, body.Length - 16, tag, false); }
}

public static class HubPermission {
  static string Folder { get { return Path.GetDirectoryName(Process.GetCurrentProcess().MainModule.FileName); } }
  static string Settings { get { return Path.Combine(Folder, "private", "settings.json"); } }
  public const string Pipe = "hub-permission";

  /** hub-permission.exe setup <owner> <file with the phone's key> | run | serve [pipe name, for tests] */
  static int Main(string[] args) {
    if (args.Length == 3 && args[0] == "setup") return Setup(args[1], args[2]);
    if (args.Length == 1 && args[0] == "run") return Launch();
    if (args.Length > 0 && args[0] == "serve") return Screens.Serve(Read(), args.Length > 1 ? args[1] : Pipe);
    return 2;
  }
  static Map Read() { return new JavaScriptSerializer().Deserialize<Map>(File.ReadAllText(Settings)); }

  // ---- Once, in the administrator window -----------------------------------
  // The phone's key and this program's key both pass through HUB, where another
  // program could swap them. The code is made from both, comes from the phone's
  // own screen and is typed into a window that only the owner can type in. So a
  // swapped key gives another code, and nothing is kept.
  static int Setup(string owner, string phoneFile) {
    var offer = Path.Combine(Folder, "offer.txt");
    using (var key = Seal.Make()) {
      var pc = Seal.Public(key); File.WriteAllText(offer, Convert.ToBase64String(pc));
      try {
        Console.WriteLine("Open HUB on your iPhone, open the PC screen and tap \"Connect this iPhone\".");
        Console.WriteLine("The phone then shows a code of 16 letters and digits.");
        var until = DateTime.UtcNow.AddMinutes(10);
        for (int tries = 0; tries < 5; tries++) {
          Console.WriteLine(); Console.Write("Type the code from the iPhone here: ");
          var typed = Console.ReadLine(); if (typed == null || DateTime.UtcNow > until) break;
          typed = Seal.Tidy(typed); if (typed.Length == 0) { tries--; continue; }
          var phone = PhoneKey(phoneFile); if (phone == null) { Console.WriteLine("The iPhone has not answered yet. Tap \"Connect this iPhone\" first."); continue; }
          if (typed != Seal.Code(pc, phone)) { Console.WriteLine("That is not the code. Look at the phone again."); continue; }
          File.WriteAllText(Settings, new JavaScriptSerializer().Serialize(new Map { { "owner", new SecurityIdentifier(owner).Value }, { "key", Convert.ToBase64String(key.Key.Export(CngKeyBlobFormat.EccPrivateBlob)) }, { "phone", Convert.ToBase64String(phone) } }));
          Console.WriteLine("The code is right. Tap \"The PC says it is right\" on the iPhone."); return 0;
        }
        Console.WriteLine("Not connected. Nothing was changed."); return 1;
      } finally { File.Delete(offer); }
    }
  }
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern SafeFileHandle CreateFile(string name, uint access, uint share, IntPtr security, uint how, uint flags, IntPtr template);
  [DllImport("kernel32.dll")] static extern int GetFileType(SafeFileHandle file);
  static byte[] PhoneKey(string file) {
    // The file is in the user's folder, so it may be anything: no link is followed, and whatever answers learns nothing about this administrator.
    var opened = CreateFile(file, 0x80000000, 7, IntPtr.Zero, 3, 0x00300000, IntPtr.Zero);
    try { using (opened) { if (opened.IsInvalid || GetFileType(opened) != 1) return null; using (var from = new FileStream(opened, FileAccess.Read)) { var text = new byte[200]; int size = from.Read(text, 0, 200); var key = Convert.FromBase64String(Encoding.ASCII.GetString(text, 0, size).Trim()); return Seal.IsKey(key) ? key : null; } } }
    catch (IOException) { return null; } catch (FormatException) { return null; } catch (UnauthorizedAccessException) { return null; } catch (ArgumentException) { return null; }
  }

  // ---- From the background into the owner's Windows session -----------------
  [StructLayout(LayoutKind.Sequential)] struct SESSION { public int Id; public IntPtr Name; public int State; }
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct STARTUP { public int Size; public string Reserved, Desktop, Title; public int X, Y, Width, Height, XChars, YChars, Fill, Flags; public short Show, More; public IntPtr MoreData, In, Out, Error; }
  [StructLayout(LayoutKind.Sequential)] struct PROCESS { public IntPtr Process, Thread; public int Id, ThreadId; }
  [DllImport("wtsapi32.dll")] static extern bool WTSEnumerateSessions(IntPtr server, int reserved, int version, out IntPtr sessions, out int count);
  [DllImport("wtsapi32.dll")] static extern bool WTSQueryUserToken(int session, out IntPtr token);
  [DllImport("wtsapi32.dll")] static extern void WTSFreeMemory(IntPtr memory);
  [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);
  [DllImport("advapi32.dll", SetLastError = true)] static extern bool DuplicateTokenEx(IntPtr token, uint access, IntPtr security, int level, int kind, out IntPtr made);
  [DllImport("advapi32.dll", SetLastError = true)] static extern bool SetTokenInformation(IntPtr token, int info, ref int value, int size);
  [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool CreateProcessAsUser(IntPtr token, string program, StringBuilder command, IntPtr security, IntPtr threadSecurity, bool inherit, uint flags, IntPtr environment, string folder, ref STARTUP startup, out PROCESS made);
  [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
  [DllImport("kernel32.dll")] static extern uint WaitForSingleObject(IntPtr handle, uint ms);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);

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
  static int Launch() {
    int session = OwnersSession((string)Read()["owner"]); if (session < 0) return 4;
    IntPtr own, token; if (!OpenProcessToken(GetCurrentProcess(), 0x2, out own)) return 5;
    if (!DuplicateTokenEx(own, 0x2000000, IntPtr.Zero, 2, 1, out token) || !SetTokenInformation(token, 12, ref session, 4)) return 5;
    var startup = new STARTUP(); startup.Size = Marshal.SizeOf(typeof(STARTUP)); startup.Desktop = "winsta0\\winlogon"; PROCESS made;
    var program = Process.GetCurrentProcess().MainModule.FileName;
    if (!CreateProcessAsUser(token, program, new StringBuilder("\"" + program + "\" serve"), IntPtr.Zero, IntPtr.Zero, false, 0x08000000, IntPtr.Zero, Folder, ref startup, out made)) return 6;
    WaitForSingleObject(made.Process, 0xFFFFFFFF); return 0;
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

  const int WaitMs = 10000, GreetMs = 4000, QuietMs = 12000, LongestIn = 16384;
  /** A tap that was meant for what was there before must not land on a prompt that has just come up. */
  const int SettleMs = 700;
  static readonly Stopwatch clock = Stopwatch.StartNew();
  static long heard; static volatile bool greeted;

  public static int Serve(Map settings, string name) {
    SetProcessDPIAware();
    using (var key = Seal.Load(Convert.FromBase64String((string)settings["key"]))) {
      var phone = Convert.FromBase64String((string)settings["phone"]); NamedPipeServerStream pipe;
      if (!Seal.IsKey(phone)) return 2;
      try { pipe = new NamedPipeServerStream(name, PipeDirection.InOut, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous, 16384, 262144, Rights((string)settings["owner"])); } catch (IOException) { return 3; } catch (UnauthorizedAccessException) { return 3; }
      var watch = new Thread(() => { for (;;) { Thread.Sleep(500); if (pipe.IsConnected && clock.ElapsedMilliseconds - Interlocked.Read(ref heard) > (greeted ? QuietMs : GreetMs)) { LetGo(); Environment.Exit(0); } } });
      watch.IsBackground = true; watch.Start();
      for (;;) {
        var waiting = pipe.BeginWaitForConnection(null, null);
        if (!waiting.AsyncWaitHandle.WaitOne(WaitMs)) Environment.Exit(0);
        greeted = false; Interlocked.Exchange(ref heard, clock.ElapsedMilliseconds);
        try { pipe.EndWaitForConnection(waiting); Talk(pipe, key, phone); } catch (IOException) { } catch (CryptographicException) { } catch (ObjectDisposedException) { }
        OnHands(() => { lock (hands) { if (buttons.Count + held.Count > 0) { if (!fingers.Here()) fingers.Follow(); LetGo(); } } });
        try { pipe.Disconnect(); } catch (InvalidOperationException) { } catch (IOException) { }
      }
    }
  }
  /** Only the owner's own programs on this PC can knock. What they say still counts for nothing without the phone's key. */
  static PipeSecurity Rights(string owner) {
    var rights = new PipeSecurity();
    rights.AddAccessRule(new PipeAccessRule(new SecurityIdentifier(WellKnownSidType.NetworkSid, null), PipeAccessRights.FullControl, AccessControlType.Deny));
    rights.AddAccessRule(new PipeAccessRule(new SecurityIdentifier(WellKnownSidType.LocalSystemSid, null), PipeAccessRights.FullControl, AccessControlType.Allow));
    rights.AddAccessRule(new PipeAccessRule(new SecurityIdentifier(owner), PipeAccessRights.ReadWrite, AccessControlType.Allow));
    return rights;
  }

  // ---- The sealed line ------------------------------------------------------
  static byte[] Take(Stream from, int size) { var body = new byte[size]; for (int at = 0; at < size;) { int got = from.Read(body, at, size - at); if (got < 1) throw new IOException(); at += got; } return body; }
  static byte[] Next(Stream from) { int size = BitConverter.ToInt32(Take(from, 4), 0); if (size < 1 || size > LongestIn) throw new IOException(); return Take(from, size); }
  static void Put(Stream to, byte[] body) { var whole = new byte[body.Length + 4]; BitConverter.GetBytes(body.Length).CopyTo(whole, 0); body.CopyTo(whole, 4); to.Write(whole, 0, whole.Length); to.Flush(); }
  static void Talk(Stream pipe, ECDiffieHellmanCng pc, byte[] phone) {
    var phoneOnce = Next(pipe); if (!Seal.IsKey(phoneOnce)) return;
    byte[][] keys; using (var once = Seal.Make()) { keys = Seal.Keys(pc, phone, once, phoneOnce); Put(pipe, Seal.Public(once)); }
    using (var from = new Sealed(keys[0])) using (var to = new Sealed(keys[1])) {
      var json = new JavaScriptSerializer(); var view = new View(); var looking = new object(); var gone = false;
      try {
        while (true) {
          var c = json.Deserialize<Map>(Encoding.UTF8.GetString(from.Unseal(Next(pipe))));
          greeted = true; Interlocked.Exchange(ref heard, clock.ElapsedMilliseconds);
          switch ((string)c["k"]) {
            case "look": {
              bool whole = true.Equals(c["whole"]); int quality = Math.Max(20, Math.Min(90, Convert.ToInt32(c["q"]))), wait = Math.Max(0, Math.Min(2000, Convert.ToInt32(c["wait"])));
              OnScreen(() => { lock (looking) { if (gone) return; try { Put(pipe, to.Close(view.Look(whole, quality, wait, () => gone))); } catch (IOException) { } catch (ObjectDisposedException) { } catch (InvalidOperationException) { } } });
              break;
            }
            case "hands": { int turn = Convert.ToInt32(c["turn"]); var events = List(c["e"]); OnHands(() => { lock (hands) foreach (var one in events) Hand(List(one), turn); }); break; }
            case "bye": return;
          }
        }
      } catch (ArgumentException) { } catch (InvalidOperationException) { } catch (KeyNotFoundException) { } catch (InvalidCastException) { } catch (FormatException) { }
      finally { gone = true; lock (looking) { } }
    }
  }
  static object[] List(object list) { return ((ArrayList)list).Cast<object>().ToArray(); }

  // Pictures and taps each have one thread, which moves to the protected desktop.
  class Worker {
    readonly Queue<Action> waiting = new Queue<Action>(); IntPtr joined;
    public Worker() { var thread = new Thread(Work); thread.IsBackground = true; thread.Start(); }
    public void Add(Action one) { lock (waiting) { if (waiting.Count > 500) return; waiting.Enqueue(one); Monitor.Pulse(waiting); } }
    void Work() { for (;;) { Action one; lock (waiting) { while (waiting.Count == 0) Monitor.Wait(waiting); one = waiting.Dequeue(); } try { one(); } catch (Exception) { } } }
    /** True while Windows shows its protected desktop, and this thread is on it. */
    public bool Here() {
      var shown = OpenInputDesktop(0, false, 0x1ff); if (shown == IntPtr.Zero) return false;
      var text = new StringBuilder(256); int needed;
      if (!GetUserObjectInformation(shown, 2, text, 512, out needed) || !String.Equals(text.ToString(), "Winlogon", StringComparison.OrdinalIgnoreCase) || !SetThreadDesktop(shown)) { CloseDesktop(shown); return false; }
      if (joined != IntPtr.Zero) CloseDesktop(joined); joined = shown; return true;
    }
    /** To wherever Windows is now, only to let go of what is still held. */
    public void Follow() { var shown = OpenInputDesktop(0, false, 0x1ff); if (shown == IntPtr.Zero) return; if (!SetThreadDesktop(shown)) { CloseDesktop(shown); return; } if (joined != IntPtr.Zero) CloseDesktop(joined); joined = shown; }
  }
  static readonly Worker eyes = new Worker(), fingers = new Worker();
  static void OnScreen(Action one) { eyes.Add(one); }
  static void OnHands(Action one) { fingers.Add(one); }

  // ---- The picture ----------------------------------------------------------
  // Every time the protected desktop comes up is a turn of its own. A tap says
  // which turn it was meant for.
  static readonly object turns = new object(); static int turn = 0; static bool up = false; static long shownAt = -1;
  static bool Up() { bool here = eyes.Here(); lock (turns) { if (here && !up) { turn++; shownAt = -1; } up = here; } return here; }
  static readonly ImageCodecInfo jpeg = ImageCodecInfo.GetImageEncoders().First(e => e.MimeType == "image/jpeg");
  static readonly IntPtr beam = LoadCursor(IntPtr.Zero, 32513), hand = LoadCursor(IntPtr.Zero, 32649);

  class View {
    int[] sent; int width, height, seen = -1, x, y; byte kind;
    /** A picture in the form the phone reads (1, the turn, then what changed), or 2 when the normal desktop is back. */
    public byte[] Look(bool whole, int quality, int waitMs, Func<bool> gone) {
      long until = clock.ElapsedMilliseconds + waitMs;
      // Asking for what changed means that the phone has drawn this turn's first picture.
      lock (turns) if (!whole && up && seen == turn && shownAt < 0) shownAt = clock.ElapsedMilliseconds;
      for (;;) {
        if (!Up()) { sent = null; return new byte[] { 2 }; }
        int w = GetSystemMetrics(0), h = GetSystemMetrics(1), now; lock (turns) now = turn;
        if (whole || sent == null || w != width || h != height || now != seen) { sent = null; whole = true; }
        var read = new int[w * h]; var area = Rectangle.Empty;
        using (var picture = new Bitmap(w, h, PixelFormat.Format32bppRgb)) {
          using (var g = Graphics.FromImage(picture)) g.CopyFromScreen(0, 0, 0, 0, new Size(w, h), CopyPixelOperation.SourceCopy);
          var data = picture.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format32bppRgb);
          try { Marshal.Copy(data.Scan0, read, 0, read.Length); } finally { picture.UnlockBits(data); }
          area = whole ? new Rectangle(0, 0, w, h) : Changed(sent, read, w, h);
          var pointer = Pointer(); bool moved = pointer.X != x || pointer.Y != y || pointer.Cursor != kind;
          if (area.IsEmpty && !moved && clock.ElapsedMilliseconds < until && !gone()) { Thread.Sleep(60); continue; }
          // Left while it was being read: what was read may be half of each.
          if (!Up()) { sent = null; return new byte[] { 2 }; }
          x = pointer.X; y = pointer.Y; kind = pointer.Cursor; sent = read; width = w; height = h; seen = now;
          using (var memory = new MemoryStream()) using (var o = new BinaryWriter(memory)) {
            o.Write((byte)1); o.Write(now); o.Write((byte)(whole ? 1 : 0)); o.Write((ushort)w); o.Write((ushort)h); o.Write((ushort)w); o.Write((ushort)h); o.Write((short)x); o.Write((short)y); o.Write(kind); o.Write((byte)(area.IsEmpty ? 0 : 1));
            if (!area.IsEmpty) using (var part = picture.Clone(area, PixelFormat.Format24bppRgb)) using (var options = new EncoderParameters(1)) using (var made = new MemoryStream()) {
              options.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, (long)quality); part.Save(made, jpeg, options);
              o.Write((ushort)area.X); o.Write((ushort)area.Y); o.Write((ushort)area.Width); o.Write((ushort)area.Height); o.Write((int)made.Length); o.Write(made.ToArray());
            }
            o.Flush(); return memory.ToArray();
          }
        }
      }
    }
    struct Spot { public int X, Y; public byte Cursor; }
    static Spot Pointer() { var info = new CURSORINFO(); info.Size = Marshal.SizeOf(typeof(CURSORINFO)); return GetCursorInfo(ref info) ? new Spot { X = info.X, Y = info.Y, Cursor = (byte)(info.Cursor == beam ? 2 : info.Cursor == hand ? 3 : 1) } : new Spot(); }
    static Rectangle Changed(int[] a, int[] b, int w, int h) {
      int left = w, right = -1, top = h, bottom = -1;
      for (int row = 0, at = 0; row < h; row++) for (int column = 0; column < w; column++, at++) if (a[at] != b[at]) { if (column < left) left = column; if (column > right) right = column; if (row < top) top = row; bottom = row; }
      return right < 0 ? Rectangle.Empty : Rectangle.FromLTRB(left, top, right + 1, bottom + 1);
    }
  }

  // ---- The owner's taps and typing -------------------------------------------
  static readonly object hands = new object();
  static readonly HashSet<string> buttons = new HashSet<string>(); static readonly List<ushort> held = new List<ushort>();
  static readonly Dictionary<string, ushort> names = new Dictionary<string, ushort> {
    {"shift", 0x10}, {"ctrl", 0x11}, {"alt", 0x12}, {"win", 0x5B}, {"enter", 0x0D}, {"tab", 0x09}, {"esc", 0x1B}, {"space", 0x20}, {"backspace", 0x08}, {"delete", 0x2E},
    {"left", 0x25}, {"up", 0x26}, {"right", 0x27}, {"down", 0x28}, {"home", 0x24}, {"end", 0x23} };
  static readonly HashSet<ushort> extended = new HashSet<ushort> { 0x5B, 0x2E, 0x25, 0x26, 0x27, 0x28, 0x24, 0x23 };
  static ushort[] Combo(object text) { return ((string)text).Split('+').Select(one => { ushort key; return names.TryGetValue(one, out key) ? key : one.Length == 1 && (one[0] >= 'a' && one[0] <= 'z' || one[0] >= '0' && one[0] <= '9') ? (ushort)(one[0] >= 'a' ? one[0] - 32 : one[0]) : (ushort)0; }).ToArray(); }
  static void Send(params INPUT[] inputs) { SendInput((uint)inputs.Length, inputs, Marshal.SizeOf(typeof(INPUT))); }
  static INPUT Mouse(uint flags, uint data) { var i = new INPUT(); i.type = 0; i.u.mi.dwFlags = flags; i.u.mi.mouseData = data; return i; }
  static INPUT Key(ushort vk, ushort scan, uint flags) { var i = new INPUT(); i.type = 1; i.u.ki.wVk = vk; i.u.ki.wScan = scan; i.u.ki.dwFlags = flags; return i; }
  static INPUT Press(ushort vk, bool down) { return Key(vk, (ushort)MapVirtualKey(vk, 0), (extended.Contains(vk) ? 1u : 0u) | (down ? 0u : 2u)); }
  static uint Flag(string button, bool down) { return button == "r" ? (down ? 0x8u : 0x10u) : (down ? 0x2u : 0x4u); }
  static void LetGo() {
    foreach (var key in held) Send(Press(key, false)); held.Clear();
    foreach (var button in buttons) Send(Mouse(Flag(button, false), 0)); buttons.Clear();
  }
  static void Hand(object[] one, int wanted) {
    if (!fingers.Here()) { fingers.Follow(); LetGo(); return; }
    var kind = (string)one[0];
    if (kind == "u") { if (buttons.Remove((string)one[1])) Send(Mouse(Flag((string)one[1], false), 0)); foreach (var key in held) Send(Press(key, false)); held.Clear(); return; }
    lock (turns) if (!up || wanted != turn || shownAt < 0 || clock.ElapsedMilliseconds - shownAt < SettleMs) return;
    switch (kind) {
      case "m": SetCursorPos(Convert.ToInt32(one[1]), Convert.ToInt32(one[2])); return;
      case "d": {
        var button = (string)one[1]; if (button != "l" && button != "r") return;
        if (one.Length > 2) foreach (var key in Combo(one[2])) if (key >= 0x10 && key <= 0x12) { held.Add(key); Send(Press(key, true)); }
        buttons.Add(button); Send(Mouse(Flag(button, true), 0)); return;
      }
      case "w": Send(Mouse(true.Equals(one[2]) ? 0x1000u : 0x800u, unchecked((uint)Convert.ToInt32(one[1])))); return;
      case "t": foreach (char letter in (string)one[1]) { if (letter == '\n') Send(Press(0x0D, true), Press(0x0D, false)); else if (letter != '\r') Send(Key(0, letter, 4), Key(0, letter, 6)); } return;
      case "k": {
        var keys = Combo(one[1]); if (keys.Length > 5 || keys.Contains((ushort)0)) return;
        Send(keys.Select(key => Press(key, true)).ToArray()); Thread.Sleep(25); Send(keys.Reverse().Select(key => Press(key, false)).ToArray()); return;
      }
    }
  }
}
