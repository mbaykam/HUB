const { app, BrowserWindow, webContents } = require('electron');
const arg = (n) => process.argv.find((a) => a.startsWith(`--${n}=`))?.split('=')[1];
const how = arg('how'), wide = arg('awake') === 'yes';
app.setPath('userData', require('node:path').join(require('node:os').tmpdir(), `cap-${how}-${wide}-${process.pid}`));
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const within = (p, ms) => Promise.race([p.catch((e) => 'error ' + e.message), wait(ms).then(() => 'TIMED OUT')]);
app.whenReady().then(async () => {
  const w = new BrowserWindow({ width: 1000, height: 700, show: false, webPreferences: { webviewTag: true, backgroundThrottling: arg('awake') !== 'yes' } });
  const ready = new Promise((r) => w.once('ready-to-show', r));
  await w.loadURL('data:text/html,<title>cap</title><h1>first</h1>'); await ready;
  if (how === 'taskbar') w.minimize();
  if (how === 'open' || how === 'guest-first') w.show();
  if (how === 'shown-first') { w.show(); await wait(1000); w.minimize(); }
  await wait(1000);
  if (arg('awake') === 'attach') w.webContents.on('did-attach-webview', () => w.webContents.setBackgroundThrottling(false));
  if (arg('awake') === 'before') w.webContents.setBackgroundThrottling(false);
  await w.webContents.executeJavaScript(`document.body.insertAdjacentHTML('beforeend','<webview style="width:600px;height:400px" src="data:text/html,<body style=background:red><h1 id=h>hello</h1>"></webview>')`);
  await wait(2500);
  if (how === 'guest-first') { w.minimize(); await wait(1500); }
  const g = webContents.getAllWebContents().find((c) => c.getType() === 'webview');
  if (arg('awake') === 'late') { w.webContents.setBackgroundThrottling(false); await wait(300); }
  const out = [];
  for (const colour of ['blue', 'lime']) {
    await g.executeJavaScript(`document.body.style.background='${colour}';0`); await wait(300);
    const t = Date.now(), image = await within(g.capturePage(undefined, { stayHidden: true, stayAwake: false }), 5000);
    out.push(typeof image === 'string' ? image : `${colour}->bgr(${[...image.toBitmap().subarray(-8, -5)]}) ${image.getSize().width}x${image.getSize().height} ${Date.now() - t}ms`);
  }
  g.debugger.attach(); const t = Date.now(); const shot = await within(g.debugger.sendCommand('Page.captureScreenshot'), 4000);
  console.log(`${how.padEnd(12)} throttling=${arg('awake')} guest=${await g.executeJavaScript('document.visibilityState')} | ${out.join(' | ')} | cdp ${typeof shot === 'string' ? shot : 'ok ' + (Date.now() - t) + 'ms'}`);
  if (arg('awake') === 'attach') { w.webContents.setBackgroundThrottling(true); await wait(500); console.log(how, 'page after handing back:', await w.webContents.executeJavaScript('document.visibilityState'), 'minimized', w.isMinimized()); }
  app.exit(0);
}).catch((e) => { console.log(how, 'error', e.message); app.exit(1); });
