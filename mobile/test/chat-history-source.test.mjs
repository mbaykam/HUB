import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';

const view = await readFile(new URL('../ios/App/App/HubLiveChatView.swift', import.meta.url), 'utf8');
const api = await readFile(new URL('../native/Sources/HubNative/HubConversationAPI.swift', import.meta.url), 'utf8');

// Windows checks the integration contract; HubChatHistoryTests executes the Swift
// state transitions on the native toolchain. These are not device-layout tests.
test('scrolling to the history boundary requests pages, with a manual accessible retry', () => {
  assert.match(view, /onPreferenceChange\(EarlierChatOffset\.self\)/);
  assert.match(view, /if appeared \{ requestEarlierMessages\(\) \}/);
  assert.match(view, /accessibilityIdentifier\("hub\.chat\.history\.earlier"\)/);
  assert.match(view, /Earlier messages could not be loaded\. Retry above\./);
  assert.match(view, /for _ in 0\.\.<8/);
  assert.match(view, /if !history\.restoring && !historyTopVisible \{ return \}/);
  assert.match(view, /\.id\(message\.id\)/);
});

test('follow and page results share the cursor-scoped history owner', () => {
  assert.match(view, /@State private var history = HubChatHistoryWindow\(\)/);
  assert.match(view, /history\.follow\(value\)/);
  assert.match(view, /through: request\.cursor, before: request\.before/);
  assert.match(view, /guard history\.receive\(page, for: request\) else \{ return \}/);
  assert.match(view, /history\.cancel\(request\)/);
  assert.doesNotMatch(view, /olderMessages|olderPage|olderActivity|olderUsage/);
  assert.match(api, /guard loading == request, cursor == request\.cursor, firstSequence == request\.before/);
  assert.match(api, /generation \+= 1\s+let request = Request/);
  assert.match(api, /\$0 >= 0 && \$0 < request\.before/);
  assert.match(api, /restoreBefore = min\(restoreBefore \?\? firstSequence, firstSequence\)/);
});
