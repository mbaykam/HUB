// Fifteen everyday steps on a small window of its own, once with the mouse and
// once the way HUB does it now (pressed through Windows, mouse as the second
// way). Uses the real screen of this PC for about a minute; touches no other
// window. Not part of the tests:
//   node --experimental-transform-types --no-warnings --import ./scripts/register-path-aliases.mts scripts/pc-control-benchmark.mjs
import { spawn } from "node:child_process";
import { mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { WindowsDesktopInput } from "../packages/harness-overlay/src/host/desktop-helper.ts";
import { readScreenText } from "../packages/harness-overlay/src/host/desktop-text.ts";

const TITLE = "HUB practice window";
// "Covered" lies under a clear panel, as buttons under an invisible layer do: the mouse hits the panel.
const WINDOW = String.raw`
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$f = New-Object Windows.Forms.Form; $f.Text = '${TITLE}'; $f.Size = '760,560'; $f.StartPosition = 'CenterScreen'; $f.TopMost = $true
function Say($t) { [Console]::Out.WriteLine($t); [Console]::Out.Flush() }
$n = 0
foreach ($name in 'Save','Open','Print','Copy','Paste','Undo','Next','Back') { $b = New-Object Windows.Forms.Button; $b.Text = $name; $b.SetBounds(20 + 120 * ($n % 4), 20 + 50 * [Math]::Floor($n / 4), 100, 34); $b.Add_Click({ Say ('pressed ' + $this.Text) }); $f.Controls.Add($b); $n++ }
foreach ($i in 0, 1) { $c = New-Object Windows.Forms.CheckBox; $c.Text = ('Sound', 'Dark mode')[$i]; $c.SetBounds(20 + 150 * $i, 140, 140, 24); $c.Add_CheckedChanged({ Say ('pressed ' + $this.Text) }); $f.Controls.Add($c) }
$r = New-Object Windows.Forms.RadioButton; $r.Text = 'Large'; $r.SetBounds(320, 140, 100, 24); $r.Add_CheckedChanged({ Say ('pressed ' + $this.Text) }); $f.Controls.Add($r)
$tiny = New-Object Windows.Forms.Button; $tiny.Text = 'x1'; $tiny.Font = New-Object Drawing.Font 'Segoe UI', 5; $tiny.SetBounds(460, 142, 22, 14); $tiny.Add_Click({ Say 'pressed x1' }); $f.Controls.Add($tiny)
$ask = New-Object Windows.Forms.Button; $ask.Text = 'Ask me'; $ask.SetBounds(20, 180, 100, 34); $ask.Add_Click({ Say 'pressed Ask me'; $d = New-Object Windows.Forms.Form; $d.Text = 'HUB practice question'; $d.TopMost = $true; $d.Size = '260,120'; $t = New-Object Windows.Forms.Timer; $t.Interval = 2500; $t.Add_Tick({ $d.Close() }.GetNewClosure()); $t.Start(); [void]$d.ShowDialog(); $t.Dispose() }); $f.Controls.Add($ask)
$late = New-Object Windows.Forms.Button; $late.Text = 'Load'; $late.SetBounds(140, 180, 100, 34); $late.Add_Click({ Say 'pressed Load'; $t = New-Object Windows.Forms.Timer; $t.Interval = 1500; $t.Add_Tick({ $t.Stop(); $l = New-Object Windows.Forms.Label; $l.Text = 'Finished loading'; $l.SetBounds(260, 190, 200, 24); $f.Controls.Add($l) }.GetNewClosure()); $t.Start() }); $f.Controls.Add($late)
$p = New-Object Windows.Forms.Panel; $p.SetBounds(20, 240, 400, 60); $p.Add_Paint({ $_.Graphics.DrawString('Drawn words 4721', (New-Object Drawing.Font 'Segoe UI', 16), [Drawing.Brushes]::Black, 10, 10) }); $f.Controls.Add($p)
$f.Add_Shown({ $f.Activate(); Say 'ready' }); [void]$f.ShowDialog()
`;
const signal = AbortSignal.timeout(110_000), root = await mkdtemp(join(tmpdir(), "hub-practice-")), input = new WindowsDesktopInput(root), rest = ms => new Promise(go => setTimeout(go, ms));
async function round(way) {
  const script = join(root, way + ".ps1"); await writeFile(script, "\ufeff" + WINDOW, "utf8");
  const child = spawn("powershell.exe", ["-NoProfile", "-STA", "-ExecutionPolicy", "Bypass", "-File", script], { windowsHide: false }), said = []; let text = "";
  child.stdout.on("data", part => { text += part; said.splice(0, said.length, ...text.split(/\r?\n/).filter(Boolean)); });
  const rows = [], note = (name, ok, ms, more = "") => { rows.push(ok); console.log(way.padEnd(6), ok ? "ok  " : "FAIL", String(Math.round(ms)).padStart(5), "ms", name, more); };
  try {
    for (let n = 0; n < 60 && !said.includes("ready"); n++) await rest(250);
    const window = (await input.windows(signal)).find(w => w.title === TITLE); await input.run({ op: "focus", handle: window.handle }, signal); await rest(300);
    const controls = await input.controls(signal), at = name => controls.find(c => c.name === name);
    for (const name of ["Save", "Open", "Print", "Copy", "Paste", "Undo", "Next", "Back", "Sound", "Dark mode", "Large", "x1", "Load"]) {
      const c = at(name), began = performance.now(); if (!c) { note(name, false, 0, "not listed"); continue; }
      const under = await input.at(Math.round(c.left + c.width / 2), Math.round(c.top + c.height / 2), signal);
      if (!under?.path.some(p => p.name === name)) { note(name, false, 0, "something else is there"); continue; }
      await input.run({ op: "click", x: Math.round(c.left + c.width / 2), y: Math.round(c.top + c.height / 2), button: "left", count: 1, ...(way === "now" ? { named: { kind: c.kind, name } } : {}) }, signal);
      const ms = performance.now() - began; for (let n = 0; n < 20 && !said.includes("pressed " + name); n++) await rest(50);
      note(name, said.filter(s => s === "pressed " + name).length === 1, ms);
    }
    let began = performance.now(), seen = false; while (!seen && performance.now() - began < 5000) { seen = await input.sees("Finished loading", signal); if (!seen) await rest(200); }
    note("wait for 'Finished loading'", seen, performance.now() - began);
    began = performance.now(); const area = { left: window.left, top: window.top + 200, width: 460, height: 160 }, { data, width } = await input.capture(signal, { area });
    const lines = await readScreenText(root, data, signal); note("read drawn words", lines.some(l => /4721/.test(l.text)), performance.now() - began, `enlarged to ${width} wide: ${lines.map(l => l.text).join(" / ").slice(0, 120)}`);
    const c = at("Ask me"); began = performance.now();
    await input.run({ op: "click", x: Math.round(c.left + 30), y: Math.round(c.top + 10), button: "left", count: 1, ...(way === "now" ? { named: { kind: c.kind, name: c.name } } : {}) }, signal);
    const ms = performance.now() - began; await rest(3200); note("button that opens a question, pressed once", said.filter(s => s === "pressed Ask me").length === 1, ms);
  } finally { child.kill(); await rest(400); }
  console.log(way, `${rows.filter(Boolean).length}/${rows.length}`);
}
try { for (const way of ["mouse", "now"]) await round(way); } finally { input.dispose(); await rest(500); await rm(root, { recursive: true, force: true }).catch(() => {}); }
process.exit(0);
