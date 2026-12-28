import assert from "node:assert/strict";
import { EventEmitter } from "node:events";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import {
  bindMainWindowStart,
  drawBrowserTabsWhileMinimized,
  startsInTaskbar,
} from "@minke/desktop/main/main-window-start.ts";
import {
  createStatefulMainWindow,
} from "@minke/desktop/main/main-window-state.ts";

/** A window that behaves like Electron's on Windows. */
class WindowsWindow extends EventEmitter {
  mode = "hidden";
  maximized = false;
  fullScreen = false;
  focused = false;
  shown = [];

  #to(mode) {
    const before = this.mode;
    this.mode = mode;
    if (mode === "open" && before !== "open") this.shown.push("open");
    if (mode === "open" && before === "taskbar") this.emit("restore");
  }

  isMinimized() {
    return this.mode === "taskbar";
  }
  isMaximized() {
    return this.mode === "open" && this.maximized;
  }
  isFullScreen() {
    return this.mode === "open" && this.fullScreen;
  }
  minimize() {
    this.#to("taskbar");
  }
  restore() {
    this.#to("open");
  }
  show() {
    this.#to("open");
  }
  maximize() {
    this.maximized = true;
    this.#to("open");
  }
  setFullScreen(value) {
    this.fullScreen = value;
    this.#to("open");
  }
  focus() {
    this.focused = true;
  }
}

/** What electron-window-state keeps in its file between two runs of HUB. */
function start(saved, minimized) {
  const window = new WindowsWindow();
  let managed;
  const stateful = createStatefulMainWindow(
    join(tmpdir(), "hub-start", "minke.config.json"),
    () => window,
    (options) => ({
      ...saved,
      manage(candidate) {
        managed = candidate;
        if (options.maximize && saved.isMaximized) candidate.maximize();
        if (options.fullScreen && saved.isFullScreen) {
          candidate.setFullScreen(true);
        }
      },
    }),
    minimized,
  );
  const opening = bindMainWindowStart(
    window,
    minimized,
    stateful.restoreMode,
  );
  return {
    window,
    open: () => opening.open(),
    ready: () => window.emit("ready-to-show"),
    /** Closing HUB: what the next start will read. */
    close: () => ({
      ...saved,
      isMaximized: managed.isMaximized(),
      isFullScreen: managed.isFullScreen(),
    }),
  };
}

const plain = {
  x: 120,
  y: 80,
  width: 1440,
  height: 900,
  isMaximized: false,
  isFullScreen: false,
};

test("only Windows starts in the taskbar", () => {
  assert.equal(startsInTaskbar("win32"), true);
  assert.equal(startsInTaskbar("darwin"), false);
  assert.equal(startsInTaskbar("linux"), false);
});

test("a start leaves HUB in the taskbar without showing its window", () => {
  const hub = start(plain, true);
  hub.ready();
  assert.equal(hub.window.isMinimized(), true);
  assert.deepEqual(hub.window.shown, []);
  assert.equal(hub.window.focused, false);
});

test("a window that does not start in the taskbar opens when it is ready", () => {
  const hub = start(plain, false);
  assert.equal(hub.window.mode, "hidden");
  hub.ready();
  assert.equal(hub.window.mode, "open");
});

test("opening HUB again brings the window up from the taskbar", () => {
  const hub = start(plain, true);
  hub.ready();
  hub.open();
  assert.equal(hub.window.mode, "open");
  assert.equal(hub.window.focused, true);
});

test("opening HUB before its window is ready wins over the start", () => {
  const hub = start(plain, true);
  hub.open();
  hub.ready();
  assert.equal(hub.window.mode, "open");
});

test("a maximized window starts in the taskbar and opens maximized from there", () => {
  const hub = start({ ...plain, isMaximized: true }, true);
  hub.ready();
  assert.deepEqual(hub.window.shown, []);
  assert.equal(hub.window.isMinimized(), true);
  hub.window.restore();
  assert.equal(hub.window.isMaximized(), true);
});

test("opening early keeps the saved full screen", () => {
  const hub = start({ ...plain, isFullScreen: true }, true);
  hub.open();
  hub.ready();
  assert.equal(hub.window.isFullScreen(), true);
});

test("restarts that nobody opens do not forget a maximized window", () => {
  let saved = { ...plain, isMaximized: true };
  for (let restart = 0; restart < 3; restart += 1) {
    const hub = start(saved, true);
    hub.ready();
    assert.equal(hub.window.isMinimized(), true);
    saved = hub.close();
  }
  assert.deepEqual(saved, { ...plain, isMaximized: true });
});

test("the size chosen after opening is the one that is remembered", () => {
  const hub = start({ ...plain, isMaximized: true }, true);
  hub.ready();
  hub.open();
  hub.window.maximized = false;
  assert.equal(hub.close().isMaximized, false);
  hub.window.minimize();
  hub.window.restore();
  assert.equal(hub.window.isMaximized(), false);
});

test("HUB's page stays awake only while a browser tab is open", () => {
  const page = new EventEmitter();
  let awake = false;
  page.isDestroyed = () => false;
  page.setBackgroundThrottling = (allowed) => {
    awake = !allowed;
  };
  drawBrowserTabsWhileMinimized(page);
  const first = new EventEmitter();
  const second = new EventEmitter();
  assert.equal(awake, false);
  page.emit("did-attach-webview", {}, first);
  page.emit("did-attach-webview", {}, second);
  assert.equal(awake, true);
  first.emit("destroyed");
  assert.equal(awake, true);
  second.emit("destroyed");
  assert.equal(awake, false);
});
