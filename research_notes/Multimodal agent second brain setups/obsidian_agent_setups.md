# Agents connected to Obsidian vaults and personal "second brain" note systems (focus: non-text files)

Research date: 2026-12-03. Sources are mostly READMEs, plugin listings, forum threads and practitioner blogs. Star counts and feature lists come from pages as fetched on this date and may change. Several search-engine summaries were used only to find pages. Where a claim rests on a summary rather than a fetched primary page, it is marked "(search snippet)".

## 1. Which concrete setups exist (2024-2026)?

### Takeaway
By late 2026 the ecosystem has split into four families:
- (a) A coding agent (Claude Code, Codex, OpenCode) run inside the vault folder, steered by a CLAUDE.md or AGENTS.md "schema" file. This is the dominant pattern after Karpathy's April 2026 "LLM Wiki" gist.
- (b) MCP servers that expose the vault to any agent. They either go through Obsidian's Local REST API plugin or read and write the files directly.
- (c) In-Obsidian chat/RAG plugins: Copilot, Smart Connections, Local GPT, Smart Second Brain, Khoj.
- (d) Standalone memory or knowledge apps that store Markdown Obsidian can open: Basic Memory, Khoj server, and Reor (now archived).

Real non-text handling is uncommon and usually bolted on: a vision MCP, an OCR plugin, or a Whisper transcription step.

### Cited Findings

**Karpathy "LLM Wiki" pattern (gist, April 4, 2026)**
- **Three layers.**
  - Immutable raw sources ("articles, papers, images, and data files"), which the LLM reads but never edits.
  - An LLM-owned wiki of summary, entity, concept and comparison pages.
  - A schema file (CLAUDE.md/AGENTS.md) that defines conventions.
  - Source: [Karpathy gist](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f)
- **Operations.**
  - Ingest: one source touches about 10-15 pages. Karpathy prefers ingesting one source at a time under supervision.
  - Query: answers can be filed back into the wiki.
  - Lint: finds contradictions, stale claims, orphans and missing cross-references.
  - Source: [Karpathy gist](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f)
- **index.md and log.md.**
  - `index.md` is a catalogue with one-line summaries that the LLM reads first. It is said to work at about 100 sources and hundreds of pages "without embedding infrastructure".
  - `log.md` is append-only with greppable `## [date] ingest | Title` prefixes.
  - `qmd` (local hybrid BM25/vector search with an MCP server) is suggested once the index stops being enough.
  - Source: [Karpathy gist](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f)
- **Images and web clips.**
  - Obsidian Web Clipper converts articles to Markdown, and a hotkey downloads their images to `raw/assets/`.
  - LLMs cannot read Markdown with inline images in one pass, so the LLM reads the text first and then views the referenced images separately. Karpathy calls this "clunky but works well enough".
  - Source: [Karpathy gist](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f)
