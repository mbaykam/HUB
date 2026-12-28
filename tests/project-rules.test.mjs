import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp, mkdir, rm, writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {basename, join} from 'node:path';
import {touchedPaths, projectRules, rulesNote, installProjectRules, PROJECT_RULES_PLUGIN} from '../packages/harness-overlay/src/host/project-rules.ts';
import {trailingRules, conversationPrompt} from '../packages/harness-overlay/src/host/claude-code-provider.ts';

const windows = process.platform === 'win32';
async function folder(run) {
  const root = await mkdtemp(join(tmpdir(), 'hub-project-rules-'));
  try { return await run(root); }
  finally { assert.ok(basename(root).startsWith('hub-project-rules-')); await rm(root, {recursive: true, force: true}); }
}
async function project(root) {
  const top = join(root, 'shop'), app = join(top, 'packages', 'app');
  await mkdir(join(top, '.git'), {recursive: true}); await mkdir(app, {recursive: true});
  await writeFile(join(top, 'AGENTS.md'), 'Use tabs.\r\nRun the tests.\r\n');
  await writeFile(join(top, 'CLAUDE.md'), 'Use tabs.\nRun the tests.\n');
  await writeFile(join(app, 'CLAUDE.md'), 'The app uses Swift.');
  await writeFile(join(app, 'main.swift'), 'let a = 1');
  return {top, app};
}
// The test folder lies inside AppData, which HUB skips on a real PC.
const options = root => ({home: join(root, 'home'), ignored: new Set(['node_modules'])});

test('rules are read from the top of the project down to the file, equal files once', () => folder(async root => {
  const {top, app} = await project(root);
  const rules = await projectRules(join(app, 'main.swift'), options(root));
  assert.deepEqual(rules.map(r => r.path), [join(top, 'AGENTS.md'), join(app, 'CLAUDE.md')]);
  assert.equal(rules[0].content, 'Use tabs.\nRun the tests.');
  assert.equal((await projectRules(join(top, 'new', 'file.ts'), options(root))).length, 1, 'a file that does not exist yet');
}));

test('no rules come from other people\'s packages, the home folder or network paths', () => folder(async root => {
  const {top} = await project(root);
  await mkdir(join(top, 'node_modules', 'x'), {recursive: true}); await writeFile(join(top, 'node_modules', 'x', 'AGENTS.md'), 'bad');
  assert.deepEqual(await projectRules(join(top, 'node_modules', 'x', 'a.js'), options(root)), []);
  const home = join(root, 'home'); await mkdir(join(home, 'plain'), {recursive: true}); await writeFile(join(home, 'AGENTS.md'), 'home');
  assert.deepEqual(await projectRules(join(home, 'plain', 'a.txt'), options(root)), []);
  await writeFile(join(home, 'plain', 'AGENTS.md'), 'plain');
  assert.deepEqual((await projectRules(join(home, 'plain', 'a.txt'), options(root))).map(r => r.content), ['plain'], 'a project without git');
  assert.deepEqual(await projectRules('\\\\server\\share\\a.ts', options(root)), []);
  assert.deepEqual(touchedPaths('read', {file_path: '//server/share/a.ts'}, root), []);
}));

test('a long rule file is cut and says so', () => folder(async root => {
  const {top} = await project(root);
  await writeFile(join(top, 'AGENTS.md'), 'ş'.repeat(20000)); await rm(join(top, 'CLAUDE.md'));
  const [rule] = await projectRules(top, options(root));
  assert.equal(rule.cut, true); assert.ok(!rule.content.includes('\uFFFD')); assert.match(rulesNote([rule], ''), /Read the file for the rest/);
}));

test('commands, searches and file tools say which project they touch', {skip: !windows}, () => {
  const cwd = 'C:\\Users\\me\\.dsh';
  assert.deepEqual(touchedPaths('pwsh', {workdir: 'D:\\shop', command: 'git status'}, cwd), ['D:\\shop']);
  assert.deepEqual(touchedPaths('pwsh', {command: 'Get-Content "D:\\my shop\\a.ts"; git -C D:/shop log | Out-File \'E:\\x y.txt\''}, cwd), ['D:\\my shop\\a.ts', 'D:\\shop', 'E:\\x y.txt']);
  assert.deepEqual(touchedPaths('pwsh', {command: 'curl https://example.com/a'}, cwd), []);
  assert.deepEqual(touchedPaths('grep', {pattern: 'D:\\no', path: 'D:\\shop\\src'}, cwd), ['D:\\shop\\src']);
  assert.deepEqual(touchedPaths('hub_web_search', {path: 'D:\\shop'}, cwd), []);
});

test('rules a chat already has are not repeated; changed ones are', () => {
  const rule = {path: 'D:\\shop\\AGENTS.md', content: 'Use tabs.', cut: false};
  const first = rulesNote([rule, rule], '');
  assert.equal(first.split('Use tabs.').length, 2);
  assert.equal(rulesNote([rule], first), undefined);
  assert.match(rulesNote([{...rule, content: 'Use spaces.'}], first), /Use spaces/);
});

