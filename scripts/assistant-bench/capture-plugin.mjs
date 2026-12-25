/** Runs inside an isolated copy of the HUB host and saves what a model would get. Started by capture.mjs. */
import {writeFileSync} from "node:fs";
export const name = "assistant-bench-capture";
export const inject = ["agents", "sessionController", "systemPrompt", "tools", "hubCharacters", "llm"];
const out = process.env.CAPTURE_OUT, log = line => writeFileSync(out + "/capture.log", line + "\n", {flag: "a"});
const wait = ms => new Promise(resolve => setTimeout(resolve, ms));

export function apply(ctx) {
  void (async () => {
    try {
      const characters = ctx.hubCharacters; await characters.ready; await wait(6000);
      const dump = async (label, agent) => {
        const a = await agent.ctx.systemPrompt.assemble({agent, scope: agent});
        writeFileSync(`${out}/${label}.json`, JSON.stringify({variables: a.variables, contexts: a.contexts, sections: a.sections.map(s => ({name: s.name, text: s.text})), tools: a.tools}, null, 1));
        log(`${label}: ${a.sections.reduce((n, s) => n + (s.text ?? "").length, 0)} characters in sections, ${a.tools.length} tools, ${JSON.stringify(a.tools).length} characters`);
      };
      const open = async () => { const {sessionId} = await ctx.sessionController.create({}); return ctx.agents.get(sessionId); };
      let requests = 0;
      ctx.on("llm/stream", (options, next) => {
        const {signal: _signal, ...input} = options;
        writeFileSync(`${out}/request-${String(++requests).padStart(2, "0")}.json`, JSON.stringify(input, null, 1));
        return next();
      }, {global: true});
      const step = async (label, run) => { try { await run(); } catch (error) { log(`${label} failed: ${error.stack ?? error}`); } };

      const chat = await open(); await dump("chat", chat);
      await step("messages", async () => {
        for (const text of ["Good morning.", "And what about tomorrow?"]) {
          await ctx.sessionController.prompt({sessionId: chat.id, requestId: "capture-" + Math.random().toString(36).slice(2), content: [{type: "text", text}]}, new AbortController().signal);
          for (let i = 0; i < 120; i++) { await wait(500); if (chat.status === "idle") break; }
        }
      });
      await step("project", async () => {
        const agent = await open(), projects = characters.projects;
        const state = await projects.change({action: "create", name: "Workbench", instructions: "Give every measurement in millimetres."});
        const id = state.projects[0].id;
        await projects.change({action: "note", id, content: "# Workbench\n\n- Wood: walnut, 45 mm top\n- Finish: hardwax oil\n- Open: vise position\n"});
        await projects.change({action: "add", id, sessionId: agent.id}); await dump("project", agent);
      });
      await step("voice", async () => { const agent = await open(), lease = await characters.beginVoice(agent, await characters.voiceProfile()); await dump("voice", agent); lease.release(); });
      await step("unrestricted", async () => {
        const s = characters.store.snapshot(); if (!s.unrestrictedId) return;
        const agent = await open(); await characters.selectFromUI({action: "select", revision: s.revision, id: s.unrestrictedId, sessionId: agent.id}); await dump("unrestricted", agent);
      });
    } catch (error) { log("failed: " + (error.stack ?? error)); }
    log("DONE");
  })();
}
