/**
 * Reads the elements out of a Camofox page snapshot. Camofox finds an element
 * again by a part of its name, so "Order" could press "Preview order" and a
 * button without a name pressed the first button of the page. It also gives no
 * reference to anything with "date" in its name, such as "Update". Elements
 * like these get an exact address here.
 */
export interface PageControl {
  role: string;
  name: string;
  /** Exact address, used instead of the reference when that could hit something else. */
  selector?: string;
  /** Where a link goes, as written in the page. */
  url?: string;
  /** The question of the dialog around it. */
  dialog?: string;
  /** The choices of a dropdown. */
  options?: string[];
}
const ROLES = new Set(["button", "link", "textbox", "checkbox", "radio", "menuitem", "tab", "searchbox", "slider", "spinbutton", "switch", "combobox", "listbox", "option", "gridcell", "treeitem"]);
const LINE = /^(\s*)- (.*)$/, HEAD = /^(\w+)(?: ("(?:[^"\\]|\\.)*"))?(?: \[(e\d+)\])?/;

/** whole is false when Camofox left out part of a long page; then nothing can be counted. */
export function readPage(snapshot: string, whole = true): {text: string; controls: Map<string, PageControl>} {
  const controls = new Map<string, PageControl>(), counts = new Map<string, number>(), names = new Map<string, Set<string>>();
  const found: {control: PageControl; nth: number; broken: boolean; own: boolean}[] = [];
  const open: {indent: number; control?: PageControl; dialog?: {dialog?: string}}[] = [];
  let own = 0;
  const text = snapshot.split("\n").map(line => {
    const row = LINE.exec(line);
    if (!row) return line;
    const indent = row[1]!.length;
    while (open.length && open[open.length - 1]!.indent >= indent) open.pop();
    const parent = open[open.length - 1], dialog = open.filter(one => one.dialog).pop()?.dialog;
    // YAML puts a line with a colon in its name between single quotes.
    const body = row[2]!.startsWith("'") ? row[2]!.slice(1).replaceAll("''", "'") : row[2]!;
    const url = /^\/url: (.*)$/.exec(body)?.[1];
    if (url !== undefined) { if (parent?.control) parent.control.url = url.replace(/^"(.*)"$/, "$1"); return line; }
    const head = HEAD.exec(body);
    if (!head) return line;
    const role = head[1]!.toLowerCase();
    let name = "", ref = head[3], broken = false;
    try { name = head[2] ? String(JSON.parse(head[2])) : ""; } catch { return line; }
    // Camofox writes its reference into the middle of a name with quotes.
    if (!ref) { const inside = /\\" \[(e\d+)\]/.exec(head[2] ?? ""); if (inside) { ref = inside[1]; broken = true; name = name.replace(` [${ref}]`, ""); } }
    if (dialog && name && role === "heading") dialog.dialog = `${dialog.dialog ?? ""} ${name}`.trim().slice(0, 300);
    const words = /^(?:text|paragraph|heading)[^:]*: (.*)$/.exec(body)?.[1];
    if (dialog && words) dialog.dialog = `${dialog.dialog ?? ""} ${words}`.trim().slice(0, 300);
    if (role === "dialog" || role === "alertdialog") { open.push({indent, dialog: {dialog: name}}); return line; }
    if (!ROLES.has(role)) { open.push({indent}); return line; }
    const key = role + ":" + name, nth = counts.get(key) ?? 0;
    counts.set(key, nth + 1);
    (names.get(role) ?? names.set(role, new Set()).get(role)!).add(name);
    const control: PageControl = {role, name};
    if (dialog) Object.defineProperty(control, "dialog", {enumerable: true, get: () => dialog.dialog});
    if (role === "option" && parent?.control?.role === "combobox") (parent.control.options ??= []).push(name);
    open.push({indent, control});
    let shown = line;
    if (!ref) {
      if (!whole) return line;
      ref = "d" + ++own;
      shown = row[2]!.startsWith("'") ? `${row[1]}- [${ref}] ${row[2]}` : `${row[1]}- ${head[0]} [${ref}]${body.slice(head[0].length)}`;
    } else if (broken) shown = line.replace(` [${ref}]`, "").replace(/"(:?)$/, `" [${ref}]$1`);
    controls.set(ref, control);
    found.push({control, nth, broken, own: ref.startsWith("d")});
    return shown;
  }).join("\n");
  // Compared with the other names only when it is used, so reading stays fast.
  if (whole) for (const {control, nth, broken, own} of found) Object.defineProperty(control, "selector", {enumerable: true, get: () => {
    const wanted = control.name.toLowerCase();
    const mixedUp = () => [...names.get(control.role)!].some(other => other !== control.name && other.toLowerCase().includes(wanted));
    return own || broken || mixedUp() ? `role=${control.role}[name=${JSON.stringify(control.name)}] >> nth=${nth}` : undefined;
  }});
  return {text, controls};
}

/** What has the keyboard, and what Enter there would submit. Runs in the page. */
export const FOCUS_EXPRESSION = `(() => {
  let e = document.activeElement;
  while (e && e.shadowRoot && e.shadowRoot.activeElement) e = e.shadowRoot.activeElement;
  const name = b => b ? String(b.getAttribute("aria-label") || b.innerText || b.value || b.title || "").replace(/\\s+/g, " ").trim().slice(0, 200) : "";
  const tag = e ? e.tagName : "", type = e ? String(e.getAttribute("type") || "").toLowerCase() : "", role = e ? e.getAttribute("role") : "";
  const button = tag === "BUTTON" || role === "button" || tag === "INPUT" && /^(submit|button|image|reset)$/.test(type);
  const writes = tag === "TEXTAREA" || e && e.isContentEditable || tag === "INPUT" && !/^(checkbox|radio|range|color|file)$/.test(type);
  const kind = button ? "button" : tag === "A" ? "hyperlink" : writes ? "edit" : tag === "BODY" || !e ? "document" : role || tag.toLowerCase();
  const form = kind === "edit" && tag === "INPUT" ? e.form : null;
  const submit = form && [...form.elements].find(b => b.tagName === "BUTTON" && b.type === "submit" || b.tagName === "INPUT" && /^(submit|image)$/.test(b.type));
  return {kind, name: button || tag === "A" ? name(e) : "", submit: name(submit), title: document.title.slice(0, 200)};
})()`;
/** The full address when a link would open another tab, which this browser does not follow. */
export const newTabLink = (url: string) => `(() => { const a = [...document.querySelectorAll("a[target]")].find(a => a.getAttribute("href") === ${JSON.stringify(url)} && !/^_(self|top|parent)$/.test(a.target)); return a ? a.href : ""; })()`;
