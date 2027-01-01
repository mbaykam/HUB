#!/usr/bin/env node

import { spawn } from "node:child_process";
import { access, readdir } from "node:fs/promises";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const projectRoot = resolve(
  dirname(fileURLToPath(import.meta.url)),
  "../..",
);

const taskFiles = Object.freeze({
  core: Object.freeze([
    "browser-launch-hardening.test.mjs",
    "agent-browser-cdp-annotation.test.mjs",
    "agent-browser-generated-locator.test.mjs",
    "agent-browser-history.test.mjs",
    "agent-browser-main.test.mjs",
    "agent-browser-process-channel.test.mjs",
    "app-data-paths.test.mjs",
    "app-update-settings.test.mjs",
    "app-update.test.mjs",
    "appimage-packaging.test.mjs",
    "architecture-map.test.mjs",
    "assertion-policy.test.mjs",
    "cross-platform-packaging.test.mjs",
    "desktop-i18n.test.mjs",
    "development-restart.test.mjs",
    "electron-locales.test.mjs",
    "embedded-node-permissions.test.mjs",
    "github-actions-package.test.mjs",
    "github-release.test.mjs",
    "harness-session.test.mjs",
    "harness-startup-recovery.test.mjs",
    "main-window-devtools.test.mjs",
    "main-window-start.test.mjs",
    "macos-tray.test.mjs",
    "hub-keepalive.test.mjs", "hub-health.test.mjs", "needs-you.test.mjs", "parallel-search.test.mjs", "visuals.test.mjs", "after-restart.test.mjs", "recall-ahead.test.mjs", "chat-search.test.mjs", "job-rules.test.mjs",
    "minke-config.test.mjs",
    "navigation-policy.test.mjs",
    "package-artifact.test.mjs",
    "product-source-resolution.test.mjs",
    "product-version.test.mjs",
    "sys-native-module.test.mjs",
  ]),
  harness: Object.freeze([
    "agent-browser-contract.test.mjs",
    "agent-browser-progress-policy.test.mjs",
    "agent-browser-tools.test.mjs",
    "harness-boot-manifest.test.mjs",
    "harness-client-crypto-boundary.test.mjs",
    "harness-contract.test.mjs",
    "harness-launch.test.mjs",
    "harness-overlay.test.mjs",
    "harness-runtime-patches.test.mjs",
    "harness-runtime-prune.test.mjs",
    "harness-runtime-state.test.mjs",
    "harness-source-boundary.test.mjs",
    "pnpm-workspace-guard.test.mjs",
    "module-boundaries.test.mjs",
    "path-aliases.test.mjs",
    "web-search.test.mjs",
  ]),
  ui: Object.freeze([
    "desktop-right-panel.test.mjs",
    "response-typography.test.mjs",
    "ambient-theme.test.mjs",
    "agent-browser-annotations.test.mjs",
    "agent-browser-chat.test.mjs",
    "agent-browser-tabs.test.mjs",
    "bootstrap-theme.test.mjs",
    "browser-history-tabs.test.mjs",
    "browser-settings.test.mjs",
    "client-actions.test.mjs",
    "command-palette.test.mjs",
    "data-home-settings.test.mjs",
    "macos-window-css.test.mjs",
    "mobile-web-viewport.test.mjs",
    "mobile-sidebar-drawer.test.mjs",
    "mobile-unified-recents.test.mjs",
    "mobile-right-drawer.test.mjs",
    "mobile-home-navigation.test.mjs",
    "minke-settings.test.mjs",
    "hub-settings-controls.test.mjs",
    "plugin-catalog.test.mjs",
    "pwa.test.mjs",
    "session-export.test.mjs",
    "session-navigation.test.mjs",
    "shortcut-binding.test.mjs",
    "shortcut-i18n.test.mjs",
    "shortcut-menu.test.mjs",
    "shortcut-recording.test.mjs",
    "shortcut-runtime.test.mjs",
    "shortcut-settings.test.mjs",
    "style-runtime.test.mjs",
    "tab-create-shortcuts.test.mjs",
    "tabs-create-menu.test.mjs",
    "tabs-header-default.test.mjs",
    "tabs.test.mjs",
    "terminal-settings.test.mjs",
    "terminal-tabs.test.mjs",
    "usage-meter.test.mjs",
    "web-tab-annotations.test.mjs",
    "web-search-settings.test.mjs",
    "window-theme.test.mjs",
  ]),
  host: Object.freeze([
    "channels.test.mjs",
    "projects.test.mjs",
    "threads.test.mjs",
    "threads-native.test.mjs",
    "home-knowledge-ui.test.mjs",
    "knowledge-preview-2d.test.mjs",
    "planner.test.mjs",
    "claude-code-provider.test.mjs", "claude-code-limits.test.mjs",
    "compact-prompt.test.mjs",
    "planner-ui.test.mjs",
    "maps.test.mjs",
    "siri.test.mjs",
    "knowledge-multimodal-recall.test.mjs",
    "character-request.test.mjs",
    "voice-titles.test.mjs",
    "conversation-titles.test.mjs",
    "presentation-ui.test.mjs",
    "goals.test.mjs",
    "research.test.mjs",
    "composer-controls.test.mjs",
    "goals-ui.test.mjs",
    "agent-media.test.mjs",
    "provider-gate.test.mjs",
    "public-address.test.mjs",
    "helper-work.test.mjs",
    "schedule.test.mjs",
    "schedule-settings.test.mjs",
    "automations.test.mjs",
    "automations-ui.test.mjs",
    "native-notification-links.test.mjs",
    "native-push.test.mjs",
    "knowledge-delete-note.test.mjs",
    "web-research.test.mjs",
    "research-quality.test.mjs",
    "research-background.test.mjs",
    "web-research-speed.test.mjs",
    "chat-history.test.mjs",
    "chat-choices.test.mjs",
    "modeling.test.mjs",
    "builds.test.mjs",
    "builds-engine.test.mjs",
    "phone-diagnostics.test.mjs",
    "mail-expect.test.mjs",
    "chat-questions.test.mjs",
    "fast-chat-tools.test.mjs",
    "automations-host.test.mjs",
    "watch-runs.test.mjs",
    "parallel-web.test.mjs",
    "knowledge-originals.test.mjs",
    "knowledge-auto-organization.test.mjs",
    "knowledge-archive-scope.test.mjs",
    "knowledge-assets.test.mjs",
    "uploads.test.mjs",
    "knowledge.test.mjs",
    "knowledge-workspace-ui.test.mjs",
    "knowledge-media-ui.test.mjs",
    "knowledge-layout.test.mjs",
    "knowledge-domain-panel.test.mjs",
    "knowledge-domains.test.mjs",
    "knowledge-portable.test.mjs",
    "knowledge-relations.test.mjs",
    "knowledge-retrieval.test.mjs",
    "knowledge-lexical-index.test.mjs",
    "knowledge-self-repair.test.mjs",
    "knowledge-recall-quality.test.mjs",
    "knowledge-profile-merge.test.mjs",
    "knowledge-file-reading.test.mjs",
    "knowledge-import-large.test.mjs",
    "knowledge-topology.test.mjs",
    "knowledge-backups.test.mjs",
    "knowledge-data-neighbors-ui.test.mjs",
    "knowledge-brain-view.test.mjs",
    "knowledge-scan-coverage.test.mjs",
    "knowledge-communities.test.mjs",
    "knowledge-import-batches.test.mjs",
    "knowledge-imports-ui.test.mjs",
    "knowledge-snapshot-gate.test.mjs",
    "mobile-session-identity.test.mjs",
    "knowledge-recall-instructions.test.mjs",
    "instruction-settings.test.mjs",
  "instruction-page.test.mjs", "project-rules.test.mjs",
    "memory-topics.test.mjs",
    "speech-model-downloads.test.mjs",
    "speech-preview.test.mjs",
    "speech-editor.test.mjs",
    "shared-speech-settings.test.mjs",
    "work-ui.test.mjs",
    "model-options-ui.test.mjs",
    "ui-update.test.mjs",
    "voice-ice-contract.test.mjs",
    "model-catalog.test.mjs",
    "openrouter-capabilities.test.mjs",
    "openrouter-wire.test.mjs",
    "daily-use-artifacts.test.mjs",
    "daily-use-ui.test.mjs",
    "chat-currency.test.mjs",
    "characters-store.test.mjs",
    "modes.test.mjs",
    "camofox.test.mjs",
    "media-inspection.test.mjs",
    "bookmarks.test.mjs",
    "browser-view.test.mjs",
    "live-screen.test.mjs",
    "admin-hands.test.mjs",
    "permission-screens.test.mjs",
    "desktop-control.test.mjs", "pc-quick-steps.test.mjs", "pc-helper.test.mjs",
    "presentation.test.mjs",
    "memory-capture.test.mjs",
    "memory-lifecycle.test.mjs",
    "memory-reflection.test.mjs",
    "memory-host.test.mjs",
    "knowledge-skills-memory.test.mjs",
    "skills-library.test.mjs",
    "save-skills.test.mjs",
    "chat-activity-groups.test.mjs",
    "tools-skills-ui.test.mjs",
    "panel-navigation.test.mjs",
    "staged-compaction.test.mjs",
    "memory-graph.test.mjs",
    "mobile-memory.test.mjs",
    "mobile-activity.test.mjs",
    "compact-composer.test.mjs",
    "conversation-usage.test.mjs",
    "screenshot-delivery.test.mjs",
    "voice-history-client.test.mjs",
    "mobile-conversation-visibility.test.mjs",
    "voice-conversation.test.mjs",
    "voice-bridge-server.test.mjs",
    "voice-sidecar.test.mjs",
    "voice-runtime.test.mjs",
    "voice-registration.test.mjs",
    "soniox-credentials.test.mjs",
    "voice-web.test.mjs",
    "voice-screen.test.mjs",
    "voice-screen-tool.test.mjs",
    "voice-session.test.mjs",
    "voice-history-tool.test.mjs",
    "voice-browser-client.test.mjs",
    "conversation-history.test.mjs",
    "local-model-settings.test.mjs",
    "minke-host.test.mjs",
    "model-runtime.test.mjs",
    "remote.test.mjs",
  ]),
  native: Object.freeze([
    "planner-native.test.mjs",
    "research-native.test.mjs",
    "characters-native.test.mjs",
    "model-fallback.test.mjs",
    "voice-character-handoff.test.mjs",
    "voice-profiles.test.mjs",
    "voice-task-continuation.test.mjs",
  ]),
  assistant: Object.freeze([
    "assistant-name.test.mjs",
    "background-admission.test.mjs",
    "character-handoff.test.mjs",
    "chat-quota-resume.test.mjs",
    "check-in.test.mjs",
    "composer-upload-focus.test.mjs",
    "conversation-title-stability.test.mjs",
    "daily-use-list-cache.test.mjs",
    "file-text.test.mjs",
    "frontend-notices.test.mjs",
    "helper-model.test.mjs",
    "home-tiles.test.mjs",
    "hub-backup.test.mjs","hub-backup-away.test.mjs",
    "hub-reach.test.mjs",
    "installed-ui-network.test.mjs",
    "installed-ui-shell.test.mjs",
    "knowledge-activity-ui.test.mjs",
    "knowledge-activity.test.mjs",
    "knowledge-call-timeout.test.mjs",
    "knowledge-distillation.test.mjs",
    "knowledge-file-memory.test.mjs",
    "knowledge-graph-assets.test.mjs",
    "knowledge-library.test.mjs",
    "knowledge-life-categories.test.mjs",
    "knowledge-projection-isolation.test.mjs",
    "knowledge-relink.test.mjs",
    "knowledge-resilience.test.mjs",
    "knowledge-steward.test.mjs",
    "mail.test.mjs",
    "markets.test.mjs",
    "mobile-session-navigation.test.mjs",
    "model-stream-native.test.mjs",
    "native-file-handoff.test.mjs",
    "native-voice-entry.test.mjs",
    "notes.test.mjs",
    "openrouter-speed.test.mjs",
    "pc-files.test.mjs",
    "saved-files.test.mjs",
    "phone-context.test.mjs",
    "profile-core.test.mjs",
    "project-work.test.mjs",
    "quota-resume-authority.test.mjs",
    "research-foreground.test.mjs",
    "result-cards.test.mjs",
    "screen-shapes.test.mjs",
    "ui-host-source.test.mjs",
    "ui-installed-assets.test.mjs",
    "unlid-catalog.test.mjs",
    "voice-camera-overlay.test.mjs",
    "voice-screen-highlight.test.mjs",
    "web-routes.test.mjs",
  ]),
});

