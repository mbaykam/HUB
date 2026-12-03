# Knowledge AI curation layers ("librarian" designs) for personal knowledge bases and agent memory

Research date: 2026-12-03. About 17 tool calls. Most benchmark numbers are vendor- or author-reported. Independent replications are flagged where found.

## Which systems do continuous curation, and what are the main designs?

### Takeaway
There are four main design families. (1) **Fact-extraction stores with LLM write-time operations**: Mem0 (ADD/UPDATE/DELETE/NOOP in 2025, ADD-only plus entity linking in its newer algorithm). (2) **Temporal knowledge graphs**: Zep/Graphiti, Mem0g, Cognee. (3) **Self-organizing note networks**: A-MEM (Zettelkasten notes plus LLM "memory evolution") and the Karpathy "LLM wiki", where the model owns Markdown pages, an index and a log. (4) **Background "sleep-time" consolidation agents** that rewrite memory blocks: Letta. Consumer tools such as Recall add auto-tagging and auto-linking but publish little about their internals.

### Cited Findings
**Karpathy "LLM wiki" (Apr 2026; pattern, not a product; local Markdown plus Obsidian)**
- The gist was created Apr 4, 2026. It describes three layers: immutable **raw sources** (articles, papers, images, data files) that the LLM reads but never edits; an LLM-owned **wiki** of Markdown summary, entity, concept and comparison pages plus an overview; and a **schema** file (CLAUDE.md or AGENTS.md) that sets conventions and workflows. — [Karpathy gist](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f)
- It defines three operations. **Ingest**: read a source, discuss the takeaways, write a summary page, update the index, revise related entity and concept pages, and append to the log. One source may touch 10-15 pages, and the author prefers one source at a time under close supervision. **Query**: read the index, answer with citations, and file useful answers back into the wiki as new pages. **Lint**: a periodic health check for contradictions, stale or superseded claims, orphan pages, missing concept pages, missing cross-references and data gaps. — [Karpathy gist](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f)
- `index.md` is a catalog with a link and a one-line summary per page, and the LLM reads it first. That replaces embedding retrieval "at moderate scale". `log.md` is append-only with parseable prefixes. Git supplies version history and undo. — [Karpathy gist](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f)
- Known limitation: the index file stops being enough as the wiki grows. Community write-ups suggest a hybrid BM25/vector search over the Markdown, such as `qmd`. — [summary of gist and community write-ups via search](https://www.analyticsvidhya.com/blog/2026/04/llm-wiki-by-andrej-karpathy/); [community stack](https://github.com/ScrapingArt/Karpathy-LLM-Wiki-Stack)

**A-MEM: Agentic Memory (arXiv 2502.12110, 2025; open source, runs locally with small models)**
- Each note stores the original content, a timestamp, LLM-generated keywords, tags and a contextual description, an embedding (all-MiniLM-L6-v2 in the experiments) and links. — [A-MEM paper v9](https://arxiv.org/html/2502.12110v9)
- **Link generation**: cosine top-k (default k=10) candidates go to an LLM, which decides which links to create. **Memory evolution**: for each neighbor, the LLM can rewrite that note's context and tags in light of the new note, and the updated version replaces the original. — [A-MEM paper](https://arxiv.org/html/2502.12110v9)
- The authors limit it to text: "Multimodal inputs such as images or audio are left to future work." Organization quality depends on the LLM. — [A-MEM paper](https://arxiv.org/html/2502.12110v9)

**Mem0 (arXiv 2504.19413, Apr 2025; Apache open source plus a hosted platform)**
- Extraction runs on each new message pair, with a rolling conversation summary (refreshed asynchronously) and the last 10 messages as context. For each candidate fact it retrieves the top 10 similar memories, and the LLM chooses ADD, UPDATE (only if the new fact carries more information), DELETE (the memory is contradicted) or NOOP through a tool call. — [Mem0 paper](https://arxiv.org/html/2504.19413v1)
- **Mem0g** (graph variant) stores entity nodes and labeled relation edges, matches nodes with a similarity threshold, and has an LLM conflict resolver mark obsolete relations **invalid rather than deleting them**. — [Mem0 paper](https://arxiv.org/html/2504.19413v1)
- **Newer Mem0 algorithm** (docs, undated): extraction is **ADD-only**, and the docs say "Nothing is overwritten or deleted." An entity-linking layer connects memories that share entities. A separate temporal pass at write time adds time metadata that counts as a retrieval signal, not a filter. Retrieval fuses semantic, BM25, entity and temporal scores, and storage is split across vector, graph and SQL stores. — [Mem0 memory evaluation docs](https://docs.mem0.ai/core-concepts/memory-evaluation.md)

**Zep / Graphiti (arXiv 2501.13956, Jan 2025; Graphiti is open source on Neo4j and similar stores; Zep is cloud)**
- The graph has three subgraphs: **episodes** (raw messages, text or JSON stored without loss, so every extracted fact keeps a pointer to its source), a **semantic entity** graph, and **communities** (clusters of connected entities with summaries). — [Zep paper](https://arxiv.org/html/2501.13956v1)
- Each message is extracted with the previous 4 messages as context, plus a Reflexion-style reflection step to reduce hallucination. Entity resolution embeds names (BGE-m3), searches by cosine and full text over names and summaries, and lets an LLM decide on duplicates and merge names and summaries. Writes use **predefined Cypher templates, not LLM-written queries**, so the schema stays consistent. Edge deduplication only compares edges between the same entity pair. — [Zep paper](https://arxiv.org/html/2501.13956v1)
- Communities use incremental **label propagation**. The paper admits the clusters drift from a full recomputation, so periodic refreshes are required. — [Zep paper](https://arxiv.org/html/2501.13956v1)

**Letta (formerly MemGPT; open source plus cloud)**
- **Sleep-time agents** share memory blocks with the primary agent and rewrite them asynchronously in the background, so conversation latency is not affected. Letta suggests a stronger model for the sleep-time agent because it is less latency-bound. The docs mark the feature "experimental". — [Letta docs](https://docs.letta.com/guides/agents/architectures/sleeptime/index.md); [Letta sleep-time compute blog, Apr 21 2025](https://letta.com/blog/sleep-time-compute)
- `memory_rethink` replaces a whole block. Community guidance uses it when blocks grow "bloated or disorganized". Blocks are persisted in a database with IDs and can be shared across agents. — [Letta forum guide](https://forum.letta.com/t/sleeptime-agents-for-memory-consolidation-best-practices-guide/154); [Letta memory blocks blog](https://letta.com/blog/memory-blocks)

**Cognee (open source, self-hostable)**
- The pipeline is add → cognify (build the graph; `temporal_cognify` extracts timestamped events) → memify (post-process the existing graph). A third-party review says memify's current defaults are simpler than the advertised pruning, reweighting and strengthening. — [Cognee review (zby commonplace)](https://zby.github.io/commonplace/sources/cognee-knowledge-engine)

**Basic Memory (Basic Machines; AGPL, local-first, with an optional cloud)**
- Knowledge lives as Markdown files: files are entities, and relations are list items of the form `relation_type [[WikiLink]] (context)`. A sync engine watches the folder and keeps the files and a graph index in two-way sync. It exposes MCP tools and `memory://` URLs, and the folder can be opened directly in Obsidian. — [Basic Memory README](https://raw.githubusercontent.com/basicmachines-co/basic-memory/main/README.md); [docs: knowledge graph](https://www.mintlify.com/basicmachines-co/basic-memory/concepts/knowledge-graph)

**HippoRAG 2 (ICML 2025; open source)**
- Builds an OpenIE triple graph and retrieves with Personalized PageRank. Passages are integrated into the graph, and an LLM filters triples before seeding. The authors report +7% on associative-memory tasks over the best embedding model and no loss on simple factual QA. They frame it as "non-parametric continual learning". — [HippoRAG 2 paper](https://arxiv.org/html/2502.14802)

**Consumer apps**
- **Recall** (recall.it, cloud): auto-tagging, auto-extracted keywords and wiki-style links connect cards into a graph. "Augmented browsing" highlights words from your knowledge base on web pages, and that part runs locally. Recall 2.0 (Apr 14, 2026) added Q&A over your own knowledge, the web or both (ChatGPT, Claude or Gemini) and spaced-repetition quizzes. Reviewers mention feature overload. — [BusinessWire Recall 2.0](https://www.businesswire.com/news/home/20260414036848/en/); [Recall docs llms.txt](https://docs.recall.it/llms.txt); [aisotools review](https://aisotools.com/blog/recall-ai-review-2026)

### Inferences
- HUB's Knowledge AI (an Obsidian vault, domain filing, links with evidence quotes, memory extraction, attachments) is closest to a **Karpathy LLM wiki crossed with A-MEM**. It is a Markdown-first wiki whose links an LLM decides from nearest-neighbor candidates. Graphiti contributes two pieces this family usually lacks: an immutable episode layer plus pointers from facts to sources, and deterministic, template-based writes.
- Two families have converged: Mem0g, Graphiti and the newer Mem0 all **keep old facts and mark or score them**, instead of deleting them.

### Gaps
- I did not research Notion AI, Mem.ai, Reflect, Tana, Capacities, Heptabase, NotebookLM, LangMem internals, MemoryOS internals or personal GraphRAG setups in depth, and found no reliable primary sources for them within the budget. Searches returned nothing substantive on Mem.ai's or Heptabase's 2026 AI curation.
- Recall's dedup and merge logic is not documented publicly.

## How do they structure knowledge?

### Takeaway
The structures in use are: flat atomic facts (Mem0); bi-temporal entity/relation graphs over raw episodes, with community summaries (Zep/Graphiti); Zettelkasten notes with LLM-written tags, context and links (A-MEM); entity, concept, summary and overview pages plus an index (LLM wiki); Markdown entities with typed wikilink relations (Basic Memory); and core memory blocks plus archival storage (Letta). Mixing episodic and semantic layers is common. Topic hierarchies or maps of content (MOCs) appear only as index or community-summary layers.

### Cited Findings
- Zep separates the episodic layer (raw episodes) from the semantic layer (entities and facts) and adds community summaries as a topic layer. Facts can attach to several entities (hyper-edges). — [Zep paper](https://arxiv.org/html/2501.13956v1)
- The LLM wiki's `index.md` is organized "by category" with one-line summaries. It acts as a machine-maintained map of content. — [Karpathy gist](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f)
- A-MEM attaches LLM keywords, tags and context to each atomic note. Its links are free-form, with no fixed taxonomy. — [A-MEM paper](https://arxiv.org/html/2502.12110v9)
- Basic Memory uses typed relations (`relation_type [[Target]]`) in plain Markdown. — [Basic Memory README](https://raw.githubusercontent.com/basicmachines-co/basic-memory/main/README.md)
- The newer Mem0 keeps a vector store, an entity graph and SQL side by side. — [Mem0 docs](https://docs.mem0.ai/core-concepts/memory-evaluation.md)

### Inferences
- Typed relations (Basic Memory, Graphiti), as opposed to untyped wikilinks, let a librarian dedupe edges by entity pair (Graphiti's trick) and let lint checks reason about contradictions.

### Gaps
- I found no benchmark that compares domain hierarchies or MOCs with flat or graph organization for personal knowledge bases.

## How do they handle updates, contradictions, provenance, review and undo?

### Takeaway
Supersession is moving from **delete** (Mem0 2025's DELETE) to **invalidate or timestamp** (Graphiti's t_invalid, Mem0g's invalid mark, the new Mem0's ADD-only with temporal scoring). Provenance is strongest where raw sources are kept immutably (Graphiti episodes, the LLM wiki's raw/ folder). Human review and undo come mostly from Git plus logs (LLM wiki) or human-supervised ingest. None of the agent-memory frameworks reviewed documents a built-in approval queue.

### Cited Findings
- Graphiti is **bi-temporal**: validity time (t_valid, t_invalid) and ingestion time (t'_created, t'_expired). The LLM resolves relative dates against the message timestamp. When a new edge conflicts, the old edge's t_invalid is set to the new edge's t_valid, and **new information wins**. — [Zep paper](https://arxiv.org/html/2501.13956v1)
- Mem0g marks obsolete relations invalid instead of deleting them. Base Mem0 (2025) did DELETE contradicted memories. — [Mem0 paper](https://arxiv.org/html/2504.19413v1)
- The new Mem0 overwrites nothing. Time metadata is an additive retrieval signal that does not filter out candidates. — [Mem0 docs](https://docs.mem0.ai/core-concepts/memory-evaluation.md)
- In the LLM wiki, ingest notes conflicts and lint looks for contradictions and superseded claims. Git provides history and undo, the log records every operation, and answers cite wiki pages. — [Karpathy gist](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f)
- A-MEM's memory evolution **overwrites** neighbors' context and tags in place. The paper describes no versioning. — [A-MEM paper](https://arxiv.org/html/2502.12110v9)
- MemoryAgentBench (ICLR 2026) tests "selective forgetting" or conflict resolution with FactConsolidation, where later facts contradict earlier ones. The authors report that existing memory agents still struggle with it and that explicit overwrite-policy prompts help only marginally. — [MemoryAgentBench](https://arxiv.org/html/2507.05257v3). A 2026 critique argues the split mostly tests last-write state tracking: a frozen last-write resolver is a strong reference point. — [arXiv 2610.09193](https://arxiv.org/pdf/2610.09193)

### Inferences
- A-MEM-style in-place rewriting of neighbors is the main **drift risk** for a librarian. Each new note can silently rewrite old notes' summaries. HUB's evidence quotes plus Git or the vault history are the right counterweight, and keeping an append-only log, as the LLM wiki does, makes rewrites auditable.
- A simple "latest valid state wins" rule (bi-temporal invalidation) is both what Graphiti does and what the benchmarks reward.

### Gaps
- I found no published undo UI or human-approval flow for Mem0, Zep or Cognee, and no numbers on how often LLM merge decisions are wrong.

## How do they handle non-text inputs (images, PDFs, audio, video, screenshots)?

### Takeaway
Nearly all production memory frameworks **convert media to text** (captions, OCR, transcripts) and keep that text. 2026 multimodal-memory benchmarks show this loses fine-grained evidence such as instance identity, small text and exact attributes. The best-performing pattern reported is **text surrogates at index time plus fetching the raw original on demand**, with a structured, recency-aware state.

### Cited Findings
- **Mem0** accepts images (JPG/PNG by URL or base64, with `enable_vision=True` in open source) and documents (MDX, TXT, PDF by URL). It extracts text and details into memories. Multimodal input cannot be combined with `infer=False`. — [Mem0 multimodal docs](https://docs.mem0.ai/platform/features/multimodal-support). The TeleMem paper says Mem0 "reduces visual inputs to captions" and stays text-only. — [TeleMem arXiv 2601.06037](https://arxiv.org/pdf/2601.06037)
- **Cognee** turns audio and images into text before cognify. Images get an extraction-focused prompt, and one setting falls back to a short caption. — [Cognee multimedia docs](https://docs.cognee.ai/guides/multimedia-audio-image-processing.md)
- **A-MEM**: text only. — [A-MEM paper](https://arxiv.org/html/2502.12110v9)
- **LLM wiki**: images are downloaded locally so links don't rot. The LLM reads the text first and then views referenced images separately. PDFs appear only as a raw source type. — [Karpathy gist](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f)
- **M3Exam** (Jun 2026): 239 multi-session conversations, 5,150 questions, 34.9% cross-modal. Overall scores on a Qwen-2.5-VL-7B backbone: Mem0 without vision 0.341, Mem0 with vision 0.397, A-Mem 0.345, MemoryOS 0.347, MIRIX 0.456, RAG-Anything 0.448, MemVerse 0.448, and their M3Proctor 0.484. The **base model with no memory scored 0.418**, so text-only memory systems scored below no memory. — [M3Exam](https://arxiv.org/html/2606.07402v1)
- **M3Proctor's design**: each chunk gets a text surrogate (caption, chart transcription or document digest) plus a modality tag. A cached LLM call detects which modality a query needs. Stage 1 answers from text, and only when that answer is unreliable does Stage 2 attach the raw image or document (26.4% of queries). Index time was about 72 s versus 43,271 s for MIRIX, and about 4.6k tokens per query versus about 27k for NGM. The abstract's "+13%" does not follow directly from the table (0.484 vs 0.456). — [M3Exam](https://arxiv.org/html/2606.07402v1)
- **MemEye** (May 2026): 13 methods on 4 VLMs. With GPT-5.4-mini, Semantic RAG scored 0.391 on captions vs 0.494 on native images (LLM-judge). The visual gain reaches +0.288 for instance-level evidence and stays small for scene-level evidence. Failure modes: captions drop identity, exact attributes and small text; semantic retrieval surfaces stale states; image retrieval gets distracted by similar but outdated images. Giving only the latest valid visual state almost matches oracle evidence, so the bottleneck is **state selection**. — [MemEye](https://arxiv.org/html/2605.15128v1)

### Inferences
- Keeping attachments linked to notes, as HUB already does, is supported by the evidence. The improvement suggested by M3Exam and MemEye is to store a rich text surrogate (caption, OCR or transcript) with a modality tag on each note, and let the answering model reopen the original only when the question is visual or fine-grained.
- Screenshots and receipts depend most on small text, so OCR text should be stored verbatim rather than only as a summarizing caption.

### Gaps
- I found no benchmark results for audio or video memory in personal knowledge bases.
- I didn't check how consumer apps (NotebookLM, Recall, Heptabase) handle video and audio.

## What do benchmarks and user reports say: quality, cost, latency, failure modes?

### Takeaway
On LoCoMo and LongMemEval, curated memory beats naive RAG and cuts tokens and latency by about 90%. Full context often still wins on accuracy (Mem0 paper: 72.9% J vs 66.9-68.4%). Vendor numbers conflict with each other, and DMR is considered saturated. Newer benchmarks (MemoryAgentBench, BEAM, M3Exam, MemEye) expose weaknesses in conflict handling, large-scale memory and multimodal recall.

### Cited Findings
- **LoCoMo, LLM-judge (Mem0 paper)**: Mem0 66.88%, Mem0g 68.44%, Zep 65.99%, LangMem 58.10%, OpenAI memory 52.90%, A-Mem (re-run) 48.38%, best RAG about 61%, **full context 72.90%**. p95 total latency: Mem0 1.44 s, Mem0g 2.59 s, Zep 2.93 s, A-Mem 4.37 s, LangMem 60.4 s, full context 17.1 s. Tokens: about 7k per conversation for Mem0, about 14k for Mem0g, more than 600k for Zep, against a 26k-token conversation. — [Mem0 paper](https://arxiv.org/html/2504.19413v1)
- **Disputes**: a blog says Zep's own LoCoMo re-run scored 75.14%, not 65.99% (unverified). A critique notes that Mem0's token savings cover retrieval only and exclude extraction cost. — [secondary blog via search](https://personaldevblog.firebaseapp.com/en/blog/mem0-deep-dive-from-paper-to-production-en); [dev.to critique](https://dev.to/crabtalk/mem0-what-three-memory-scopes-actually-cost-1kpc)
- **Failure modes from the Mem0 paper**: OpenAI's memories lacked timestamps, which hurt temporal questions. Zep often failed to retrieve right after insertion because of asynchronous processing, and searches worked hours later. Mem0g gave no gain on single-hop or multi-hop questions. — [Mem0 paper](https://arxiv.org/html/2504.19413v1)
- **Newer Mem0 (self-reported)**: LoCoMo 92.5, LongMemEval 94.4, BEAM-1M 64.1, BEAM-10M 48.6, at about 6.7-7k tokens per query (±1). — [Mem0 docs](https://docs.mem0.ai/core-concepts/memory-evaluation.md). A search snippet gave 91.6 (vs 71.4 for the old algorithm), so the published figures differ.
- **Zep**: DMR 94.8% vs MemGPT 93.4% with gpt-4-turbo. The authors call DMR weak because the conversations fit in context. LongMemEval_S: 63.8% vs 55.4% full context with gpt-4o-mini, and 71.2% vs 60.2% with gpt-4o. Context shrinks from 115k to 1.6k tokens and latency from about 30 s to about 3 s. Zep **regresses on single-session-assistant** questions (gpt-4o: 94.6 → 80.4) and, with gpt-4o-mini, on knowledge-update questions (76.9 → 74.4). The latency comparison included network overhead for Zep only. — [Zep paper](https://arxiv.org/html/2501.13956v1)
- **A-MEM** (self-reported, LoCoMo F1 with GPT-4o-mini): multi-hop 45.85 vs 25.52 for MemGPT. Adversarial was worse than the LoCoMo baseline (50.03 vs 69.23). About 1.2-2.5k tokens per memory operation, under $0.0003 per operation, and about 5.4 s with GPT-4o-mini vs 1.1 s with local Llama 3.2 1B. — [A-MEM paper](https://arxiv.org/html/2502.12110v9). Mem0's re-run put A-Mem last (48.38% J), and an independent 385-case forgetting study (with evolution disabled) scored A-MEM 56.9%. — [Mem0 paper](https://arxiv.org/html/2504.19413v1); [arXiv 2606.15903](https://arxiv.org/pdf/2606.15903)
- **MemoryAgentBench**: on conflict resolution and selective forgetting, existing memory agents "still face significant challenges". A critique notes the reader model may override retrieved memory with its own parametric knowledge, which confounds the scores. — [MemoryAgentBench](https://arxiv.org/html/2507.05257v3); [CMI-Mem](https://arxiv.org/pdf/2607.20553)
- **Multimodal**: text-only memory frameworks scored below a no-memory VLM on M3Exam (0.34 vs 0.418), and feeding full history to frontier models also hurt. — [M3Exam](https://arxiv.org/html/2606.07402v1)
- **Graphiti community drift**: incremental clustering diverges from a full recompute and needs periodic refresh. — [Zep paper](https://arxiv.org/html/2501.13956v1)

### Inferences
- For a personal librarian, three failure classes are documented and worth checking against HUB: (1) **retrieval lag** after asynchronous filing (Zep), which is relevant to HUB's "Obsidian copy lags" issue; (2) **temporal loss** when timestamps are missing (OpenAI memory); (3) **stale-state retrieval** where a semantically similar old note beats the latest one (MemEye, MemoryAgentBench). Running a "lint" pass periodically, as in Karpathy's design and Graphiti's community refresh, is the documented counter to drift.
- Write-time curation costs one or more LLM calls per item (Mem0: extraction plus one update call per fact; A-MEM: about 1-2.5k tokens and a few seconds per note). Doing it in the background (Letta's sleep-time agents, Mem0's async summary) keeps chat latency unaffected.

### Gaps
- I found no independent, same-harness comparison of Mem0, Zep, Letta, Cognee and A-MEM in 2026. All cross-system numbers come from one vendor's harness.
- I found no published user studies of satisfaction with AI-filed notes (wrong domain filing, bad links) for Obsidian-style setups. Evidence on the LLM wiki is mostly anecdotal blog posts.
