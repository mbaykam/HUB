import {execFile, spawn} from "node:child_process";
import {existsSync, readFileSync, writeFileSync} from "node:fs";
import {createServer} from "node:http";
import WebSocket from "ws";
import {createLiveScreen} from "../../packages/harness-overlay/src/host/live-screen.ts";
import {WindowsPicture} from "../../packages/harness-overlay/src/host/live-picture.ts";
import {PermissionScreens} from "../../packages/harness-overlay/src/host/permission-screens.ts";
import {AdminHands, ownerHands} from "../../packages/harness-overlay/src/host/admin-hands.ts";
import {desktopLock, sharedDesktopInput} from "../../packages/harness-overlay/src/host/desktop-control.ts";
import {WorkFeed} from "../../packages/harness-overlay/src/host/live-work.ts";
const part = process.argv[2], W = "C:\\probe\\", wait = ms => new Promise(r => setTimeout(r, ms)); let failed = 0;
const check = (ok, what) => { console.log((ok ? "PASS " : "FAIL ") + what); if (!ok) failed++; return ok; };
const until = async (f, ms) => { for (const end = Date.now() + ms; Date.now() < end; await wait(20)) { const v = await f(); if (v) return v; } return undefined; };
const run = (exe, a) => new Promise(r => execFile(exe, a, {encoding: "utf8"}, (e, out, err) => r(e ? "ERROR " + (err || e.message) : out.trim())));
const ps = (...a) => run("powershell.exe", ["-NoProfile", "-ExecutionPolicy", "Bypass", ...a]);
setTimeout(() => { console.log("FAIL took too long"); process.exit(1); }, 125_000);
console.log(await ps("-Command", "(whoami /groups | Select-String 'S-1-16-').ToString().Trim()"));

// HUB as it is, with everything real
const root = W + "desktop", live = createLiveScreen({reject: () => undefined, picture: new WindowsPicture(root), lock: desktopLock, work: new WorkFeed(), permission: new PermissionScreens(),
  hands: {...ownerHands({handReady: s => sharedDesktopInput(root).handReady(s), hand: e => sharedDesktopInput(root).hand(e)}, new AdminHands()), aside: s => sharedDesktopInput(root).aside(s)}, wake: s => sharedDesktopInput(root).wake(s)});
