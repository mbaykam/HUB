import test from "node:test";
import assert from "node:assert/strict";
import {mkdtemp, readFile, rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {Readable} from "node:stream";
import {parsePhoneNotes, installPhoneDiagnostics, PHONE_DIAGNOSTICS_PATH} from "../packages/harness-overlay/src/host/phone-diagnostics.ts";

test("phone step notes are short, named and sanitised", () => {
  const now = 1_800_000_000_000;
  const [note] = parsePhoneNotes({notes: [{area: "screen", step: "picker-failed", detail: "line1\nline2 " + "x".repeat(400), at: now - 1000, build: "38"}]}, now);
  assert.equal(note.step, "picker-failed");
  assert.equal(note.at, now - 1000);
  assert.ok(!note.detail.includes("\n") && note.detail.length <= 300);
  assert.equal(parsePhoneNotes({notes: [{area: "voice", step: "quiet-start", at: 1}]}, now)[0].at, now, "an implausible clock is replaced");
  for (const bad of [{}, {notes: []}, {notes: [{area: "mail", step: "x1"}]}, {notes: [{area: "voice", step: "Has Spaces"}]}])
    assert.throws(() => parsePhoneNotes(bad, now));
});

test("the route accepts authenticated notes and appends them to the log", async () => {
  const dir = await mkdtemp(join(tmpdir(), "hub-diag-")), file = join(dir, "diagnostics.jsonl"), routes = new Map();
  const off = installPhoneDiagnostics({connection: {requestRejection: () => undefined}, webServer: {register(r) {routes.set(r.path, r); return () => routes.delete(r.path);}}}, file);
  try {
    const post = async (headers, body) => {
      const req = Readable.from([JSON.stringify(body)]); req.method = "POST"; req.headers = headers;
      let status; await routes.get(PHONE_DIAGNOSTICS_PATH).handler(req, {writeHead(code) {status = code;}, end() {}}); return status;
    };
    assert.equal(await post({}, {notes: [{area: "voice", step: "quiet-start"}]}), 403);
    assert.equal(await post({"x-hub-diagnostics": "1"}, {notes: [{area: "voice", step: "quiet-start"}, {area: "screen", step: "picker-shown"}]}), 200);
    const lines = (await readFile(file, "utf8")).trim().split("\n").map(line => JSON.parse(line));
    assert.deepEqual(lines.map(note => note.step), ["quiet-start", "picker-shown"]);
  } finally { off(); await rm(dir, {recursive: true, force: true}); }
});
