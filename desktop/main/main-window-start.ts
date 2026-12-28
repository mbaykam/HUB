/** The part of a BrowserWindow that decides how it first appears. */
export interface MainWindowStartPort {
  isMinimized(): boolean;
  minimize(): void;
  restore(): void;
  show(): void;
  focus(): void;
  once(event: "ready-to-show" | "restore", listener: () => void): unknown;
}

export interface MainWindowStart {
  /** Someone asked for the window: bring it up, whatever the start does. */
  open(): void;
}

/**
 * HUB is used from the phone, so on Windows a start or restart leaves the
 * window in the taskbar. Opening HUB on purpose always wins, also when it
 * happens before the window is ready.
 */
export function startsInTaskbar(
  platform: NodeJS.Platform = process.platform,
): boolean {
  return platform === "win32";
}

/**
 * Decide how a new window appears. `onFirstOpen` runs once, when a window that
 * started in the taskbar is first opened, from there or by HUB itself.
 */
export function bindMainWindowStart(
  window: MainWindowStartPort,
  minimized: boolean,
  onFirstOpen: () => void = () => {},
): MainWindowStart {
  let waiting = minimized;
  const opened = (): void => {
    if (!waiting) return;
    waiting = false;
    onFirstOpen();
  };
  window.once("ready-to-show", () => {
    if (waiting) window.minimize();
    else window.show();
  });
  if (minimized) window.once("restore", opened);
  return {
    open() {
      if (window.isMinimized()) window.restore();
      window.show();
      opened();
      window.focus();
    },
  };
}

interface EmbeddedPage {
  once(event: "destroyed", listener: () => void): unknown;
}

interface EmbeddingPage {
  isDestroyed(): boolean;
  on(
    event: "did-attach-webview",
    listener: (event: unknown, page: EmbeddedPage) => void,
  ): unknown;
  setBackgroundThrottling(allowed: boolean): void;
}

/**
 * Windows stops drawing the pages inside a minimized window, so a browser tab
 * opened from the phone would never give a picture. HUB's page stays awake
 * while such a tab is open, and rests again after the last one closes.
 */
export function drawBrowserTabsWhileMinimized(page: EmbeddingPage): void {
  let open = 0;
  page.on("did-attach-webview", (_event, tab) => {
    open += 1;
    if (open === 1) page.setBackgroundThrottling(false);
    tab.once("destroyed", () => {
      open -= 1;
      if (open === 0 && !page.isDestroyed()) {
        page.setBackgroundThrottling(true);
      }
    });
  });
}
