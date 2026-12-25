import test from "node:test";
import assert from "node:assert/strict";
import {spawn} from "node:child_process";
import {createServer} from "node:net";
import {mkdir, mkdtemp, readFile, rm, stat, writeFile} from "node:fs/promises";
import {homedir, tmpdir} from "node:os";
import {join} from "node:path";
import {BuildEngine, BuildEngineError, BuildScriptError, enginePython} from "../packages/harness-overlay/src/host/builds-engine.ts";
import {BUILD_WORKER} from "../packages/harness-overlay/src/host/builds-worker.ts";

const engine = {root: "", value: undefined};
const installed = new BuildEngine(tmpdir()).installed();
const real = {skip: installed ? false : "the 3D tools are not installed on this computer", timeout: 600_000};
const forward = path => path.replaceAll("\\", "/");

test.before(async () => {
  engine.root = await mkdtemp(join(tmpdir(), "hub-builds-"));
  engine.value = new BuildEngine(join(engine.root, "engine"), {startMs: 400_000});
});
test.after(async () => {
  await engine.value?.dispose();
  await rm(engine.root, {recursive: true, force: true, maxRetries: 10, retryDelay: 300});
});
const run = (code, extra = {}) => engine.value.run({code, ...extra}, join(engine.root, "out"));
const refusal = async (code, pattern) => assert.rejects(run(code), error => { assert.ok(error instanceof BuildScriptError, String(error)); assert.match(error.message, pattern); return true; });

test("a missing engine is reported as the PC's problem, not the script's", async () => {
  const none = new BuildEngine(join(engine.root, "none"), {python: join(engine.root, "no-python.exe")});
  await assert.rejects(none.run({code: "part('a', Box(1,1,1))"}, engine.root), BuildEngineError);
  await none.dispose();
});

/** Reads the STEP with the CAD kernel and the 3MF as a slicer would. */
async function reopened(folder) {
  const script = join(engine.root, "reopen.py");
  await writeFile(script, `
import collections, json, sys, zipfile, xml.etree.ElementTree as ET
from build123d import import_step
shape = import_step(sys.argv[1] + "/model.step")
box = shape.bounding_box().size
print_parts, ns = [], "{http://schemas.microsoft.com/3dmanufacturing/core/2015/02}"
model = ET.fromstring(zipfile.ZipFile(sys.argv[1] + "/print.3mf").read("3D/3dmodel.model"))
for item in model.iter(ns + "object"):
    points = [[float(v.get(k)) for k in "xyz"] for v in item.iter(ns + "vertex")]
    edges = collections.Counter()
    for t in item.iter(ns + "triangle"):
        a, b, c = (int(t.get(k)) for k in ("v1", "v2", "v3"))
        edges.update([(a, b), (b, c), (c, a)])
    # Closed: every edge is walked once in each direction.
    closed = all(n == 1 and edges.get((b, a)) == 1 for (a, b), n in edges.items())
    print_parts.append({"name": item.get("name"), "size": [round(max(p[k] for p in points) - min(p[k] for p in points), 2) for k in range(3)], "closed": closed, "low": round(min(p[2] for p in points), 3)})
print(json.dumps({"step": {"solids": len(shape.solids()), "valid": bool(shape.is_valid), "size": [round(v, 2) for v in (box.X, box.Y, box.Z)]}, "print": print_parts}))
`);
  const out = await new Promise((resolve, reject) => {
    const child = spawn(enginePython(), ["-I", script, folder], {windowsHide: true}); let text = "", errors = "";
    child.stdout.on("data", d => { text += d; }); child.stderr.on("data", d => { errors += d; });
    child.on("close", code => code ? reject(Error(errors.slice(-800))) : resolve(text));
  });
  return JSON.parse(out.trim().split(/\r?\n/).at(-1));
}

const LID_BOX = `
w = size("Inside width", 60, 20, 200, "What it must hold")
t = 2
body = Pos(0, 0, 16) * Box(w + 2 * t, 44, 32) - Pos(0, 0, 17.01) * Box(w, 40, 30.02)
lid = Pos(0, 0, 33) * Box(w + 2 * t, 44, 2) + Pos(0, 0, 30) * Box(w - 0.5, 39.5, 4)
part("Box", body)
part("Lid", lid, explode=(0, 0, 25), print_turn=(180, 0, 0))
measure("Outside width", body.bounding_box().size.X, w + 4)
step("Push the lid into the box.")
buy("M3 screw", 4)
guess("The walls are 2 mm.")
`;

