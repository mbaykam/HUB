import assert from "node:assert/strict";
import {mkdtemp, rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import test from "node:test";
import {KnowledgeAssets, UnreadableFile, attachedFileText} from "../packages/harness-overlay/src/host/knowledge-assets.ts";
import {pictureDescriber} from "../packages/harness-overlay/src/host/picture-descriptions.ts";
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

test("a file that can never be read says why, once, and older text stays usable", async t => {
  const assets = await fixture(t);
  let runs = 0;
  assets.runReader = async () => { runs++; throw new UnreadableFile("This PDF is protected with a password."); };
  const pdf = await assets.save(Buffer.from("%PDF-1.4 locked"), "Locked.pdf");
  assert.match(await attachedFileText(assets, pdf), /could not be read: This PDF is protected with a password\. Tell the user/);
  assert.equal((await assets.fullText(pdf)).reason, "This PDF is protected with a password.");
  assert.equal(runs, 1);
  assert.match((await assets.fullText(await assets.save(Buffer.from([1, 0, 2]), "Letter.doc"))).reason, /old Office format/);
});

test("text saved by older Windows programs keeps its Turkish letters", async t => {
  const assets = await fixture(t);
  const old = await assets.save(Buffer.from([0xdd, 0xf0, 0x6e, 0x65, 0x20, 0xfe, 0x65, 0x6b, 0x65, 0x72]), "not.txt");
  assert.equal((await assets.fullText(old)).text, "\u0130\u011fne \u015feker");
});

test("a photo without printed text is found by what it shows, and looked at once", async t => {
  const assets = await fixture(t);
  let looks = 0;
  assets.imageText = async () => "";
  const photo = await assets.save(Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aUkcAAAAASUVORK5CYII=", "base64"), "IMG_0001.png");
  assert.equal(await assets.readWaiting(AbortSignal.timeout(5000), 1), 1);
  assert.equal((await search(assets, "red bicycle")).length, 0);
  assets.describe = async () => { looks++; return "A red bicycle leaning on a garden wall."; };
  assert.equal(await assets.readWaiting(AbortSignal.timeout(5000), 1), 1, "a photo saved earlier is looked at later");
  assert.equal((await search(assets, "red bicycle"))[0].id, "file:" + photo.id);
  assert.equal(await assets.readWaiting(AbortSignal.timeout(5000), 1), 0);
  assert.equal(looks, 1);
});

test("files after the first 500 are listed and found", async t => {
  const assets = await fixture(t);
  for (let n = 0; n < 510; n++) await assets.save(Buffer.from(`note number ${n}`), `n${n}.md`);
  const last = await assets.save(Buffer.from("the telescope tripod is in the attic"), "last.md");
  await assets.fullText(last);
  assert.equal((await assets.list()).length, 511);
  assert.equal((await search(assets, "telescope tripod"))[0].id, "file:" + last.id);
});
test("only a model that can see is asked about a picture, and never while its limit is reached", async t => {
  const assets = await fixture(t), asked = [];
  const photo = await assets.save(Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aUkcAAAAASUVORK5CYII=", "base64"), "a.png");
  let modalities = ["text"], limit;
  const describe = pictureDescriber(assets, {
    route: () => ({provider: "sample", model: "eyes"}), blocked: async () => limit,
    attachments: {saveImages: async items => items.map(() => ({attachmentId: "a".repeat(64), mediaType: "image/png", width: 1, height: 1, bytes: 1}))},
    llm: {resolveModelInfo: async () => ({inputModalities: modalities}), async *stream(request) {
      asked.push(request);
      yield {type: "block-start", index: 0, blockType: "text"};
      yield {type: "text-delta", index: 0, text: "A blue kayak on a lake."};
      yield {type: "block-end", index: 0, block: {type: "text", text: "A blue kayak on a lake."}};
      yield {type: "finish", reason: {kind: "stop"}};
    }},
  });
  assert.equal(await describe(photo, AbortSignal.timeout(1000)), undefined);
  modalities = ["text", "image"]; limit = "Limit reached";
  assert.equal(await describe(photo, AbortSignal.timeout(1000)), undefined);
  assert.equal(asked.length, 0);
  limit = undefined;
  assert.equal(await describe(photo, AbortSignal.timeout(1000)), "A blue kayak on a lake.");
  assert.equal(asked[0].messages[0].content[1].type, "image");
});