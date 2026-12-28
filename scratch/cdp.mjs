// Ask the HUB page something: node cdp.mjs <expression>
const list = await (await fetch('http://127.0.0.1:9333/json/list')).json();
const page = list.find((p) => p.type === 'page');
const ws = new WebSocket(page.webSocketDebuggerUrl);
await new Promise((r) => ws.addEventListener('open', r));
ws.send(JSON.stringify({ id: 1, method: 'Runtime.evaluate', params: { expression: process.argv[2], returnByValue: true, awaitPromise: true } }));
const m = await new Promise((r) => ws.addEventListener('message', (e) => { const d = JSON.parse(e.data); if (d.id === 1) r(d); }));
console.log(page.url.split('?')[0], JSON.stringify(m.result.result?.value ?? m.result));
ws.close();
