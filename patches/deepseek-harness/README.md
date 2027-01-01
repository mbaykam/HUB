# DeepSeek Harness runtime patches

`composer-controls.patch` adds stable presentation attributes to the native
command and access-level triggers. The PWA replaces the former with its Research
and Commands menu and hides the latter. Native permission state, risk approvals,
draft ownership and command execution remain unchanged.

Minke keeps `vendor/deepseek-harness` pinned and pristine. Local fixes that cannot be accepted upstream are declared in `config/harness-runtime.json` and applied only to the disposable staged runtime after workspace deployment.

The applicator accepts git unified diffs that modify existing text files below `node_modules/@deepseek-ai/`. It rejects path escapes, file creation/deletion, renames, binary patches, stale hunks, and skipped patches. Patch contents are part of the runtime fingerprint and metadata; validation also reverse-checks that every declared patch is present before publishing or fast refresh.

`win32-directory-picker.patch` is pinned to Harness `dsh-v0.1.2-alpha.5` (`db6bdc3576c2d4e7c965e8e3ed0c2a731eed87f5`). It:

- routes the directory dialog worker and Windows ACL sandbox runner through `MINKE_NODE_EXECUTABLE`, with Electron Node mode explicitly restored for the dialog worker;
- keeps the dialog worker's IPC channel open through non-terminal `showing` progress and disconnects only after a terminal result;
- leaves the upstream bounded `koffi.view` UTF-16LE decoder intact, including its two-byte terminator scan for paths containing code points such as `U+5F00`.

`windows-background-processes.patch` is pinned to the same Harness commit. It:

- makes every first-party non-terminal child process explicitly suppress native Windows console windows, including the unified subprocess runtime, its teardown helpers, sandbox probes, browser handoff, plugin management, and the experimental Python runtime;
- leaves PTY/ConPTY terminal sessions on their dedicated `spawnTerminal` lifecycle path.

After applying that static source patch, staging enumerates every JavaScript
artifact actually deployed by `dsh-sandbox-windows-acl` and hides each
restricted-token child with
`STARTF_USESHOWWINDOW | STARTF_USESTDHANDLES` and `SW_HIDE`. This transform is
deliberately independent of generated `types-<hash>.js` names, which differ
between platform-specific dependency closures. The staged-artifact AST audit
then rejects any direct or restricted launch site that remains visible.

`optional-plugin-isolation.patch` is pinned to the same Harness commit. It:

- marks entries inserted by profile bundles listed in the profile's `dependencies` as isolated, while installation-owned bundles and launcher overlays remain fail-fast;
- skips external profile bundles selected by Minke's disabled-plugin policy or safe mode without changing the profile manifest;
- retains a failed external entry as Loader health state, logs its original activation error, and lets unrelated entries finish booting;
- exposes isolated activation failures as `failed` through the existing plugin inventory so Settings can report the degraded plugin.

`dynamic-trusted-hosts.patch` is pinned to the same Harness commit. It:

- keeps one mutable trusted-host policy behind the existing Connection service so registered HTTP, WebSocket, and RPC routes observe an atomic replacement;
- validates every replacement before changing the live policy and retains the loopback-only fence for privileged methods;
- lets Minke apply an exact authority through its private parent-child process channel without restarting Harness.

`process-environment-boundaries.patch` is pinned to the same Harness commit. It:

- strips Electron/Node bootstrap controls from ordinary subprocesses, native integrations, and browser handoff children so ambient desktop runtime state cannot leak across execution boundaries;
- restores Minke's managed Node executable and bootstrap only for an explicitly recognized embedded-Node launch, including terminal and Windows ACL paths.

The former Details layout/presentation patches remain removed at this pin.

`client-navigation-visibility.patch` adds a client-only observable navigation
filter to `uiWorkspace` in the served browser bundle. Its default is empty, so
desktop navigation is unchanged. The PWA registers unsaved voice-coordinator IDs;
only the existing browsing region combines them with its display exclusion set.
Native search, grouping, row limits, menus and directory-flow slot ownership stay
intact. It does not alter the host archive set, workspace membership, selected
session, transcripts, AI context, or the authoritative session-list source.
The product consumes this additive hook structurally; no upstream source or
declarations are changed. Removing the PWA contribution restores native rows.

`mobile-unified-recents.patch` combines the conventional HUB/Minke workspace
and loose chats into one newest-first mobile Recents projection with one
native overflow control. Named project workspaces remain separate. Native
visibility filters, row actions and session metadata are reused; no membership,
archive or session log is changed. Reordering this combined account is disabled
because its order follows activity. A media-query subscription restores the
native groups on wide screens without changing saved grouping preferences.

Harness owns adaptive conversation width, the native top-level `details` slot,
and Harness's whole-session turn rail with deep-history load-and-jump; Minke
Tabs uses only `ILayout.openDetails/closeDetails`. The former subagent route
patch also stays removed because Harness natively resolves the effective parent
provider, model, and reasoning effort.

Alpha.3 removes only Harness's optional SQLite Session persistence backend.
Minke's IM Gateway SQLite mailbox is a separate desktop transport store and is
not part of that Session persistence contract.

After changing the upstream pin or a patch, run:

`static-client-export.patch` adds `buildStaticClientGraph(inputs, staticModules)`
to the modules package's host JavaScript export. It reuses the existing graph
ordering, declaration validation and batch composition without constructing
Cordis host fibers. The installed iPhone UI build supplies a fixed explicit
package roster and built bytes; content revisions replace live startup nonces.
The normal host registry and PWA graph remain unchanged. Build tests exercise
determinism, dependency rejection, factory nonexecution and real offline renderer
mounting; this does not establish iPhone WebKit origin or authentication behavior.

```sh
pnpm harness:verify
pnpm harness:stage
pnpm test:desktop
```

`web-fetch-plain-text.patch` is pinned to the same Harness commit. When a fetched HTML page nests too deeply for turndown (listing sites such as Patibul and Petciler) or turndown throws, `web_fetch` used to return only an omission marker, and the assistant fell back to the browser or a shell scrape. It now returns the page's text with every tag removed (scripts, styles and comments dropped, `<` and `>` entities kept as look-alike characters), so no markup reaches the model.

`hub-journal-notes-readable.patch` is pinned to the same Harness commit. The core refuses to open a session whose journal holds an event type it does not know unless the event is marked ignorable, and appended custom events cannot be marked. HUB builds before 1.10.47 wrote `hub/quota-resume` notes into chats that hit a subscription limit, so after HUB restarted those chats failed to open ("Connection interrupted"). Events whose type starts with `hub/` are now skipped on read; HUB 1.10.47 no longer writes them.

`claude-code-context-size.patch` is pinned to the same Harness commit. Claude Code keeps its own copy of the conversation for a whole turn, so the size it reports cannot fall when HUB compacts. The token meter used that size, so once a chat passed the limit every later step compacted again (340 of 375 compactions between 20 November and 13 December 2026 were repeats in the same turn, about 20-35 seconds each). For the `claude-code` provider the meter now uses the estimate of HUB's own copy, which is what the next turn sends.

`session-header-cache.patch` keeps the header of each stored chat after its first
read. A log only grows and its first line never changes, so later listings check
that the same file is still there instead of opening and decompressing every
log. Every chat list and every read of a closed chat goes through that listing.