const server = createServer(); server.on("upgrade", live.upgrade); await new Promise(r => server.listen(0, "127.0.0.1", r));
// The iPhone app as it is today: these messages and nothing else
const phone = {pictures: 0, said: [], n: 0, width: 0}, socket = new WebSocket(`ws://127.0.0.1:${server.address().port}/api/hub/live-screen`, {headers: {"x-hub-live-screen": "1"}});
const send = v => socket.send(JSON.stringify(v)), last = t => phone.said.filter(o => o.t === t).at(-1), at = () => performance.now();
socket.on("message", (data, binary) => {
  if (!binary) { const said = JSON.parse(String(data)); phone.said.push(said); if (said.t === "screen" || said.t === "notice" && said.text) console.log("    words:", said.text); return; }
  phone.pictures++; phone.at = Date.now(); phone.size = [data.readUInt16LE(6), data.readUInt16LE(8)]; phone.pointer = [data.readInt16LE(14), data.readInt16LE(16)];
  if (data[5] === 1 && data[19]) { phone.whole = Buffer.from(data.subarray(32, 32 + data.readUInt32LE(28))); phone.wholes = (phone.wholes ?? 0) + 1; console.log("    phone", new Date().toISOString().slice(17, 23), "whole", phone.wholes); }
  send({t: "ack", n: data.readUInt32LE(1)});
});
await until(() => last("hello"), 5000); setInterval(() => send({t: "beat", at: at()}), 2000); send({t: "beat", at: at()});
const tap = (...e) => send({t: "in", id: last("control")?.id, n: ++phone.n, at: at(), e});
const light = async name => { writeFileSync(W + name + ".jpg", phone.whole); return ps("-Command", `Add-Type -AssemblyName System.Drawing; $b = New-Object Drawing.Bitmap '${W}${name}.jpg'; $n = 0; $s = 0; for ($x = 0; $x -lt $b.Width; $x += 16) { for ($y = 0; $y -lt $b.Height; $y += 16) { $s += $b.GetPixel($x, $y).GetBrightness(); $n++ } }; [int](100 * $s / $n)`); };
const guarded = async () => /hub-permission/.test(await run("tasklist.exe", ["/fi", "imagename eq hub-permission.exe"]));
const ask = async (mark, file, ...a) => {
  spawn("powershell.exe", ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", W + file, ...a], {stdio: "ignore"}); const before = phone.wholes;
  await new Promise(r => { const p = spawn("powershell.exe", ["-NoProfile", "-Command", `$s = New-Object -ComObject WScript.Shell; for ($i = 0; $i -lt 100; $i++) { $s.SendKeys('%'); if ($s.AppActivate('ask-${mark}')) { Set-Content C:\\probe\\front 1; break }; Start-Sleep -Milliseconds 250 }; Set-Content C:\\probe\\${mark}.go 1`], {stdio: "ignore"}); p.once("exit", r); });
  const came = check(await until(async () => phone.wholes > before && await guarded(), 25_000), mark + ": the prompt is on the phone");
  if (!came) console.log("    front", existsSync(W + "front"), "files", await ps("-Command", "(Get-ChildItem C:\\probe).Name -join ' '; Get-Process consent, powershell -ErrorAction SilentlyContinue | ForEach-Object { $_.Name + ' ' + $_.MainWindowTitle }; Get-Content C:\\probe\\*.no"), last("control"), phone.pictures);
  return came;
};
const back = async what => { const t = Date.now(), before = phone.wholes; check(await until(() => !last("screen") || phone.at > t, 5000) && await until(() => phone.wholes > before, 20_000), `${what}: the normal picture is back after ${Date.now() - t} ms`); await wait(300); check(Number(await light("back")) > 10, `${what}: and it is not black`); };

send({t: "watch", source: "pc", size: "full"}); check(await until(() => phone.whole, 40_000), "the desktop is on the phone");
send({t: "control", key: last("hello").key}); check(await until(() => last("control")?.on, 25_000), "control started"); await wait(500);
const usual = Number(await light("usual")); console.log("    light of the desktop", usual);

if (part === "prompt") {
  if (await ask("no", "as.ps1", "owner2", "no")) { await wait(400); console.log("    light", await light("no")); check(!last("screen"), "no: no words, just the prompt"); tap(["m", 300, 200]); check(await until(() => phone.pointer[0] === 300 && phone.pointer[1] === 200, 3000), "no: the pointer follows the finger"); tap(["k", "esc"]); await back("no"); check(await until(() => existsSync(W + "no.no"), 5000) && !existsSync(W + "no.yes"), "no: answered no, nothing ran"); }
  if (await ask("yes", "as.ps1", "owner2", "yes")) { await wait(400); const [w, h] = phone.size; const before = phone.wholes; for (let y = Math.round(h * 0.86); y > h * 0.5 && phone.wholes === before; y -= 12) { tap(["m", Math.round(w * 0.4), y], ["d", "l"], ["u", "l"]); phone.y = y; await wait(200); if (existsSync(W + "yes.yes") && !phone.told) { phone.told = 1; console.log("    ran", new Date().toISOString().slice(17, 23), "after a tap at", y); } } check(await until(() => existsSync(W + "yes.yes"), 8000), "yes: a tap on Yes let it run, at height " + phone.y); check(phone.wholes > before || await until(() => phone.wholes > before, 5000), "yes: the normal picture is back"); await wait(300); check(Number(await light("back2")) > 10, "yes: and it is not black"); }
}
if (part === "password") {
  if (await ask("password", "as.ps1", "plain3", "password")) { await wait(400); tap(["t", "Aa1!probe-Zz9"]); await wait(500); tap(["k", "enter"]); await back("password"); check(await until(() => existsSync(W + "password.yes"), 8000), "password: the typed password let it run"); }
}
if (part === "lock") {
  const before = phone.wholes; await run("rundll32.exe", ["user32.dll,LockWorkStation"]); check(await until(async () => phone.wholes > before && await guarded(), 15_000), "lock: the lock screen is on the phone"); await wait(1500); console.log("    light", await light("lock")); check(Number(await light("lock")) > 5, "lock: it is not black");
  tap(["k", "enter"]); await wait(2500); tap(["t", "Aa1!probe-Zz9"]); await wait(400); tap(["k", "enter"]); await back("lock"); check(await until(async () => !await guarded(), 15_000), "lock: unlocked, and the program has ended");
}
if (part === "cad") {
  const before = phone.wholes; writeFileSync(W + "sas.go", "1"); check(await until(async () => phone.wholes > before && await guarded(), 20_000), "cad: the Ctrl+Alt+Del screen is on the phone"); await wait(1200); console.log("    light", await light("cad")); console.log(await ps("-File", W + "art.ps1", W + "cad.jpg", "0", "0", "1024", "768", "109", "38"));
  const shown = phone.wholes; tap(["k", "esc"]); if (!await until(() => phone.wholes > shown, 2500)) { console.log("    esc did not close it, so Cancel"); tap(["m", 512, 505], ["d", "l"], ["u", "l"]); } check(await until(() => phone.wholes > shown, 6000), "cad: it closes from the phone, and the normal picture is back"); await wait(400); check(Number(await light("back")) > 10, "cad: and it is not black");
}
if (part === "admin") {
  writeFileSync(W + "admin.go", "1"); await until(() => existsSync(W + "admin.up"), 20_000); await wait(4000); const t = Date.now();
  tap(["m", 300, 180], ["d", "l"], ["u", "l"]); await wait(300); tap(["t", "hello from the phone"]); check(await until(() => existsSync(W + "typed.txt") && readFileSync(W + "typed.txt", "utf8") === "hello from the phone", 6000), "admin: typing arrives in the administrator window");
  tap(["m", 200, 310], ["d", "l"], ["u", "l"]); check(await until(() => existsSync(W + "pressed.txt"), 6000), "admin: a tap presses its button"); check(phone.at > t, "admin: its picture keeps moving"); check(!last("notice")?.text, "admin: no words about taps being ignored");
}
send({t: "release"}); await wait(200); check(await until(async () => !await guarded(), 15_000), "the program has ended by itself");
console.log(failed ? failed + " FAILED" : "ALL PASSED"); live.dispose(); process.exit(failed ? 1 : 0);
