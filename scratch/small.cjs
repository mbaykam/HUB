const { app, BrowserWindow, dialog, webContents } = require('electron');
const arg = (n) => process.argv.find((a) => a.startsWith(`--${n}=`))?.split('=')[1];
const how = arg('how'), what = arg('what');
app.whenReady().then(async () => {
  const w = new BrowserWindow({ width: 1000, height: 700, show: false, title: 'small', webPreferences: { webviewTag: true } });
  const t0 = Date.now(), say = (...x) => console.log(`[${how}/${what} ${Date.now() - t0}ms]`, ...x);
  w.once('ready-to-show', () => { say('ready-to-show'); if (how === 'taskbar') w.minimize(); else { w.show(); setTimeout(() => { const a = Date.now(); w.minimize(); say('minimize took', Date.now() - a); }, 1000); } });
  await w.loadURL('data:text/html,<title>small</title><h1>first</h1>');
  await new Promise((r) => setTimeout(r, 2000));
  say('minimized', w.isMinimized(), 'visible', w.isVisible(), 'page', await w.webContents.executeJavaScript('document.visibilityState'), 'bounds', JSON.stringify(w.getBounds()));
  if (what === 'dialog') dialog.showMessageBox(w, { message: 'with parent', buttons: ['ok'] });
  if (what === 'dialog-alone') dialog.showMessageBox({ message: 'alone', buttons: ['ok'] });
  if (what === 'guest') {
    await w.loadURL('data:text/html,<title>small</title><h1>second</h1>');
    await w.webContents.executeJavaScript(`document.body.insertAdjacentHTML('beforeend','<webview style="width:600px;height:400px" src="data:text/html,<body style=background:red>hello"></webview>')`);
    await new Promise((r) => setTimeout(r, 2500));
    const g = webContents.getAllWebContents().find((c) => c.getType() === 'webview');
    say('guest attached', !!g);
    if (g) {
      const image = await Promise.race([g.capturePage(undefined, { stayHidden: true, stayAwake: false }), new Promise((r) => setTimeout(() => r(undefined), 3000))]);
      say('capture', image ? JSON.stringify(image.getSize()) + ' pixel ' + [...image.toBitmap().subarray(4000, 4004)] : 'timed out');
    }
  }
}).catch((e) => console.log('error', e));
