/**
 * Scores what HUB recalls by itself for the invented question set in
 * tests/fixtures/knowledge-recall-set.mjs, and how long it takes.
 *
 *   node --experimental-transform-types --no-warnings \
 *     --import ./scripts/register-path-aliases.mts scripts/memory/recall-score.mts [options]
 *
 *   --notes N --chats N   size of the vault around the 42 facts (180 and 110)
 *   --python PATH --models PATH   also use the local meaning model
 *   --misses              list the questions that were missed or got noise
 *
 * Works in a new temporary folder and removes it. No network, no HUB data.
 */
import {mkdtemp, rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {buildRecallVault, scoreRecall} from "../../tests/fixtures/knowledge-recall-vault.mjs";
import {KnowledgeEmbeddings} from "../../packages/harness-overlay/src/host/knowledge-embeddings.ts";

const arg = (name: string) => { const i = process.argv.indexOf("--" + name); return i < 0 ? undefined : process.argv[i + 1]; };
const root = await mkdtemp(join(tmpdir(), "hub-recall-score-"));
let embeddings: KnowledgeEmbeddings | undefined;
try {
  const store = await buildRecallVault(root, {notes: Number(arg("notes") ?? 180), chats: Number(arg("chats") ?? 110)});
  const python = arg("python");
  if (python) {
    embeddings = new KnowledgeEmbeddings(python, join(root, "runtime"), arg("models"));
    await embeddings.start();
    store.rank = (query, notes, limit) => embeddings!.rank(query, notes, limit);
    // The first search indexes every note; the app does that in the background.
    const notes = (await store.scan()).filter(n => n.body.trim());
    for (;;) {
      const coverage = await embeddings.layout(notes).then(l => l.coverage).catch(() => undefined);
      if (coverage && coverage.indexed >= notes.length) break;
      await new Promise(again => setTimeout(again, 1000));
    }
  }
  const {misses, noisy, ...score} = await scoreRecall(store);
  console.log(JSON.stringify({meaningModel: !!python, ...score}, null, 1));
  if (process.argv.includes("--misses")) console.log(JSON.stringify({misses, noisy}, null, 1));
} finally {
  embeddings?.dispose();
  await new Promise(done => setTimeout(done, 300));
  await rm(root, {recursive: true, force: true}).catch(() => {});
}
