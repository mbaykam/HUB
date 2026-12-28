import type { BrowserWindow } from "electron";
import windowStateKeeper from "electron-window-state";
import { dirname } from "node:path";

const DEFAULT_MAIN_WINDOW_WIDTH = 1280;
const DEFAULT_MAIN_WINDOW_HEIGHT = 820;
const MAIN_WINDOW_STATE_FILE = "window-state.json";

type WindowState = Pick<
  ReturnType<typeof windowStateKeeper>,
  | "height"
  | "isFullScreen"
  | "isMaximized"
  | "manage"
  | "width"
  | "x"
  | "y"
>;

type WindowStateFactory = (
  options: Parameters<typeof windowStateKeeper>[0],
) => WindowState;

interface MainWindowBounds {
  height: number;
  width: number;
  x: number;
  y: number;
}

interface WindowMode {
  /** The window was opened, so what it reports is what the user chose. */
  known: boolean;
  maximized: boolean;
  fullScreen: boolean;
}

export interface StatefulMainWindow {
  window: BrowserWindow;
  /** Maximize or fill the screen again, if the window was last left that way. */
  restoreMode(): void;
}

/**
 * Restore the main window beside the unified desktop config, then let
 * electron-window-state persist subsequent bounds and native window modes.
 *
 * Maximizing shows a hidden window, so a window that starts in the taskbar
 * gets its mode through `restoreMode` when it is first opened.
 */
export function createStatefulMainWindow(
  minkeConfigPath: string,
  createWindow: (bounds: MainWindowBounds) => BrowserWindow,
  createState: WindowStateFactory = windowStateKeeper,
  startMinimized = false,
): StatefulMainWindow {
  const state = createState({
    defaultWidth: DEFAULT_MAIN_WINDOW_WIDTH,
    defaultHeight: DEFAULT_MAIN_WINDOW_HEIGHT,
    path: dirname(minkeConfigPath),
    file: MAIN_WINDOW_STATE_FILE,
    maximize: !startMinimized,
    fullScreen: !startMinimized,
  });
  const mode: WindowMode = {
    known: false,
    maximized: state.isMaximized === true,
    fullScreen: state.isFullScreen === true,
  };
  const window = createWindow({
    x: state.x,
    y: state.y,
    width: state.width,
    height: state.height,
  });
  state.manage(
    startMinimized ? rememberModeWhileMinimized(window, mode) : window,
  );
  return {
    window,
    restoreMode() {
      if (!startMinimized || mode.known) return;
      mode.known = true;
      if (mode.maximized) window.maximize();
      if (mode.fullScreen) window.setFullScreen(true);
    },
  };
}

/**
 * Windows reports a minimized window as neither maximized nor full screen, and
 * a window nobody opened yet has no mode of its own. Without this, closing HUB
 * from the taskbar would forget how the window was left.
 */
function rememberModeWhileMinimized(
  window: BrowserWindow,
  mode: WindowMode,
): BrowserWindow {
  const refresh = (): void => {
    if (!mode.known || window.isMinimized()) return;
    mode.maximized = window.isMaximized();
    mode.fullScreen = window.isFullScreen();
  };
  return new Proxy(window, {
    get(target, property) {
      if (property === "isMaximized" || property === "isFullScreen") {
        return () => {
          refresh();
          return property === "isMaximized"
            ? mode.maximized
            : mode.fullScreen;
        };
      }
      const value: unknown = Reflect.get(target, property, target);
      return typeof value === "function" ? value.bind(target) : value;
    },
  });
}