test('a chat gets the rules after its first tool call in a project, once, and again after a summary', {timeout: 30000}, () => folder(async root => {
  const {createUserMessage} = await import('@deepseek-ai/dsh-llm');
  const {top, app} = await project(root), handlers = {};
  const ctx = {on: (name, handler) => { handlers[name] = handler; return () => { delete handlers[name]; }; }};
  const off = installProjectRules(ctx, options(root)), events = [];
  const agent = {id: 'chat', session: {header: {cwd: join(root, 'home')}, surface: {nodes: []}, eventAt: seq => events[seq]}};
  const step = async (messages = [], number = 2) => {
    const decision = await handlers['agent/pre-step']({agent, step: number, signal: new AbortController().signal}, async () => ({kind: 'enter', messages}));
    for (const message of decision.messages) { agent.session.surface.nodes.push(events.length); events.push({type: 'user/message', data: message}); }
    return decision.messages;
  };
  const touch = (name, args, extra = {}) => handlers['tools/result']({agent, name, arguments: args, ...extra}, {isError: false});
  assert.deepEqual(await step(), [], 'nothing before the project is touched');
  touch('read', {file_path: join(app, 'main.swift')});
  assert.deepEqual(await step([], 1), [], 'an empty first step is not turned into a request');
  const [note, ...more] = await step();
  assert.equal(more.length, 0); assert.equal(note.source.plugin, PROJECT_RULES_PLUGIN);
  assert.match(note.content[0].text, /Run the tests/); assert.match(note.content[0].text, /The app uses Swift/);
  touch('edit', {file_path: join(top, 'a.ts')});
  assert.deepEqual(await step(), [], 'given once');
  agent.session.surface.nodes.length = 0;
  touch('edit', {file_path: join(top, 'a.ts')});
  assert.equal((await step()).length, 1, 'given again once a summary replaced it');
  agent.session.surface.nodes.length = 0; agent.id = 'hub-memory-1'; touch('read', {file_path: join(top, 'a.ts')});
  assert.deepEqual(await step([createUserMessage({source: {kind: 'user'}, content: [{type: 'text', text: 'hi'}]})]).then(l => l.length), 1, 'background memory work is left alone');
  off(); assert.deepEqual(Object.keys(handlers), []);
}));

test('rules added after tool results are found for a waiting Claude, and are a HUB note in a fresh one', () => {
  const rules = {role: 'user', source: {kind: 'plugin', plugin: PROJECT_RULES_PLUGIN, form: 'instructions'}, content: [{type: 'text', text: 'Use tabs.'}]};
  const native = {role: 'user', source: {kind: 'agent-instructions'}, content: [{type: 'text', text: 'Folder rule.'}]};
  const other = {role: 'user', source: {kind: 'plugin', plugin: 'hub-memory'}, content: [{type: 'text', text: 'A note.'}]};
  const result = {role: 'user', source: {kind: 'tool'}, content: [{type: 'tool-result', toolCallId: '1', content: [{type: 'text', text: 'ok'}]}]};
  const asked = {role: 'user', source: {kind: 'user'}, content: [{type: 'text', text: 'Fix it'}]};
  assert.deepEqual(trailingRules([asked, rules, result, native, other, rules]), ['Folder rule.', 'Use tabs.']);
  assert.deepEqual(trailingRules([asked, rules, result]), []);
  assert.match(conversationPrompt([asked, result, rules]), /HUB note: Use tabs\./);
});

test('in HUB\'s own chat engine the model sees the rules in the very next request', {timeout: 30000}, () => folder(async root => {
  const {native} = await import('../scripts/tests/native-harness-resolver.mjs');
  const {Context} = await native('@deepseek-ai/cordis'), {createUserMessage} = await native('@deepseek-ai/dsh-llm');
  const {default: Projections} = await native('@deepseek-ai/dsh-session-projection'), {default: Persistence} = await native('@deepseek-ai/dsh-session-persistence-jsonl');
  const {default: AgentLoop} = await native('@deepseek-ai/dsh-agent-loop');
  const {mountAgentLoopTestDependencies} = await import('../vendor/deepseek-harness/packages/test-support/agent-loop-testkit/src/index.ts');
  const {MockAdapter, textResponse, toolCallResponse} = await import('../vendor/deepseek-harness/packages/core/agent-loop/tests/mock-adapter.ts');
  const {top} = await project(root), ctx = new Context();
  try {
    await mountAgentLoopTestDependencies(ctx); await ctx.plugin(Projections); await ctx.plugin(Persistence, {root: join(root, 'chats')}); await ctx.plugin(AgentLoop, {agents: []});
    installProjectRules(ctx, options(root));
    ctx.tools.register({name: 'read', description: 'Fixture read', parameters: {type: 'object', properties: {file_path: {type: 'string'}}}, output: {schema: {type: 'string'}, render: value => [{type: 'text', text: value}]}, execute: async () => 'file text'});
    const adapter = new MockAdapter([toolCallResponse('r1', 'read', {file_path: join(top, 'a.ts')}), toolCallResponse('r2', 'read', {file_path: join(top, 'b.ts')}), textResponse('Done.')]);
    ctx.llm.registerAdapter(['fixture'], adapter);
    const agent = ctx.agentLoop.create('hub-project-rules-chat', {provider: 'fixture', model: 'mock'});
    agent.followup(createUserMessage({source: {kind: 'user'}, content: [{type: 'text', text: 'Fix the shop'}]})); await agent.whenIdle();
    const rules = adapter.requests.map(request => request.messages.filter(m => m.source?.plugin === PROJECT_RULES_PLUGIN).length);
    assert.deepEqual(rules, [0, 1, 1]);
    assert.match(adapter.requests[1].messages.at(-1).content[0].text, /Run the tests/);
  } finally { await ctx.fiber.dispose(); }
}));
