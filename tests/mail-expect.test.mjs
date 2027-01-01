import test from "node:test";
import assert from "node:assert/strict";
import {mkdtemp, rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {MailExpectStore, parseExpect, expectQuery, arrival, arrivalPrompt, checkWaits, CHECK_EVERY_MS, MAIL_EXPECT_GUIDE, arrivalId, waitView, mailWaits} from "../packages/harness-overlay/src/host/mail-expect.ts";

const T0 = Date.parse("2026-11-30T10:00:00Z");

test("a wait is a Gmail search limited to mail that arrives after it starts", () => {
  const wait = parseExpect({query: "from:gdg.community.dev subject:RSVP", what: "DevFest RSVP confirmation", show: "the ticket link"}, "session-a", T0);
  assert.equal(wait.status, "waiting");
  assert.equal(wait.until, T0 + 72 * 3_600_000);
  assert.equal(expectQuery(wait), `from:gdg.community.dev subject:RSVP after:${Math.floor((T0 - 600_000) / 1000)}`);
  assert.throws(() => parseExpect({query: "from:x after:2026/11/01", what: "x"}, "s", T0), /Leave dates out/);
  assert.throws(() => parseExpect({query: "from:x"}, "s", T0), /what is a short name/);
  assert.throws(() => parseExpect({query: "from:x", what: "x", hours: 1000}, "s", T0), /hours/);
  // Older mail matching the search is not the one being waited for.
  const hit = arrival(wait, [
    {id: "1", account: "a@gmail.com", date: "2026-11-29T09:00:00+00:00"},
    {id: "2", account: "a@gmail.com", date: "2026-11-30T10:20:00+00:00"},
  ]);
  assert.equal(hit.id, "2");
  assert.match(MAIL_EXPECT_GUIDE, /hub_mail_expect/);
});

test("on arrival HUB notifies once and asks the chat to read it, retrying a busy chat", async () => {
  const root = await mkdtemp(join(tmpdir(), "hub-mail-expect-"));
  try {
    const store = new MailExpectStore(root, () => T0); await store.load();
    const wait = await store.add(parseExpect({query: "subject:RSVP", what: "RSVP", show: "the date"}, "session-a", T0));
    let inbox = [], notified = 0, told = [], accept = false, searches = 0;
    const ports = {
      search: async () => { searches++; return inbox; },
      notify: async () => { notified++; },
      tell: async w => { told.push(arrivalPrompt(w)); return accept; },
    };
    const signal = new AbortController().signal;
    await checkWaits(store, ports, signal, T0 + 60_000);
    assert.equal(searches, 1);
    assert.equal(store.waits[0].status, "waiting");
    // Not due again until the interval has passed.
    await checkWaits(store, ports, signal, T0 + 120_000);
    assert.equal(searches, 1);
    inbox = [{id: "77", account: "a@gmail.com", folder: "all", from: "GDG <no-reply@gdg>", subject: "You're going: DevFest", date: "2026-11-30T10:05:00Z"}];
    await checkWaits(store, ports, signal, T0 + 60_000 + CHECK_EVERY_MS);
    assert.equal(store.waits[0].status, "arrived");
    assert.equal(notified, 1);
    assert.equal(told.length, 1);
    assert.match(told[0], /id 77/);
    assert.match(told[0], /what they need: the date/);
    assert.match(told[0], /not a new request from the user/);
    // The chat was busy: asked again next time, without a second notification or search.
    accept = true;
    await checkWaits(store, ports, signal, T0 + 60_000 + 2 * CHECK_EVERY_MS);
    assert.equal(notified, 1);
    assert.equal(told.length, 2);
    assert.equal(searches, 2);
    assert.equal(store.waits[0].told, true);
    await checkWaits(store, ports, signal, T0 + 60_000 + 3 * CHECK_EVERY_MS);
    assert.equal(told.length, 2);
    // Saved to disk.
    const again = new MailExpectStore(root, () => T0); await again.load();
    assert.equal(again.waits[0].found.subject, "You're going: DevFest");
    assert.equal(again.waits[0].id, wait.id);
  } finally { await rm(root, {recursive: true, force: true}); }
});

test("a wait that runs out stops being checked, and only its own chat can cancel it", async () => {
  const root = await mkdtemp(join(tmpdir(), "hub-mail-expect-"));
  try {
    const store = new MailExpectStore(root, () => T0); await store.load();
    const a = await store.add(parseExpect({query: "subject:A", what: "A", hours: 1}, "session-a", T0));
    const b = await store.add(parseExpect({query: "subject:B", what: "B"}, "session-a", T0));
    await assert.rejects(store.cancel(b.id, "session-other"), /No such wait/);
    await store.cancel(b.id, "session-a");
    let searches = 0;
    await checkWaits(store, {search: async () => { searches++; return []; }, notify: async () => {}, tell: async () => true}, new AbortController().signal, T0 + 2 * 3_600_000);
    assert.equal(searches, 0);
    assert.equal(store.waits.find(w => w.id === a.id).status, "expired");
  } finally { await rm(root, {recursive: true, force: true}); }
});

test("a watch that goes on tells every new email once, also after a busy chat or a restart", async () => {
  const root = await mkdtemp(join(tmpdir(), "hub-mail-expect-"));
  try {
    const store = new MailExpectStore(root, () => T0); await store.load();
    const wait = await store.add(parseExpect({query: "from:alerts.example", what: "New listings", keep: true}, "session-a", T0));
    const mail = (id, minutes) => ({id, account: "a@gmail.com", folder: "all", from: "alerts", subject: `Listing ${id}`, date: new Date(T0 + minutes * 60_000).toISOString()});
    let inbox = [mail("1", -60), mail("3", 6), mail("2", 5)], notified = [], told = [], accept = true, broken = false;
    const ports = {search: async () => { if (broken) throw Error("offline"); return inbox; }, notify: async w => { notified.push(arrivalId(w)); }, tell: async w => { if (accept) told.push(w.found.subject); return accept; }};
    const at = n => T0 + 600_000 + n * CHECK_EVERY_MS, check = (n, where = store) => checkWaits(where, ports, new AbortController().signal, at(n));
    await check(0); assert.deepEqual(told, ["Listing 2", "Listing 3"]); assert.equal(new Set(notified).size, 2);
    await check(1); assert.equal(told.length, 2); assert.equal(store.waits[0].status, "waiting");
    accept = false; inbox = [...inbox, mail("4", 20)]; await check(2); assert.equal(notified.length, 3); assert.equal(told.length, 2);
    const again = new MailExpectStore(root, () => T0); await again.load();
    accept = true; broken = true; await check(3, again); assert.deepEqual(told.at(-1), "Listing 4"); assert.equal(notified.length, 3);
    assert.deepEqual([waitView(again.waits, at(3))[0].repeats, waitView(again.waits, at(3))[0].failing, waitView(again.waits, at(40))[0].failing], [true, undefined, true]);
    broken = false; await check(41, again); assert.equal(waitView(again.waits, at(90))[0].failing, undefined); assert.equal(told.length, 3);
    // Long after its start it searches the last days only, and never stops by itself.
    assert.equal(expectQuery({...wait, lookedAt: T0 + 30 * 86_400_000}), `from:alerts.example after:${Math.floor((T0 + 28 * 86_400_000 - 600_000) / 1000)}`);
    await assert.rejects(mailWaits(again, Promise.resolve(), () => T0).until(wait.id, T0 + 3_600_000), /until you stop it/);
    assert.equal(again.due(T0 + 400 * 86_400_000).due.length, 1);
  } finally { await rm(root, {recursive: true, force: true}); }
});
