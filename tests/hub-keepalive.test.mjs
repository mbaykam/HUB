import assert from "node:assert/strict";
import { execFile, spawn } from "node:child_process";
import { copyFile, mkdir, mkdtemp, readFile, rm, stat, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { describe, test } from "node:test";
import { fileURLToPath } from "node:url";

const script = fileURLToPath(new URL("../scripts/keepalive/hub-keepalive.ps1", import.meta.url));
const skip = process.platform === "win32" ? false : "Windows only";
let count = 0;

/** A stand-in for HUB: a copy of Node under a name of its own. */
async function stand() {
  const root = await mkdtemp(join(tmpdir(), "hub-keepalive-"));
  const name = `KeepAliveStandIn${process.pid}x${++count}`;
  const app = join(root, "app"), data = join(root, "data");
  await mkdir(app); await mkdir(join(data, "hub-keepalive"), { recursive: true });
  await copyFile(process.execPath, join(app, `${name}.exe`));
  const powershell = (...args) => new Promise((resolve, reject) => execFile("powershell.exe",
    ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", ...args], { windowsHide: true, timeout: 60_000 },
    (error, stdout) => error ? reject(error) : resolve(stdout.trim())));
  const ids = async () => (await powershell("-Command", `(Get-Process -Name ${name} -ErrorAction SilentlyContinue).Id -join ' '`)).split(" ").filter(Boolean).map(Number);
  return {
    root, data, ids,
    log: () => readFile(join(data, "hub-keepalive", "keepalive.log"), "utf8").catch(() => ""),
    lock: join(data, "hub-maintenance.lock"),
    run: () => powershell("-File", script, "-Data", data, "-App", app, "-ProcessName", name, "-AnswerSeconds", "1", "-SettleSeconds", "0", "-StartupMinutes", "0"),
    /** Listens; answers, or takes the connection and stays silent. */
    async start(answers) {
      const code = answers
        ? "require('http').createServer((q,r)=>{r.statusCode=401;r.end()}).listen(0,'127.0.0.1',()=>console.log('up'))"
        : "require('net').createServer(()=>{}).listen(0,'127.0.0.1',()=>console.log('up'))";
      const child = spawn(join(app, `${name}.exe`), ["-e", code], { stdio: ["ignore", "pipe", "ignore"], windowsHide: true });
      await new Promise((resolve) => child.stdout.once("data", resolve));
      return child;
    },
    async clean() {
      await powershell("-Command", `Get-Process -Name ${name} -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep -Milliseconds 300`);
      await rm(root, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
    },
  };
}

describe("keep-alive", { concurrency: true }, () => {
test("HUB that is not running is started, except during maintenance", { skip }, async () => {
  const hub = await stand();
  try {
    await writeFile(hub.lock, "install");
    await hub.run();
    assert.match(await hub.log(), /maintenance or an install is in progress/);
    assert.doesNotMatch(await hub.log(), /started it/);
    await rm(hub.lock);
    await hub.run();
    assert.match(await hub.log(), /was not running; started it/);
  } finally { await hub.clean(); }
});

test("HUB that answers is left alone, also with only a refusal", { skip }, async () => {
  const hub = await stand();
  try {
    const child = await hub.start(true);
    for (let i = 0; i < 4; i++) await hub.run();
    assert.deepEqual(await hub.ids(), [child.pid]);
    assert.equal(await hub.log(), "");
  } finally { await hub.clean(); }
});

test("a frozen HUB is started again after three checks, never during an install", { skip }, async () => {
  const hub = await stand();
  try {
    const child = await hub.start(false);
    await hub.run(); await hub.run();
    assert.deepEqual(await hub.ids(), [child.pid], "Two misses are not enough");
    await writeFile(hub.lock, "install");
    await hub.run();
    assert.deepEqual(await hub.ids(), [child.pid], "Maintenance wins");
    await rm(hub.lock);
    await hub.run();
    assert.equal((await hub.ids()).includes(child.pid), false, "The frozen one is gone");
    assert.match(await hub.log(), /did not answer three times in a row; started it again/);
    await assert.rejects(stat(hub.lock), "The maintenance lock is taken away again");
  } finally { await hub.clean(); }
});
});