- The X post came on April 2, 2026 and the gist on April 4. Many derivative repos and plugins followed: "LLM Wiki" and "Karpathy LLM Wiki" Obsidian plugins, and the `obsidian-llm-wiki` PyPI package. Sources: [ojitha write-up](https://ojitha.github.io/ai/2026/04/08/ObsidianMethod.html) (search snippet), [LLM Wiki plugin](https://community.obsidian.md/plugins/llm-wiki), [obsidian-llm-wiki PyPI](https://pypi.org/project/obsidian-llm-wiki/0.6.0/)

**claude-obsidian (AgriciDaniel), a Claude Code plugin built on the LLM Wiki pattern, about 16.9k stars**
- **Agents and writer.** Three read-only agents (`wiki-ingest`, `wiki-lint`, `verifier`). A single "transaction core" writer records a SHA-256 fingerprint of each target note, applies changes as one transaction, journals backups, and supports `transaction recover`. If the user edits a note mid-plan, the fingerprint mismatch stops the write. [GitHub](https://github.com/AgriciDaniel/claude-obsidian)
- **Non-text handling is honest and limited.**
  - Images: metadata, hash, size and dimensions only.
  - PDF/EPUB: metadata, hash and size, with "no built-in text extraction yet".
  - OCR: needs an external tool.
  - Web and YouTube: prepared as an approved plan and fetched by a separate runner.
  - Audio and video: no dedicated handling.
  - Source: [GitHub](https://github.com/AgriciDaniel/claude-obsidian)
- **Stated limits.** Native Windows refuses to write (WSL is required). Locking covers only cooperating local writers, not other devices or sync. It is "not a fact checker". [GitHub](https://github.com/AgriciDaniel/claude-obsidian)

**Claudesidian (heyitsnoah), a Claude Code + Obsidian starter kit**
- **Folders.** PARA folders `00_Inbox`, `01_Projects`, `02_Areas`, `03_Resources`, `04_Archive`, plus `05_Attachments` and `06_Metadata`.
- **Skills.** `inbox-processor`, `daily-review`, `weekly-synthesis`, `download-attachment`, `add-frontmatter`, `de-ai-ify`.
- **Attachment scripts.** `attachments:list`, `attachments:orphans`, `attachments:sizes`. Attachments should stay under 10 MB for Git.
- Source: [README](https://cdn.jsdelivr.net/gh/heyitsnoah/claudesidian@main/README.md)
- **Vision and documents.** An optional Google Gemini MCP server lets Claude Code view images directly, extract PDF text, bulk-process files, generate filenames from image content, and compare screenshots. Firecrawl scripts save web pages as Markdown. [README](https://cdn.jsdelivr.net/gh/heyitsnoah/claudesidian@main/README.md)

**Other Claude Code vault guides**
- Several guides recommend a dedicated attachments folder for "Images, PDFs, and media files that Claude Code can't process". They also recommend a `raw/` folder of original sources (articles, transcripts, PDFs) that Claude reads but never modifies. Source: [search snippet over dev.to/MindStudio guides](https://www.mindstudio.ai/blog/build-llm-wiki-knowledge-base-obsidian-claude-code)
- One documented inbox rule: for images, "describe the visual content… if handwritten notes or a whiteboard, transcribe". For PDFs, read the full document and extract the core topic. Source: (search snippet) [eugeniughelbur/obsidian-second-brain SKILL.md](https://raw.githubusercontent.com/eugeniughelbur/obsidian-second-brain/main/SKILL.md)

**Obsidian MCP servers**
- **Two architectures.**
  - REST-plugin servers (mcp-obsidian, cyanheads/obsidian-mcp-server, obsidian-mcp-tools) need Obsidian open with the Local REST API plugin on port 27124 (HTTPS) or 27123 (HTTP). Pros: a sanctioned API with auth. Cons: "SSL headaches, port conflicts".
  - Filesystem servers (mcpvault, obsidian-mcp) work with Obsidian closed.
  - Source: (search snippet) [dev.to comparison "eight servers, three architectures"](https://dev.to/grove_chatforest/obsidian-mcp-servers-eight-servers-three-architectures-no-official-blessing-gjn) (page returned 404 when fetched); [mcpservers.org Local REST API](https://mcpservers.org/servers/j-shelfwood/obsidian-local-rest-api-mcp)
- **mcpvault.** One-line `npx @bitbonsai/mcpvault@latest /path/to/vault`, BM25 search with reranking, and responses claimed to use 40-60% fewer tokens. (search snippet)
- **Maintenance.** obsidian-mcp-tools (about 641 stars) is "Seeking maintainers". mcp-obsidian (Markus) is the most-starred but marked stale since November 2024. The Local REST API plugin (about 3.1k stars) ships its own MCP server. (search snippet; sources disagree on weighting.)
- **Binary attachments.** I found no evidence that any of these servers turns images, PDFs or audio into usable content. They expose notes and files only. (Gap; see section 2.)
- **Sync-aware MCP bridges.**
  - obsidian-sync-mcp: runs against vault files or self-hosted LiveSync and can run in the cloud while the PC is off. Its example is a phone request: "What's in my daily note for today?"
  - TrewSync: exact-edit-only writes with undo.
  - Cloudflare R2DO Sync: optional MCP with writes off by default.
  - Sources: [obsidian-sync-mcp](https://github.com/es617/obsidian-sync-mcp), [TrewSync](https://community.obsidian.md/plugins/trew-sync), [R2DO Sync](https://community.obsidian.md/plugins/cloudflare-rdo-sync) (vendor claims, unverified)

**In-Obsidian plugins**
- **Copilot for Obsidian (logancyang).**
  - The late-2026 README describes Copilot Chat agent mode that "runs OpenCode (recommended), Claude Code, or Codex". It can inspect notes, use tools and create files across turns, with user-controlled permissions.
  - It also has Projects, Quick Chat, Quick Ask, and local "Miyo" search with on-device indexes.
  - Agent mode is desktop-only. Quick Chat, Commands and Quick Ask work on mobile.
  - The fetched README does not list image or PDF support.
  - Source: [README](https://raw.githubusercontent.com/logancyang/obsidian-copilot/HEAD/README.md)
  - An earlier README (v3.0.0) said "Image support… available to all users" plus Vault QA mode. Source: (search snippet) [jsdelivr README](https://cdn.jsdelivr.net/gh/logancyang/obsidian-copilot@master/README.md)
- **Obsidian Local GPT (pfrankov).**
  - Images: a separate vision provider analyses images embedded in notes (for example Ollama `llava`).
  - PDFs: RAG follows links, backlinks and PDF references, and caches PDF text.
  - It needs the AI Providers plugin.
  - Sources: [vision docs](https://www.mintlify.com/pfrankov/obsidian-local-gpt/features/vision-support), [intro](https://www.mintlify.com/pfrankov/obsidian-local-gpt/introduction)
- **Image to Markdown plugin.** Transcribes a note's embedded images and PDFs into editable Markdown with a local OpenAI-compatible vision model. [listing](https://community.obsidian.md/plugins/image-to-markdown)
- **Smart Connections (brianpetro).** Local embedding model for related notes and excerpts, plus opt-in Smart Chat. No confirmed image or PDF support; treat it as text-only for comparison. [listing](https://community.obsidian.md/plugins/smart-connections), [README](https://cdn.jsdelivr.net/gh/brianpetro/obsidian-smart-connections@main/README.md)
- **Smart Second Brain (S2B).** Local-first RAG chat over notes via Ollama, OpenAI or Anthropic, with topic grouping. No image or PDF input found, so it appears text-only. [listing](https://community.obsidian.md/plugins/smart-second-brain), [README](https://github.com/your-papa/obsidian-Smart2Brain/blob/main/README.md)
- **Smaller multimodal plugins (listings only, unverified):**
  - Copilot Personal: PDF processing with unpdf and embedded image extraction, $4.99/mo Pro, about 16 stars. [listing](https://community.obsidian.md/plugins/copilot-personal)
  - Brainiac Wizard: scanned PDFs. [listing](https://community.obsidian.md/plugins/brainiac-wizard)
  - Gladdis: images sent through wikilinks. [listing](https://community.obsidian.md/plugins/gladdis)

**Standalone systems that write Markdown or index vaults**
- **Khoj.**
  - Formats: PDFs, Markdown, Notion, Word, org-mode and images.
  - Voice: talk out loud and play back messages.
  - Clients: browser, Obsidian, Emacs, desktop, phone and WhatsApp.
  - Also offers custom agents and scheduled "automations".
  - AGPL-3.0 and self-hostable with Docker. About 38.3k stars and about 5,180 commits, not archived.
  - Sources: [GitHub](https://github.com/khoj-ai/khoj), [Obsidian plugin](https://community.obsidian.md/plugins/khoj)
  - Self-hosting uses Postgres with pgvector and takes about 30 min with Docker Compose (third-party review, unverified). [dev.to review](https://dev.to/jovan_chan_9500711396d4e6/khoj-review-2026-your-self-hosted-ai-second-brain-28mi)
- **Basic Memory.**
  - Storage: Markdown entities with categorized "Observations" and wikilink "Relations", frontmatter, and a local SQLite index.
  - Tools: MCP tools `bm_write`, `bm_read`, `bm_edit`, `bm_move`, `bm_search`, `bm_context` and others.
  - Obsidian: point it at the folder for graph view and backlinks.
  - No image or PDF support is described, so it is text-only.
  - The hosted cloud version ($19/mo and up) adds web and mobile access and snapshots. Mobile is unavailable for the local install.
  - Sources: [README](https://raw.githubusercontent.com/basicmachines-co/basic-memory/main/README.md), [Obsidian integration docs](https://docs.basicmemory.com/integrations/obsidian)
- **Reor.** A local-AI Markdown notes app (Ollama) with auto-linking and semantic search. "Archived by the owner on Mar 7, 2026", read-only, with a frontmatter parsing caveat. [GitHub](https://github.com/reorproject/reor)
- **Other forum mentions.** The iwe CLI (read-only property queries), Hermes skills with K-Plex for ingest, and Bases for property views. [Obsidian forum](https://forum.obsidian.md/t/how-to-better-use-llm-on-top-of-obsidian/121627.md)

### Inferences
- The most-starred late-2026 setups (claude-obsidian, Claudesidian, Karpathy derivatives) treat binaries as opaque files with metadata. Usable non-text content comes from an extra component: a Gemini vision MCP, a local vision LLM plugin, OCR plugins or Whisper.
- Few projects offer an all-in-one multimodal index across images, PDFs and voice plus an Obsidian client and phone clients. Khoj is the most prominent one found here.
- HUB's "Knowledge AI librarian" is functionally close to the LLM Wiki ingest/lint loop with a schema file. claude-obsidian's single-writer and fingerprint design is a concrete reference for safe concurrent edits.

### Gaps
- I could not verify Tiago Forte or "Nate"-style AI PARA workflows from primary sources in this pass. Claudesidian is the only PARA-structured agent kit confirmed.
- No primary confirmation of Text Generator plugin features. Its multimodal status was not checked.
- MCP server star counts and features come from a comparison article I could not open (404) and from directory snippets.

## 2. Vault structure and how attachments become usable

### Takeaway
The common structure has four parts:
- An inbox or raw folder for unprocessed inputs.
- An immutable sources/attachments folder.
- An LLM-maintained layer of summary, entity and concept notes, or PARA folders.
- A schema/instructions file, with an index and log or daily notes.

Attachments become usable mainly through derived Markdown: OCR text, image descriptions, Whisper transcripts and clipped Markdown. Vision models reading the files directly is rarer and is described as clunky.

### Cited Findings
- **Karpathy.** `raw/` (immutable) with `raw/assets/` for downloaded images, an LLM wiki, CLAUDE.md/AGENTS.md, `index.md` and `log.md`. Dataview over frontmatter, Marp for slides, and Git for history. [gist](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f)
- **Claudesidian.** PARA numbering plus `05_Attachments` (subdivided into Images, PDFs and Data per one summary), a `download-attachment` skill, and orphan detection for attachments. Sources: [README](https://cdn.jsdelivr.net/gh/heyitsnoah/claudesidian@main/README.md); subfolder detail is a (search snippet) from [algolia docsearch](https://docsearch.algolia.com/mcp/docs/repo/heyitsnoah/claudesidian)
- **claude-obsidian.** Sources land in `inbox/`. Every change is a plan that is applied only with the plan's hash. Images and PDFs get hash, size and dimension metadata only. [GitHub](https://github.com/AgriciDaniel/claude-obsidian)
- **Screenshot sidecar notes.** The Vision Recall plugin generates notes from screenshots using OCR plus vision analysis, with links both ways between the note and the screenshot. This is the closest documented sidecar-note pattern. [listing](https://community.obsidian.md/plugins/vision-recall)
- **OCR and vision plugins.**
  - AI Image OCR: Gemini, OpenAI or Ollama. [listing](https://community.obsidian.md/plugins/ai-image-ocr)
  - Tahoe OCR: macOS text recognition, no AI API. [listing](https://community.obsidian.md/plugins/tahoe-ocr)
  - TEGAKI: sends images to Google or Anthropic. [listing](https://community.obsidian.md/plugins/tegaki)
  - Image Captions: inline captions. Source: (search snippet)
  - Image to Markdown: local vision LLM. [listing](https://community.obsidian.md/plugins/image-to-markdown)
- **PDFs as RAG context.** Local GPT caches extracted PDF text and follows PDF links and backlinks. [docs](https://www.mintlify.com/pfrankov/obsidian-local-gpt/introduction)
- **Video and YouTube.** A MindStudio guide uses a script that extracts YouTube transcripts into per-type source folders before Claude Code synthesizes them. Source: (search snippet) [MindStudio](https://www.mindstudio.ai/blog/build-llm-wiki-knowledge-base-obsidian-claude-code). claude-obsidian prepares YouTube fetches as approved plans. [GitHub](https://github.com/AgriciDaniel/claude-obsidian)
- **Frontmatter practice.** Practitioners recommend minimal frontmatter (`type`, `status`, `date`, `supersedes`, `source`). `status` (active or superseded) matters most so the LLM does not treat old decisions as current. Links in list properties must be quoted. Backlinks from meeting notes to projects can replace hand-made MOCs. [Obsidian forum, Nov 2026](https://forum.obsidian.md/t/how-to-better-use-llm-on-top-of-obsidian/121627.md)
- **Without heavy frontmatter.** One user runs Claude Code daily on a vault of about 3,900 files. They put a CLAUDE.md in each main folder, keep one home note per fact, and move superseded notes to `_Archive`. [Obsidian forum](https://forum.obsidian.md/t/how-to-better-use-llm-on-top-of-obsidian/121627.md)
- **Basic Memory note format.** Observations as `- [category] fact` and Relations as wikilinks, indexed in SQLite. [README](https://raw.githubusercontent.com/basicmachines-co/basic-memory/main/README.md)

### Inferences
- The recurring durable artefact for any non-text file is a Markdown companion, whether OCR text, a caption, a transcript or a summary note, that links back to the binary. Agents then work on the text. HUB's attachment model would fit this convention.
- Separating "raw/immutable" from "LLM-owned" is the main defence against an agent damaging original captures.

### Gaps
- No source reported OCR or caption accuracy figures for vault workflows.
- I found no documented end-to-end handling of long-form video (frames plus transcript) inside a vault, beyond YouTube transcript extraction.

## 3. What works well vs what fails in practice

### Takeaway
What works:
- Index-first navigation at small scale.
- Supervised one-at-a-time ingest.
- Status fields.
- Git history.
- Local transcription.
- Cheap single-shot nightly runs.

What fails:
- Context blending and degraded answers above about 80-100 articles without retrieval.
- Over-confident summaries that drop caveats.
- Concept-note explosion and duplicate entities.
- Token cost with top-tier models.
- Hallucinated backlinks.
- Two sync systems fighting over one vault.
- Privacy leakage through mirrors.

### Cited Findings
- **Scale failure.** The wiki broke at about 80 articles: Claude "blended" `[[react-pattern]]` and `[[cot-overview]]` into a hybrid no source contained.
  - Reported load: about 25k tokens for 50 articles (good), about 50k for 100 (degrading), 100k+ for 200+ (unreliable). RAG over the top 5 chunks used about 2.5k tokens, with "excellent" answers.
  - The fix was ChromaDB with heading-level chunks and a Claude Code PostToolUse hook that re-indexes on Write/Edit.
  - Source: [dev.to, zaferdace](https://dev.to/zaferdace/karpathys-obsidian-wiki-broke-at-100-articles-rag-fixed-it-4d4h)
- **Gist commenter benchmark (unverified).** A compiled wiki alone scored 0.64 against 0.88 for retrieval on precise questions, because summaries dropped specific figures. The commenter found the wiki best used as a map alongside retrieval. [gist comments](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f)
- **Academic critique (July 2026).**
  - The wiki "lacked caution and overstated the source" and dropped the assumptions and caveats.
  - Two papers produced about 120 entity and concept notes, some useless (for example "Flatbed scanner"), at about $5 with Sonnet.
  - The author argues that bookkeeping isn't the hard part of research.
  - Source: [Effortless Academic](https://effortlessacademic.com/andrej-karpathys-llm-wiki-doesnt-work-for-academics/)
- **Token cost anecdote.** "Token cost was crazy ($100+)" when mapping files with Opus. [Skool post](https://www.skool.com/ai-automation-society/obsidian-2nd-brain-and-rag-lessons-learned) (search snippet)
- **Low-cost counterexample.** A nightly 12-phase `claude --print --max-turns 1` run costs about $0.04 per day. [dev.to vault-os](https://dev.to/sabahattink/how-i-automated-my-obsidian-vault-with-claude-it-now-works-the-night-shift-3gjl)
- **Lint coverage.** LLM Wiki plugin lint checks orphans, broken links, stale or low-confidence pages, duplicate entities and missing frontmatter. These failure classes are frequent enough to warrant built-in checks. [LLM Wiki plugin](https://community.obsidian.md/plugins/llm-wiki)
- **Hallucinated backlinks.** One guide's mitigation is to accept AI-proposed backlinks only with a textual justification checked against source snippets. Source: (search snippet; source page not fetched). A forum user similarly asks the model "which notes, and why", because "the why filters out random cross-links". [Obsidian forum](https://forum.obsidian.md/t/how-to-better-use-llm-on-top-of-obsidian/121627.md)
- **Superseded content.** Without a status field, LLMs treat old decisions with the same confidence as new ones. [Obsidian forum](https://forum.obsidian.md/t/how-to-better-use-llm-on-top-of-obsidian/121627.md)
- **Failure isolation.** A monolithic nightly job stops every later phase when one phase fails. The author proposes a queue-based design. Whisper mishears proper nouns and mixed-language (Turkish/Azerbaijani) speech, though "meaning usually survives". [dev.to vault-os](https://dev.to/sabahattink/how-i-automated-my-obsidian-vault-with-claude-it-now-works-the-night-shift-3gjl)
- **Concurrent edits.** claude-obsidian stops on fingerprint mismatch. It warns that locking does not cover other devices or sync, and recommends backups when syncing Canvas or Base files. [GitHub](https://github.com/AgriciDaniel/claude-obsidian)
- **Embeddings bridge.** One developer reports that Smart Connections embeddings worked but bridging them to Claude Code via MCP was the hard part (single anecdote). Source: (search snippet)
- **Maintenance overhead.** A long-time user argues that the cost of maintaining an LLM-wiki can exceed its benefit. [martinlwx blog](https://martinlwx.github.io/en/a-taste-of-llm-wiki/) (search snippet)

### Inferences
- The evidence converges on a hybrid: an LLM-curated map (index, MOCs, entity notes) plus retrieval over the raw sources, so precise facts are read from the originals. A compiled summary alone loses figures and caveats.
- Over-generation of concept notes is a cost and quality risk. Caps such as "fewer concepts", a cheaper model for ingest, and duplicate-entity lint are the reported mitigations.

### Gaps
- No Reddit threads came up in searches. Reddit-specific reports were not captured.
- No quantitative link-rot data was found.

## 4. Phone and mobile capture setups

### Takeaway
Mobile capture is almost always a thin front end feeding a desktop or server agent: a Telegram bot, an iOS Shortcut posting to an endpoint, Voice Memos through iCloud to whisper.cpp, or a Git-syncing voice app. Phones rarely run the agent. The Claude iOS app cannot reach a local vault directly. Practitioners use one-way mirrors, Git remotes, VPS mirrors, or cloud-deployed MCP servers.

### Cited Findings
- **vault-os.**
  - Capture: a Telegram bot takes text, URLs and voice. Hashtags route content to daily-note sections, with Turkish and Azerbaijani aliases (`fikir`, `sinyal`).
  - Voice: Telegram OGG is converted by ffmpeg and transcribed by local whisper.cpp. The `ggml-small` model takes about 4 s for a 30 s memo; `medium` is better for multilingual speech.
  - Agent: a nightly 23:00 Claude pass writes a Morning Brief and an Evening Review into daily notes.
  - Photos are not handled. An iOS Shortcut posting audio to `POST /capture` is on the roadmap.
  - Source: [dev.to](https://dev.to/sabahattink/how-i-automated-my-obsidian-vault-with-claude-it-now-works-the-night-shift-3gjl)
- **Memnon.** iPhone mic, then iCloud sync, then whisper.cpp, then OpenAI or Ollama, then an Obsidian note, with an optional TypeScript MCP server. A Shortcut saves recordings directly to `Voice Inbox/raw`. [GitHub](https://github.com/eitanfire/memnon) (via search snippet)
- **n8n template.** An iOS Shortcut sends meeting audio from Voice Memos with Apple on-device transcription to a webhook, followed by optional summarization into Obsidian. [n8n](https://n8n.io/workflows/10482-submit-ios-meeting-notes-to-obsidian-using-local-ai-transcription/)
- **Plugins and apps with mobile voice capture.**
  - Quick Voice Note: a Shortcut opens Obsidian to record. Stopping saves the audio and appends a transcribed, timestamped entry to the daily note. [listing](https://community.obsidian.md/plugins/quick-voice-note)
  - Voice MD: OpenAI transcription, triggered by a URL action. [listing](https://community.obsidian.md/plugins/voice-md)
  - Voice Scribe: on-device Whisper. [listing](https://community.obsidian.md/plugins/voice-scribe)
  - Whisper plugin: URL actions for Shortcuts. [listing](https://community.obsidian.md/plugins/whisper)
  - Voice Inbox for Obsidian: an iPhone app that syncs to the vault with Git. [App Store](https://apps.apple.com/us/app/voice-inbox/id6452678291)
  - These descriptions come from search snippets of the listings.
- **Claudesidian on mobile.** There is no app. The recommended setup is a server or VPS holding the vault, reached over Tailscale with Termius SSH from the phone to run Claude Code remotely. [README](https://cdn.jsdelivr.net/gh/heyitsnoah/claudesidian@main/README.md)
- **Claude iOS cannot reach a local vault (forum, Aug-Nov 2026).**
  - Google Drive alongside Obsidian Sync caused "ping-pong" duplicates and reverted edits.
  - The advice: keep Obsidian Sync as the only writer, mirror one way with `rsync --delete` every 15 minutes, excluding `.obsidian/`, `.trash/` and `.git/` (silent `data.json` conflicts), and let the AI write only to `_inbox/`.
  - Alternatives: a private Git remote with a VPS mirror and timestamped auto-commits.
  - Privacy warning: mirrors upload private notes unless an allowlist is used.
  - Source: [Obsidian forum](https://forum.obsidian.md/t/best-practices-for-using-a-vault-across-devices-and-keeping-it-accessible-to-claude/117819)
- **Sync background.**
  - Obsidian Sync merges conflicts with diff-match-patch, and conflict handling is configurable from 1.9.7. [Obsidian help](https://help.obsidian.md/Obsidian+Sync/Troubleshoot+Obsidian+Sync) (search snippet)
  - iCloud conflicts can go undetected by Obsidian. [forum](https://forum.obsidian.md/t/understanding-icloud-sync-issues/78186) (search snippet)
  - A practitioner lost a client note to iCloud conflicts. [dev.to](https://dev.to/riversea/i-lost-a-client-note-to-icloud-sync-conflicts-heres-the-obsidian-mobile-workflow-i-rebuilt-after-4ehm) (title only)
- **Products with direct phone clients.**
  - Khoj has phone and WhatsApp clients with voice. [GitHub](https://github.com/khoj-ai/khoj)
  - Basic Memory Cloud offers mobile access; the local install does not. [README](https://raw.githubusercontent.com/basicmachines-co/basic-memory/main/README.md)
  - Copilot Quick Chat, Commands and Quick Ask work in Obsidian mobile, but agent mode is desktop-only. [README](https://raw.githubusercontent.com/logancyang/obsidian-copilot/HEAD/README.md)
  - obsidian-sync-mcp targets phone queries against a cloud-deployed vault. [GitHub](https://github.com/es617/obsidian-sync-mcp)

### Inferences
- HUB's architecture matches the dominant practitioner pattern: phone capture to a server-side agent, with the vault on the PC and a single writer. The reported pitfalls to design against are:
  - Multiple writers or sync layers on one vault.
  - Monolithic batch jobs.
  - Mixed-language transcription errors.
  - Unreviewed private-note exposure.
- Photo and screenshot capture from phone straight into an agent-processed vault is rarely documented. Most mobile pipelines are voice or text only.

### Gaps
- I found no documented share-sheet pipeline (iOS share of a photo or PDF into the vault, then vision/OCR, then a linked note) with practitioner results.
- I did not verify whether the Claude or ChatGPT mobile apps can use remote MCP servers to reach a vault. Only third-party claims were found.