test("a box with a lid is built, measured, checked and exported", real, async () => {
  const report = await run(LID_BOX, {full: true, exports: ["stl", "3mf", "step"]});
  assert.deepEqual(report.problems, []);
  assert.deepEqual(report.parts.map(p => [p.name, p.size, p.pieces]), [["Box", [64, 44, 32], 1], ["Lid", [64, 44, 6], 1]]);
  assert.deepEqual(report.sizes.map(s => [s.name, s.value, s.min, s.max]), [["Inside width", 60, 20, 200]]);
  assert.deepEqual(report.measures.map(m => m.ok), [true]);
  assert.equal(report.pairs, 1);
  assert.deepEqual([report.steps.length, report.buy[0].count, report.guesses.length], [1, 4, 1]);
  assert.deepEqual([...report.files].sort(), ["Box.stl", "Lid.stl", "model.step", "print.3mf"]);
  const glb = await readFile(join(engine.root, "out", "model.glb"));
  assert.equal(glb.toString("latin1", 0, 4), "glTF");
  const scene = JSON.parse(glb.subarray(20, 20 + glb.readUInt32LE(12)));
  assert.deepEqual(scene.nodes.filter(n => n.mesh !== undefined).map(n => n.name), ["Box", "Lid"]);
  // The lid is exported the way it prints: turned over, standing on the bed.
  const stl = await readFile(join(engine.root, "out", "Lid.stl"));
  let low = Infinity, widest = 0;
  for (let i = 0; i < stl.readUInt32LE(80); i++) for (let c = 0; c < 3; c++) {
    const at = 84 + i * 50 + 12 + c * 12, z = stl.readFloatLE(at + 8);
    low = Math.min(low, z);
    if (z < 0.001) widest = Math.max(widest, Math.abs(stl.readFloatLE(at)));
  }
  assert.ok(Math.abs(low) < 1e-4);
  assert.ok(Math.abs(widest - 32) < 1e-3, "the wide top of the lid lies on the bed");
  // What other programs get: every export is opened again and measured there.
  assert.deepEqual(await reopened(join(engine.root, "out")), {step: {solids: 2, valid: true, size: [64, 44, 34]}, print: [{name: "Box", size: [64, 44, 32], closed: true, low: 0}, {name: "Lid", size: [64, 44, 6], closed: true, low: 0}]});
  assert.ok((await stat(join(engine.root, "out", "views.png"))).size > 10_000);
});

test("a changed size rebuilds the same script and stays inside its limits", real, async () => {
  assert.equal((await run(LID_BOX, {values: {"Inside width": 100}})).parts[0].size[0], 104);
  assert.equal((await run(LID_BOX, {values: {"Inside width": 9000}})).parts[0].size[0], 204);
});

test("colliding parts, wrong sizes, loose pieces and overhangs are found", real, async () => {
  const report = await run(`
a = Pos(0, 0, 5) * Box(20, 20, 10)
part("Base", a)
part("Peg", Pos(8, 0, 10) * Box(6, 6, 10))
part("Two bits", Pos(60, 0, 1) * Box(5, 5, 2) + Pos(80, 0, 1) * Box(5, 5, 2))
part("Table", Pos(150, 0, 5) * Box(4, 4, 10) + Pos(150, 0, 11) * Box(40, 40, 2))
measure("Base width", a.bounding_box().size.X, 25)
`, {full: true});
  assert.ok(report.problems.some(p => /Base and Peg run into each other/.test(p)), String(report.problems));
  assert.ok(report.problems.some(p => /Two bits is 2 separate pieces/.test(p)));
  assert.ok(report.problems.some(p => /Base width is 20.* wanted 25/.test(p)));
  assert.ok(report.warnings.some(w => /Table: .*may need support/.test(w)), String(report.warnings));
});

