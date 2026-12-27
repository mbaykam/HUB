import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp, rm, writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {installInstructionFiles, modeTextUse} from '../packages/harness-overlay/src/host/instruction-files.ts';

const character = (id, name, instructions = '') => ({id, name, instructions, route: {provider: 'claude-code', model: 'haiku'}});
const state = {revision: 1, mainId: 'main', voiceId: 'voice', unrestrictedId: 'open',
  characters: [character('main', 'Ada'), character('voice', 'Ada (voice)', 'Speak calmly.'), character('open', 'X9', 'Be direct.')]};

async function page(state, agents) {
  const home = await mkdtemp(join(tmpdir(), 'hub-instruction-page-'));
  let route;
  const ctx = {on: () => () => {}, systemPrompt: {section: () => () => {}}, connection: {requestRejection: () => undefined},
    webServer: {register: value => {route = value; return () => {};}}};
  if (agents !== undefined) await writeFile(join(home, 'AGENTS.md'), agents);
  const dispose = installInstructionFiles(ctx, {ready: Promise.resolve(), store: {root: join(home, 'hub-characters'), snapshot: () => state}});
  try {
    let status, body;
    await route.handler({method: 'GET', url: '/api/hub/instructions', headers: {'x-hub-instructions': '1'}},
      {writeHead: code => {status = code;}, end: text => {body = JSON.parse(text);}});
    assert.equal(status, 200, body?.detail);
    return body;
  } finally {dispose(); await rm(home, {recursive: true, force: true});}
}

test('the page calls modes by their title and says when each text is sent', async () => {
  const body = await page(state);
  assert.deepEqual(body.characters.map(c => [c.instructions.name, c.instructions.scope]), [
    ['Smart', 'Sent in every mode, also in calls.'],
    ['Fast', 'Sent only in calls.'],
    ['Unrestricted', 'Sent only in chats you switch to this mode.'],
  ]);
  // Saving still finds the text by its fixed id.
  assert.deepEqual(body.characters.map(c => c.instructions.id), ['character:main', 'character:voice', 'character:open']);
  assert.ok([...body.shared, ...body.characters.map(c => c.instructions)].every(file => file.scope && !/character|delegated/i.test(file.scope)));
});

test('a mode the user made and uses for calls is sent in its chats too', () => {
  const made = {...state, modes: [{id: 'main', title: 'Smart', made: false, unrestricted: false}, {id: 'voice', title: 'Study', made: true, unrestricted: false}]};
  assert.equal(modeTextUse(made, 'voice'), 'Sent only in this mode.');
});

test('AGENTS.md says when it holds nothing', async () => {
  const scope = async text => (await page(state, text)).shared.find(file => file.id === 'native-agents').scope;
  const [none, title, rules] = await Promise.all([scope(undefined), scope('# Title\n'), scope('# Title\n\nUse tabs.\n')]);
  assert.match(none, /Empty now/);
  assert.match(title, /Empty now/);
  assert.doesNotMatch(rules, /Empty now/);
});
