import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';

// Windows checks the source contract; layout itself is verified on the simulator and device.
const view = await readFile(new URL('../ios/App/App/HubLiveChatView.swift', import.meta.url), 'utf8');

test('the message field spans the composer, with its controls on a row below', () => {
  const composer = view.slice(view.indexOf('private var composer: some View'), view.indexOf('private func settleAtLatest'));
  const field = composer.indexOf('HubComposerField(text: $draft');
  const controls = composer.indexOf('// Keep controls below the field');
  assert.ok(field > 0 && controls > field, 'field first, controls after it');
  assert.match(composer, /VStack\(alignment: \.leading, spacing: 2\) \{\s*HubComposerField/);
  assert.match(composer, /\.frame\(maxWidth: \.infinity, alignment: \.leading\)/);
  for (const id of ['hub.chat.more', 'hub.chat.dictate', 'hub.chat.voice', 'hub.chat.send', 'hub.chat.stop']) assert.ok(composer.includes(`"${id}"`), id);
});

test('several photos or videos can be picked at once and are added in order', () => {
  assert.match(view, /configuration\.selectionLimit = 8/);
  assert.match(view, /configuration\.selection = \.ordered/);
  assert.match(view, /case \.success\(let items\): Task \{ await stagePicked\(items\) \}/);
  assert.match(view, /for item in items\.prefix\(room\)/);
  assert.match(view, /A message holds up to 8 files/);
});
