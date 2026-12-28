Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Diagnostics; using System.Runtime.InteropServices; using System.Text; using System.Threading;
public static class Watch {
  delegate bool Each(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(Each e, IntPtr l);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] static extern bool IsZoomed(IntPtr h);
  [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint c);
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [StructLayout(LayoutKind.Sequential)] public struct R { public int l,t,r,b; }
  [StructLayout(LayoutKind.Sequential)] public struct P { public int len, flags, cmd; public int a,b,c,d; public R n; }
  [DllImport("user32.dll")] static extern bool GetWindowPlacement(IntPtr h, ref P p);
  [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out R r);
  public class W { public IntPtr H; public string Text; public bool Iconic, Zoomed, Main; }
  public static List<W> Now(string name) {
    var pids = new HashSet<uint>(); foreach (var p in Process.GetProcessesByName(name)) pids.Add((uint)p.Id);
    var all = new List<W>();
    EnumWindows((h,l) => { uint pid; GetWindowThreadProcessId(h, out pid);
      if (!pids.Contains(pid) || !IsWindowVisible(h)) return true;
      var t = new StringBuilder(200); GetWindowText(h,t,200); var c = new StringBuilder(200); GetClassName(h,c,200);
      var pl = new P(); pl.len = Marshal.SizeOf(typeof(P)); GetWindowPlacement(h, ref pl); R r; GetWindowRect(h, out r);
      all.Add(new W { H=h, Iconic=IsIconic(h), Zoomed=IsZoomed(h), Main=c.ToString().StartsWith("Chrome_WidgetWin") && GetWindow(h,4)==IntPtr.Zero,
        Text = String.Format("{0} [{1}] {2}{3}{4} normal={5}x{6}@{7},{8} rect={9},{10},{11},{12} owner={13}", c, t, IsIconic(h)?"TASKBAR":"OPEN", IsZoomed(h)?" maximized":"", GetForegroundWindow()==h?" front":"", pl.n.r-pl.n.l, pl.n.b-pl.n.t, pl.n.l, pl.n.t, r.l,r.t,r.r,r.b, GetWindow(h,4)!=IntPtr.Zero) });
      return true; }, IntPtr.Zero);
    return all;
  }
  static Thread th; static volatile bool on; public static List<string> Log = new List<string>(); public static volatile bool EverOpen;
  public static void Start(string name) { Log = new List<string>(); EverOpen=false; on = true; var sw = Stopwatch.StartNew(); string last="";
    th = new Thread(() => { while(on) { try { var parts = new List<string>(); foreach (var w in Now(name)) { parts.Add(w.Text); if (w.Main && !w.Iconic) EverOpen = true; }
      var s = String.Join(" || ", parts); if (s != last) { last = s; lock(Log) Log.Add(sw.ElapsedMilliseconds + "ms " + (s==""?"(no window)":s)); } } catch {} Thread.Sleep(15); } }); th.IsBackground = true; th.Start(); }
  public static string[] Stop() { on=false; th.Join(); return Log.ToArray(); }
}
'@
$script:failed = 0
function Check($ok, $what) { if ($ok) { Write-Host "PASS $what" } else { Write-Host "FAIL $what"; $script:failed++ } }
function Main($name) { [Watch]::Now($name) | Where-Object Main | Select-Object -First 1 }
function Until($seconds, [scriptblock]$test) { $end=(Get-Date).AddSeconds($seconds); while((Get-Date) -lt $end){ if(& $test){return $true}; Start-Sleep -Milliseconds 100 }; $false }
