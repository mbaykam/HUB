import test from "node:test";
import assert from "node:assert/strict";
import { mkdtemp, rm, access } from "node:fs/promises";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { KnowledgeStore } from "../packages/harness-overlay/src/host/knowledge-store.ts";

const source=(id)=>({id,channel:"pwa",completedAt:Date.now(),content:"User requested."});

test("a deleted Knowledge note leaves the vault and Knowledge Undo restores it",async t=>{
  const root=await mkdtemp(join(tmpdir(),"hub-delete-"));t.after(()=>rm(root,{recursive:true,force:true}));
  const store=new KnowledgeStore(join(root,"vault"),join(root,"private"));await store.initialize();
  const id="11111111-2222-4333-8444-555555555555";
  await store.apply({decision:"update-knowledge",reason:"fixture",changes:[{id,title:"Garden plan",body:"Plant the saplings in spring.",expectedHash:null,links:[]}]},source("requested-note-1"));
  const before=(await store.scan()).find(n=>n.id===id);assert.ok(before);
  await assert.rejects(store.deleteNote(id,"stale-hash",source("d0")),/changed or missing/);
  const result=await store.deleteNote(id,before.hash,source("requested-note-delete-1"));
  assert.equal(result.deleted,true);assert.equal(result.undoable,true);
  assert.equal((await store.scan()).some(n=>n.id===id),false);
  await assert.rejects(access(join(root,"vault",before.path)));
  await store.undo(result.revision);
  const restored=(await store.scan()).find(n=>n.id===id);
  assert.ok(restored);assert.equal(restored.body.trim(),"Plant the saplings in spring.");
});
