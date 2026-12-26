import test from 'node:test';
import assert from 'node:assert/strict';
import {appSource,between} from './app-source.mjs';

// Windows checks the source contract; layout itself is verified on the simulator and device.
const view = await appSource();

test('the message bar is one row: plus, words, microphone, sharing and one round button', () => {
  const composer = between(view, 'var composer: some View', 'func settleAtLatest');
  const row = between(composer, 'var messageBar: some View', 'private var shareMenu');
  const order = ['HStack(alignment: .bottom', 'addButton', 'HubComposerField(text: $draft', 'HubDictationButton', 'shareMenu', 'stopButton', 'sendButton'].map(part => row.indexOf(part));
  assert.ok(order.every((at, index) => at >= 0 && (index === 0 || at > order[index - 1])), `order ${order}`);
  assert.match(row, /\.frame\(maxWidth: \.infinity, alignment: \.leading\)/);
  // Send only shows when there is something to send; a call otherwise.
  assert.match(row, /if hasDraft \{ sendButton \} else if !working && !dictation\.isActive \{ callButton \}/);
  assert.ok(composer.includes('addButton'), 'the plus');
  assert.ok(between(view, 'var addButton: some View', 'private func run(_ choice').includes('"hub.chat.more"'));
  for (const id of ['hub.chat.dictate', 'hub.chat.voice', 'hub.chat.send', 'hub.chat.stop']) assert.ok(composer.includes(`"${id}"`), id);
});

test('several photos or videos can be picked at once and are added in order', () => {
  assert.match(view, /configuration\.selectionLimit = 8/);
  assert.match(view, /configuration\.selection = \.ordered/);
  assert.match(view, /case \.success\(let items\): Task \{ await stagePicked\(items\) \}/);
  assert.match(view, /for item in items\.prefix\(room\)/);
  assert.match(view, /A message holds up to 8 files/);
});