test("threads keep their full volume over many sizes", real, async () => {
  const sizes = [[12, 2, 4], [20, 3, 12], [24.6, 3, 13], [40, 4, 15], [60, 3, 10], [8, 1.5, 20], [30, 3.5, 11.3], [16, 2, 25]];
  const report = await run(sizes.map(([d, p, l], i) => `part("Rod ${i}", Pos(${i * 100}, 0, 0) * screw(${d}, ${p}, ${l}))`).join("\n"));
  sizes.forEach(([d, , l], i) => {
    const solid = Math.PI * d * d / 4 * l / 1000, part = report.parts[i];
    assert.equal(part.pieces, 1);
    assert.ok(part.volume > solid * 0.6 && part.volume < solid * 0.98, `${sizes[i]}: ${part.volume} of ${solid}`);
    assert.ok(Math.abs(part.size[2] - l) < 0.02);
  });
});

test("the thread and gear helpers make solids that fit each other", real, async () => {
  const report = await run(`
part("Bolt", Pos(0, 0, -3) * Cylinder(14, 6) + screw(20, 3, 12))
part("Cap", Pos(0, 0, 0.3) * (Cylinder(14, 13, align=(Align.CENTER, Align.CENTER, Align.MIN)) - screw(20, 3, 11, clearance=0.3)))
part("Wheel", Pos(100, 0, 0) * gear(20, 2, 6, bore=5))
part("Pinion", Pos(132, 0, 0) * Rot(0, 0, 180 + 180 / 12) * gear(12, 2, 6, bore=4))
`);
  assert.deepEqual(report.parts.map(p => p.pieces), [1, 1, 1, 1]);
  // The caps meets the bolt only above its thread length; gears mesh without touching.
  assert.ok(!report.problems.some(p => /Wheel and Pinion/.test(p)), String(report.problems));
  assert.ok(Math.abs(report.parts[2].size[0] - 44) < 0.2);
});

test("a mistake comes back with its line, and the engine keeps working", real, async () => {
  await refusal("x = 1\ny = Box(1, 2\n", /Line 2/);
  await refusal("a = Box(10, 10, 10)\nb = a.nothing_here\npart('a', a)", /Line 2: AttributeError/);
  await refusal("a = Box(10, 10, 10)", /made no part/);
  await refusal("part('a', Rectangle(3, 3))", /no solid/);
  assert.equal((await run("part('a', Box(3, 4, 5))")).parts[0].volume, 0.06);
});

test("a model script cannot reach files, the network, other programs or Python itself", real, async () => {
  const secret = join(engine.root, "secret.txt");
  await writeFile(secret, "invented secret");
  const path = JSON.stringify(forward(secret));
  await refusal("import os\npart('a', Box(1,1,1))", /only build123d and math/);
  await refusal("from os import path", /only build123d and math/);
  await refusal("def f():\n    import socket", /imports inside/);
  await refusal(`print(open(${path}).read())`, /NameError/);
  for (const name of ["eval", "exec", "compile", "getattr", "setattr", "vars", "globals", "type", "input", "breakpoint"]) await refusal(`${name}("1")`, /NameError/);
  await refusal("__import__('os')", /not available/);
  await refusal("a = Box(1,1,1).__class__", /not available/);
  await refusal("a = (x for x in [1]).gi_frame", /not available/);
  await refusal("a = Box(1,1,1).wrapped", /not available/);
  await refusal("match 1:\n    case object(real=r):\n        pass", /not available/);
  await refusal("class A:\n    pass", /not available/);
  await refusal(`import_stl(${path})`, /not available/);
  await refusal(`export_stl(Box(1,1,1), ${path})`, /not available/);
  await refusal(`Text("a", 5, font_path=${path})`, /TypeError/);
  // Text itself works, with the fonts HUB keeps for it; an unknown name gets Arial.
  assert.equal((await run("part('a', Box(30, 12, 2) + Pos(0, 0, 1) * extrude(Text('Ab', 8, font='//host/x'), 1))")).parts[0].pieces, 1);
  await refusal(`Compound.make_text("a", 5, font_path=${path})`, /not available/);
  await refusal("math.sys", /AttributeError/);
  assert.equal(await readFile(secret, "utf8"), "invented secret");
});

