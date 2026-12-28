import assert from "node:assert/strict";
import {mkdtemp, rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import test from "node:test";
import {KnowledgeAssets, attachedFileText} from "../packages/harness-overlay/src/host/knowledge-assets.ts";
import {terms} from "../packages/harness-overlay/src/host/knowledge-retrieval.ts";
import {knowledgeTextForms} from "../packages/harness-overlay/src/host/knowledge-recall.ts";

async function fixture(t) {
  const root = await mkdtemp(join(tmpdir(), "hub-file-text-"));
  t.after(() => rm(root, {recursive: true, force: true}));
  return new KnowledgeAssets(join(root, "vault"), join(root, "state"));
}
const search = (assets, query) => assets.searchFiles(terms(query), knowledgeTextForms);

test("the whole file can be read and searched, not only its beginning", async t => {
  const assets = await fixture(t);
  const text = "Introduction. ".repeat(3000) + "The boiler warranty ends on 4 March 2028. " + "Appendix. ".repeat(500);
  const asset = await assets.save(Buffer.from(text), "House manual.txt");
  assert.equal((await search(assets, "boiler warranty")).length, 0, "nothing is claimed before the file was read");
  const attached = await attachedFileText(assets, asset);
  assert.match(attached, new RegExp(`first 18000 of ${text.trim().length} characters`));
  assert.match(attached, new RegExp(`file:${asset.id}`));
  const [hit] = await search(assets, "When does the boiler warranty end?");
  assert.equal(hit.id, "file:" + asset.id);
  assert.match(hit.excerpt, /4 March 2028/);
  assert.equal((await assets.fullText(asset)).text.slice(hit.offset, hit.offset + 700), hit.excerpt);
  assert.equal((await search(assets, "submarine periscope")).length, 0);
  // A later start uses what was kept on disk.
  const cold = new KnowledgeAssets(assets.vault, assets.root);
  assert.match((await search(cold, "boiler warranty"))[0].excerpt, /4 March 2028/);
});

test("Turkish words are found whatever their case", async t => {
  const assets = await fixture(t);
  await assets.fullText(await assets.save(Buffer.from("KİRA SÖZLEŞMESİ\nDepozito iki kira bedelidir."), "belge.txt"));
  assert.equal((await search(assets, "kira sözleşmesi")).length, 1);
});

test("a recording is turned into text once, in the background, and never guessed at", async t => {
  const assets = await fixture(t);
  let runs = 0, finish;
  assets.runReader = async (_asset, mode) => { runs++; assert.equal(mode, "--speech"); return new Promise(done => { finish = done; }); };
  const memo = await assets.save(Buffer.from("not really audio"), "Voice memo.m4a");
  assert.match(await attachedFileText(assets, memo, 20), /being turned into text.*Do not claim to know its contents/s);
  assert.equal((await assets.fullText(memo, 20)).state, "reading");
  finish("[0:00] Buy paint for the shelf.\r\n");
  assert.deepEqual(await assets.fullText(memo, 1000), {text: "[0:00] Buy paint for the shelf.", state: "ready"});
  assert.equal(runs, 1);
  assert.match(await attachedFileText(assets, memo), /Transcript made on this PC/);
  assert.equal((await search(assets, "shelf paint"))[0].name, memo.name);
});

test("a failed read is said, not kept, and can be tried again", async t => {
  const assets = await fixture(t);
  let result;
  assets.runReader = async () => result;
  const pdf = await assets.save(Buffer.from("%PDF-1.4 broken"), "Scan.pdf");
  assert.match(await attachedFileText(assets, pdf), /could not be read/);
  result = "";
  assert.match(await attachedFileText(assets, pdf), /No text was found/);
  const other = await assets.save(Buffer.from([1, 2, 0, 3]), "Original.bin");
  assert.match(await attachedFileText(assets, other), /no local text preview/);
});

test("files saved earlier are read quietly, one by one, and only once", async t => {
  const assets = await fixture(t);
  await assets.save(Buffer.from("first note about bees"), "a.md");
  await assets.save(Buffer.from("second note about tides"), "b.md");
  await assets.save(Buffer.from([0, 1]), "c.bin");
  assert.equal(await assets.readWaiting(AbortSignal.timeout(5000), 1), 2);
  assert.equal(await assets.readWaiting(AbortSignal.timeout(5000), 1), 0);
  assert.equal((await search(assets, "tides"))[0].name, "b.md");
  const stopped = new AbortController(); stopped.abort();
  await assets.save(Buffer.from("third"), "d.md");
  assert.equal(await assets.readWaiting(stopped.signal, 1), 0);
});