const taskNames = Object.freeze(Object.keys(taskFiles));

function usage() {
  return [
    "usage: desktop.mjs <all|task...>",
    `tasks: ${taskNames.join(", ")}`,
  ].join("\n");
}

function selectedTasks(args) {
  if (args.length === 0 || args.includes("all")) {
    if (args.length > 1) {
      throw new Error(`"all" cannot be combined with task names\n${usage()}`);
    }
    return taskNames;
  }
  const selected = [...new Set(args)];
  const unknown = selected.filter(
    (task) => !Object.hasOwn(taskFiles, task),
  );
  if (unknown.length > 0) {
    throw new Error(
      `unknown desktop test task: ${unknown.join(", ")}\n${usage()}`,
    );
  }
  return selected;
}

async function run(
  command,
  args,
) {
  await new Promise((resolvePromise, reject) => {
    const child = spawn(command, args, {
      cwd: projectRoot,
      env: process.env,
      stdio: "inherit",
    });
    child.once("error", reject);
    child.once("exit", (code, signal) => {
      if (code === 0) {
        resolvePromise();
        return;
      }
      reject(
        new Error(
          signal === null
            ? `${command} exited with code ${String(code)}`
            : `${command} exited on ${signal}`,
        ),
      );
    });
  });
}

async function assertTaskCatalog() {
  const owner = new Map();
  for (const [task, files] of Object.entries(taskFiles)) {
    for (const file of files) {
      const existing = owner.get(file);
      if (existing !== undefined) {
        throw new Error(
          `${file} belongs to both ${existing} and ${task}`,
        );
      }
      owner.set(file, task);
      await access(join(projectRoot, "tests", file));
    }
  }
  // A test file outside every group would never run and nobody would notice.
  const forgotten = (await readdir(join(projectRoot, "tests"))).filter(
    (name) => name.endsWith(".test.mjs") && !owner.has(name),
  );
  if (forgotten.length > 0) {
    throw new Error(`not in any desktop test group: ${forgotten.join(", ")}`);
  }
}

async function main() {
  const tasks = selectedTasks(process.argv.slice(2));
  await assertTaskCatalog();
  await run(process.execPath, [
    "scripts/harness/build-product-packages.mjs",
  ]);
  // Every group runs even when an earlier one fails, so one broken group
  // cannot hide the others (the memory tests live in host). The run still
  // fails at the end, naming each failed group.
  const failed = [];
  for (const task of tasks) {
    const files = taskFiles[task];
    if (files === undefined) continue;
    console.log(`\nDesktop test task: ${task}`);
    try {
      await run(process.execPath, [
        "--experimental-transform-types",
        "--import",
        "./scripts/register-path-aliases.mts",
        "--test",
        ...files.map((file) => `tests/${file}`),
      ]);
    } catch (error) {
      failed.push(task);
      console.error(`Desktop test task ${task} failed: ${error instanceof Error ? error.message : String(error)}`);
    }
  }
  if (failed.length) throw new Error(`Desktop test groups failed: ${failed.join(", ")}`);
}

main().catch((error) => {
  console.error(error instanceof Error ? error.message : String(error));
  process.exitCode = 1;
});