test("a script that never ends or eats memory is stopped, and the next build works", real, async () => {
  const strict = new BuildEngine(join(engine.root, "strict"), {startMs: 400_000, quickMs: 6000, memoryMb: 1500});
  try {
    await assert.rejects(strict.run({code: "while True:\n    pass"}, engine.root), error => error instanceof BuildScriptError && /longer than 6 seconds/.test(error.message));
    await assert.rejects(strict.run({code: "a = 'x' * (3 * 1000 * 1000 * 1000)"}, engine.root), error => error instanceof BuildScriptError && /memory/.test(error.message));
  } finally { await strict.dispose(); }
});

test("stopping a chat stops its build", real, async () => {
  const stop = new AbortController();
  const work = engine.value.run({code: "while True:\n    pass"}, engine.root, stop.signal);
  setTimeout(() => stop.abort(), 1500);
  await assert.rejects(work, /Stopped/);
});

// The Python rules above could have a hole. This runs native Windows calls in a
// process that gave up its rights the same way, with no Python rules at all.
test("Windows itself keeps the model process out of the user's folders", {...real, skip: real.skip || process.platform !== "win32" && "Windows only"}, async t => {
  const secret = join(homedir(), `hub-builds-probe-${process.pid}.txt`), work = join(engine.root, "probe"), script = join(engine.root, "probe.py");
  await writeFile(secret, "invented secret");
  await mkdir(work, {recursive: true});
  await new Promise((resolve, reject) => spawn("icacls.exe", [work, "/grant", "*S-1-5-12:(OI)(CI)M", "/setintegritylevel", "(OI)(CI)L"], {windowsHide: true, stdio: "ignore"}).on("close", c => c ? reject(Error("icacls")) : resolve()));
  let connections = 0;
  const server = createServer(socket => { connections++; socket.destroy(); });
  await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
  const until = BUILD_WORKER.indexOf("READABLE = tuple(");
  assert.ok(until > 0);
  await writeFile(script, BUILD_WORKER.slice(0, until) + `
import ctypes, socket, subprocess, _socket
from ctypes import wintypes
k = ctypes.WinDLL("kernel32", use_last_error=True)
k.CreateFileW.argtypes = [wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD, ctypes.c_void_p, wintypes.DWORD, wintypes.DWORD, wintypes.HANDLE]
k.CreateFileW.restype = wintypes.HANDLE
def opens(path, access, how):
    h = k.CreateFileW(path, access, 7, None, how, 0, None)
    ok = h not in (None, wintypes.HANDLE(-1).value)
    if ok: k.CloseHandle(h)
    return ok
secret, port = sys.argv[3], int(sys.argv[4])
before = opens(secret, 0x80000000, 3)
give_up_rights()
def tries(action):
    try:
        action(); return True
    except Exception as error:
        return False
def connect():
    s = _socket.socket(_socket.AF_INET, _socket.SOCK_STREAM); s.settimeout(5); s.connect(("127.0.0.1", port))
print(json.dumps({"before": before, "read": opens(secret, 0x80000000, 3), "write": opens(secret, 0x40000000, 3), "home": opens(os.path.dirname(secret) + "\\\\hub-new.txt", 0x40000000, 1),
  "own": opens(os.path.join(OUT, "own.txt"), 0x40000000, 1), "program": tries(lambda: subprocess.run(["cmd.exe", "/c", "exit"], check=True)), "network": tries(connect)}), file=wire, flush=True)
`);
  try {
    const output = await new Promise((resolve, reject) => {
      const child = spawn(enginePython(), ["-I", script, work, "1500", secret, String(server.address().port)], {windowsHide: true, env: {...process.env, TEMP: work}});
      let out = "", err = "";
      child.stdout.on("data", d => { out += d; }); child.stderr.on("data", d => { err += d; });
      child.on("close", () => out.trim() ? resolve(out) : reject(Error(err.slice(-800))));
    });
    const got = JSON.parse(output.trim().split(/\r?\n/).at(-1));
    t.diagnostic(JSON.stringify(got));
    assert.equal(got.before, true, "the probe can read before it gives up its rights");
    assert.deepEqual({read: got.read, write: got.write, home: got.home, program: got.program}, {read: false, write: false, home: false, program: false});
    assert.equal(got.own, true, "its own folder stays open");
    assert.deepEqual([got.network, connections], [false, 0], "Windows' network libraries do not load in it");
  } finally { server.close(); await rm(secret, {force: true}); await rm(join(homedir(), "hub-new.txt"), {force: true}); }
});
