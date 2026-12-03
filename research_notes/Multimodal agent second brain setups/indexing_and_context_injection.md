# Indexing and Context Injection for Personal Knowledge Bases / Second Brains (multimodal emphasis)

Scope: how real systems index a single user's notes, files, images and media, and how the right context reaches an agent at answer time. Written for a single-user home-PC backend with a phone client. Research date: 2026-12-03. The "unverified" tag marks an item recalled from prior knowledge and not re-checked in this session. Vendor-reported numbers are labelled.

## Indexing: chunking, hybrid search, rerankers, graph indexes, embeddings

### Takeaway
For a personal Markdown vault, the strongest cheap baseline is: heading-aware chunks of a few hundred tokens, Anthropic-style contextual prefixes, BM25 plus dense vectors, and a reranker over roughly the top 150 hits. Anthropic measured a 67% drop in retrieval failures for this stack. Knowledge-graph indexes (GraphRAG, LightRAG, HippoRAG) cost 10x to 100x more to index, and they mainly help multi-hop or "global" questions. Small local embedding models (Qwen3-Embedding-0.6B, EmbeddingGemma-308M) now score near large API models on MTEB.

### Cited Findings
**Contextual retrieval (Anthropic, Sept 2024)**
- Contextual embeddings cut the top-20 retrieval failure rate by 35% (5.7% to 3.7%). Adding contextual BM25 brought the cut to 49% (2.9%), and adding a reranker brought it to 67% (1.9%). — [Anthropic: Contextual Retrieval](https://www.anthropic.com/news/contextual-retrieval)
- The prepended context is usually 50 to 100 tokens per chunk. With prompt caching, the one-time cost is $1.02 per million document tokens (assuming 800-token chunks, 8k-token docs and 100-token context). — [Anthropic](https://www.anthropic.com/news/contextual-retrieval)
- Top-20 chunks beat top-5 and top-10. For reranking, they retrieved 150 and reranked down to 20. — [Anthropic](https://www.anthropic.com/news/contextual-retrieval)
- If the knowledge base is under 200k tokens (about 500 pages), Anthropic recommends putting all of it in the prompt and skipping RAG. Prompt caching cuts latency by more than 2x and cost by up to 90%. — [Anthropic](https://www.anthropic.com/news/contextual-retrieval)

**Chunking**
- Chroma's token-level evaluation (precision, recall and IoU over LLM-generated query/excerpt pairs) found that chunking choice has a significant effect on retrieval. Some popular defaults perform poorly, but a well-parametrized RecursiveCharacterTextSplitter performs well. Chroma also proposes the ClusterSemanticChunker and LLMChunker. — [Chroma Research: Evaluating Chunking](https://research.trychroma.com/evaluating-chunking)
- A secondhand report says Chroma found RecursiveCharacterTextSplitter at 200 tokens with no overlap reached 88.1% recall at n=5. I did not verify this against the report. — [Splunk blog](https://www.splunk.com/en_us/blog/artificial-intelligence/chunking-techniques.html)
- One multi-dataset study found that the best chunk size depends on the dataset: small chunks suit fact lookup, and larger chunks suit long-context answers. — [Rethinking Chunk Size for Long-Document Retrieval (arXiv 2505.21700)](https://arxiv.org/html/2505.21700v2) (my summary of the title and abstract; I did not read the full results)

**Graph indexes**
- GraphRAG-Bench indexing times: HippoRAG 4,695 s, GraphRAG 1,797 s, LightRAG 1,430 s. GraphRAG's extra time goes to building community reports. HippoRAG retrieval averaged 2.44 s. — [GraphRAG-Bench (arXiv 2506.02404)](https://arxiv.org/pdf/2506.02404)
- On 2WikiMultiHopQA, LightRAG took 4,933 s to index and 10.96 s per retrieval, while HippoRAG took 936 s and 1.46 s. This contradicts the ordering in GraphRAG-Bench above. — [LinearRAG (arXiv 2510.10114)](https://arxiv.org/pdf/2510.10114)
- Indexing tokens on one dataset: LightRAG about 263M, HippoRAG 2 about 29.7M. — [ConRAG (arXiv 2609.35193)](https://arxiv.org/pdf/2609.35193)
- At 100k documents, one paper estimates Microsoft GraphRAG construction at about $10,000, versus about $100 with a local model (gpt-oss-20b). — [RAGU (arXiv 2607.11683)](https://arxiv.org/pdf/2607.11683)
- A systematic RAG vs GraphRAG comparison found that each wins on different query types, with graph methods better on multi-hop and summarization queries. It notes HippoRAG2 has high construction and retrieval LLM costs. — [RAG vs. GraphRAG (arXiv 2502.11371)](https://arxiv.org/pdf/2502.11371)
- Zep/Graphiti keeps a temporal knowledge graph (episodes, entities, and facts with validity intervals) as agent memory. Graphiti is the open-source engine behind Zep. — [Zep paper (arXiv 2501.13956)](https://arxiv.org/html/2501.13956)
- Papers (unverified in this session): Microsoft GraphRAG (entity graph, Leiden communities, community summaries for global queries) — [arXiv 2404.16130](https://arxiv.org/abs/2404.16130). LightRAG (dual-level keys, incremental updates) — [arXiv 2410.05779](https://arxiv.org/abs/2410.05779). HippoRAG 2 (Personalized PageRank over passage+entity graph) — [arXiv 2502.14802](https://arxiv.org/abs/2502.14802).

**Embedding models**
- EmbeddingGemma has 308M parameters, is built on Gemma 3, and leads the sub-500M class on MTEB multilingual, English and code. It ranks 8th overall on MTEB multilingual v2. — [EmbeddingGemma paper (arXiv 2509.20354)](https://arxiv.org/html/2509.20354v3)
- Qwen3-Embedding and the matching rerankers come in 0.6B, 4B and 8B sizes. MTEB(eng, v2) mean: 0.6B = 70.70, 8B = 75.22. The flagship reports 70.58 on MTEB Multilingual and 80.68 on MTEB Code. — [Qwen3 Embedding (arXiv 2506.05176)](https://arxiv.org/html/2506.05176v3)
- Secondary comparison: EmbeddingGemma-308M vs Qwen3-Emb-0.6B scores 61.15 vs 64.34 on multilingual, 69.67 vs 70.47 on English, and 68.76 vs 75.42 on code. — [FourWeekMBA summary of the EmbeddingGemma 2 report](https://fourweekmba.com/ai-google-paper-embeddinggemma-2-trails-qwen-on-text-not-code/) (secondary source)
- Unverified in this session: BGE-M3 produces dense, sparse and ColBERT multi-vector outputs from one model (8k context) — [BAAI/bge-m3](https://huggingface.co/BAAI/bge-m3). nomic-embed-text v1.5 offers Matryoshka dimensions and a matching nomic-embed-vision in the same space — [nomic-embed-text-v1.5](https://huggingface.co/nomic-ai/nomic-embed-text-v1.5).

**Late interaction (ColBERT-style)**
- The storage cost is concrete. ColPali stores about 1,030 vectors x 128 dims in fp16, which is 257.5 KB per page, versus about 8.6 KB per page for BGE-M3 dense. Pooling or binary quantization can shrink this a lot. Late-interaction scoring adds about 1 ms per 1,000 pages. — [ColPali paper (arXiv 2407.01449)](https://arxiv.org/html/2407.01449v5)

### Inferences
- A typical personal vault is a few thousand notes, often under 5–20M tokens. At that size, a hybrid BM25 + dense index (SQLite FTS5 + sqlite-vec, LanceDB or Qdrant) with a local 0.6B embedder and a local reranker (Qwen3-Reranker-0.6B or bge-reranker) answers in tens of milliseconds on a home PC. Contextual prefixes are a one-time cost of about $1 per million tokens with a cloud model, or free but slow with a local LLM.
- If the "core" knowledge (profile plus key notes) fits under about 200k tokens, cached full-context is a valid alternative to retrieval, per Anthropic's guidance. Context rot (next sections) argues for keeping it much smaller in practice.
- For Markdown, chunk on headings, keep the note title and heading path in each chunk (a cheap form of contextual retrieval), and store a note-level vector as well (title + summary/frontmatter). Then you can retrieve at note level for "which note" questions and at chunk level for "what does it say" questions. This is a common practitioner pattern; I found no head-to-head benchmark for note vs chunk vectors.
- Graph indexes are only worth their cost for cross-note relational or temporal questions ("who did I meet with X", "what changed since"). A lightweight alternative is to treat Obsidian wikilinks/backlinks and frontmatter as a free graph, then expand retrieval by one hop.

### Gaps
- I found no benchmark comparing note-level and chunk-level vectors on personal-notes corpora.
- GraphRAG-Bench and LinearRAG disagree on whether LightRAG or HippoRAG costs more to index. No identical-conditions comparison of all graph methods turned up.
- I did not re-verify a current MTEB leaderboard snapshot. Scores move often.

## Multimodal indexing: images, document pages, audio, video

### Takeaway
For screenshots, PDFs and slides, native page-image retrieval (ColPali/ColQwen, jina-embeddings-v4 multi-vector) beats OCR-plus-text pipelines by about 14 nDCG points on ViDoRe. It also indexes about 18x faster per page, but storage per page is about 30x larger. Generic CLIP-style models do badly on document pages. For photos, CLIP/SigLIP or a unified multimodal embedder works well. Gemini Embedding 2 (preview, March 2026) embeds text, images, audio and short video natively in one 3072-dim space. Audio and video are still most often handled as transcript plus keyframes.

### Cited Findings
- ViDoRe average nDCG@5 scores: ColPali 81.3; BGE-M3 on Unstructured+captioning 67.0; BGE-M3 on Unstructured+OCR 66.1; BM25 on OCR 65.5; SigLIP 51.4; Jina-CLIP 17.7; Nomic-vision 12.9. — [ColPali (arXiv 2407.01449)](https://arxiv.org/html/2407.01449v5)
- Offline indexing per page on an NVIDIA L4: the Unstructured pipeline takes about 7.22 s (layout 0.81 s + OCR 2.67 s + captioning 3.71 s), while ColPali takes about 0.39 s. Query encoding is about 22–30 ms. — [ColPali](https://arxiv.org/html/2407.01449v5)
- A follow-up study criticises the ColPali OCR baseline as weak (Tesseract) and the datasets as clean (high resolution, consistent formatting). It compares ColPali against a Llama 3.2 OCR pipeline. I did not see its result tables. — [Lost in OCR Translation? (arXiv 2505.05666)](https://arxiv.org/pdf/2505.05666)
- jina-embeddings-v4 has 3.8B parameters and handles text and images. It outputs a 2048-dim single vector (Matryoshka down to 128) or 128-dim multi-vectors. Vendor-reported ViDoRe: 84.11 single-vector and 90.17 multi-vector, versus 83.90 for ColPali. The authors also built the multilingual Jina-VDR benchmark. — [jina-embeddings-v4 paper (arXiv 2506.18902)](https://arxiv.org/html/2506.18902v3); [Jina model page](https://jina.ai/models/jina-embeddings-v4/)
- Gemini Embedding 2: one space for text, images, video, audio and documents, with 3072-dim output. Public preview launched 2026-03-10. Limits: up to 6 images per request (PNG/JPEG), video up to 120 s (80 s with audio), native audio without transcription, and audio tracks can be interleaved with video frames. — [Google blog](https://blog.google/innovation-and-ai/models-and-research/gemini-models/gemini-embedding-2/); [Vertex AI docs](https://docs.cloud.google.com/vertex-ai/generative-ai/docs/models/gemini/embedding-2); [Gemini API docs](https://ai.google.dev/gemini-api/docs/models/gemini-embedding-2)
- Google-reported video retrieval scores: Gemini Embedding 2 68.8, Amazon Nova 2 60.3, Voyage Multimodal 3.5 55.2. No independent benchmark is available yet. — [Medium secondary write-up](https://medium.com/@tentenco/gemini-embedding-2-googles-first-natively-multimodal-embedding-model-specs-benchmarks-45dbcf80f4e9) (secondary, vendor numbers)
- A vendor comparison puts OCR at about 0.5–2 s per page plus layout parsing, and notes ColPali's much larger storage per page. — [Mixpeek: ColPali vs OCR](https://mixpeek.com/comparisons/colpali-vs-ocr.md) (vendor source)

### Inferences
- A practical split for a home PC:
  - Photos and screenshots: store a local CLIP/SigLIP image vector for visual similarity. Also generate a VLM caption plus OCR text into the text index, so BM25 and the text embedder find them by content ("receipt from the dentist").
  - PDFs and slides: use page-image multi-vectors (ColQwen or jina-v4) with pooling or binary quantization to keep storage reasonable.
  - Audio and voice notes: transcribe with Whisper-class ASR and index the transcript with timestamps.
  - Video: transcribe, then sample keyframes and caption or embed them.
- A cloud unified embedder (Gemini Embedding 2) removes pipeline complexity but sends private media off-box and has per-request media limits. A local-first design can use it as an optional path.
- At answer time, a multimodal model should receive the actual image or page of a retrieved hit, not only the caption. Captions are for finding the item; the pixels are for answering about it.

### Gaps
- I found no verified head-to-head numbers for Cohere Embed v4 or Voyage multimodal-3/3.5 on ViDoRe from primary sources in this session.
- I did not obtain the "Lost in OCR Translation?" results, so I cannot say whether a strong modern OCR pipeline closes the gap with ColPali.
- I found no benchmark specifically on personal photo libraries or voice-note retrieval.

## Context injection patterns at answer time

### Takeaway
Production assistants use three layers:
1. A small always-on profile or memory block (ChatGPT saved memories, Claude user memories, Letta core memory blocks, CLAUDE.md/AGENTS.md).
2. Retrieved context. This is either pushed automatically (ChatGPT injects pre-computed history summaries every turn) or pulled by the agent with tools (Claude searches past chats on demand; Claude Code uses grep/glob "just in time").
3. Progressive disclosure, where the agent sees about 100 tokens of metadata per skill or source and loads the bodies only when needed.

Memory-layer benchmarks suggest compact retrieved memory beats dumping full history: Zep reports +7.4 points accuracy at about 1.4% of the tokens and about 90% lower latency.

### Cited Findings
- Anthropic describes the hybrid pattern: CLAUDE.md files are "naively dropped into context up front" while glob/grep fetch the rest just in time. Agents keep lightweight references (paths, queries) and load data with tools. The trade-off is slower runtime exploration. Other techniques: compaction (summarize near the limit; clear old tool results), structured note-taking to external memory, and sub-agents that return condensed summaries. The goal is the "smallest set of high-signal tokens." — [Anthropic: Effective context engineering for AI agents](https://www.anthropic.com/engineering/effective-context-engineering-for-ai-agents)
- Agent Skills use three-level progressive disclosure. Level 1 metadata (name and description from YAML frontmatter) is always loaded. The SKILL.md body loads on trigger, and bundled files load only when needed. — [Anthropic: Equipping agents with Agent Skills](https://www.anthropic.com/engineering/equipping-agents-for-the-real-world-with-agent-skills); [Claude docs: Agent Skills overview](https://platform.claude.com/docs/en/agents-and-tools/agent-skills/overview)
- Third-party estimates put metadata at about 30–100 tokens per skill. Not stated by Anthropic in the sources I found. — [Medium: token economics of Claude Skills](https://medium.com/@schwicht/understanding-claude-skills-what-they-are-how-they-work-and-the-token-economics-d2d92369b6e3)
- ChatGPT has two mechanisms. "Saved memories" are always considered in future responses. "Reference chat history" uses relevant past-conversation information that changes over time. OpenAI does not document how either is placed in the prompt. — [OpenAI Help: Memory FAQ](https://help.openai.com/en/articles/8590148-memory-faq); [OpenAI Help: How does memory use past conversations](https://help.openai.com/en/articles/10303002-how-does-memory-use-pastconversations)
- Reverse-engineering reports (not official) describe ChatGPT injecting pre-computed summaries of history every turn, while Claude retrieves past conversations selectively through tools and injects user memories in an XML-like block. — [LLM Memory Systems: A Reverse Engineering Study](https://lin-guanguo.github.io/llm-memory-research/memory.summary/); [Manthan Gupta on Claude memory](https://manthanguptaa.in/posts/claude_memory); [Simon Willison on Claude memory (Sept 2025)](https://simonwillison.net/2025/Sep/12/claude-memory/)
- Letta/MemGPT:
  - Core memory is made of blocks (persona, human, working state) that are always visible in context. Each block is persisted separately in a database and can be edited by the agent (memory_insert, memory_replace, memory_rethink).
  - Archival memory is searchable via archival_memory_search and insert; recall memory holds raw history.
  - "Sleep-time agents" manage memory in the background without blocking replies.
  — [Letta docs: Agent memory & architecture](https://docs.letta.com/guides/agents/architectures/memgpt); [Letta blog: Memory blocks](https://letta.com/blog/memory-blocks)
- Zep (vendor) results:
  - LongMemEval with GPT-4o: 71.2% vs 63.8% for full context, using about 1.6k vs 115k context tokens, with median latency 2.58 s vs 28.9 s.
  - DMR: 94.8% vs MemGPT 93.4%. Full-conversation GPT-4-Turbo scored higher at 98.2%.
  — [Zep paper (arXiv 2501.13956)](https://arxiv.org/html/2501.13956); [Zep blog](https://blog.getzep.com/state-of-the-art-agent-memory/)
- Mem0 (vendor) claims 91.6 on LoCoMo and 93.4 on LongMemEval at about 6.9k tokens per retrieval. Zep disputes Mem0's earlier LoCoMo comparison as implementation errors; Zep reports 80.32% at 189 ms itself. — [Mem0: Zep vs Mem0](https://mem0.ai/blog/zep-vs-mem0-which-ai-memory-layer-should-you-choose); [Zep rebuttal](https://blog.getzep.com/lies-damn-lies-statistics-is-mem0-really-sota-in-agent-memory/)

### Inferences
Recommended pattern for a single-user home system (inferred from the above):
- Always-on: a USER/profile block of roughly 300–1,500 tokens plus the assistant persona, with prompt caching. Keep it curated and editable, like Letta blocks.
- Per-turn automatic recall: a cheap hybrid search over notes and memories with a strict budget (for example, top 3–5 snippets totalling 1–2k tokens). Inject only above a reranker score threshold, so irrelevant recall stays out.
- Tool-based retrieval for deeper work: search_notes, read_note, search_media and open_page tools (exposable as an MCP server), so the agent pulls full notes or images just in time.
- A source/skill catalogue with one-line descriptions as progressive disclosure.
- Recency and salience: weight by last-modified date and pinned/importance flags, and use temporal validity (Graphiti-style) for facts that change.
- On a phone client, latency matters most. Automatic recall should be local and fast (under about 100 ms), with tool calls reserved for when the model asks for them.

### Gaps
- None of the primary sources gives an official, documented prompt layout for ChatGPT, Claude or Gemini memory. Only reverse-engineering blogs do.
- Gemini's "personal context" and memory injection mechanics were not researched in this session.
- I found no independent (non-vendor) benchmark comparing Zep, Mem0 and Letta under identical conditions.

## Evidence on what works, and common pitfalls

### Takeaway
The evidence consistently favours small, high-precision context over large dumps. Hybrid retrieval plus reranking gives the largest measured retrieval gains. Full-context prompting loses on accuracy, latency and tokens in long-memory benchmarks, and semantically similar distractors hurt models more as context grows ("context rot"). The main pitfalls are:
- Stale or contradictory facts: they need temporal validity and update/delete paths.
- Irrelevant recall: it needs thresholds and reranking.
- Prompt injection or memory poisoning through notes, web clips and email saved into the knowledge base: one poisoned write can persist across sessions.

### Cited Findings
- Chroma tested 18 LLMs and found performance becomes increasingly unreliable as input length grows, even on simple tasks. Semantically similar distractors hurt more as length increases. Semantic matching degrades more than lexical matching. Many long-context benchmarks confound length with difficulty. — [Chroma Research: Context Rot (July 2025)](https://research.trychroma.com/context-rot); [replication repo](https://github.com/chroma-core/context-rot)
- Anthropic frames context as a finite "attention budget," with recall accuracy falling as token count grows. — [Anthropic context engineering](https://www.anthropic.com/engineering/effective-context-engineering-for-ai-agents)
- Hybrid retrieval with reranking gives a 67% failure reduction vs embeddings alone. — [Anthropic](https://www.anthropic.com/news/contextual-retrieval)
- Retrieved compact memory vs full context: 71.2% vs 63.8% accuracy at about 1/70th of the tokens (vendor result). — [Zep](https://arxiv.org/html/2501.13956)
- For text-heavy QA, an optimized ingestion pipeline matters more than the text embedding model on visually rich documents. — [ColPali](https://arxiv.org/html/2407.01449v5)
- Memory poisoning:
  - MemoryGraft (Dec 2025): malicious "successful experiences" planted in agent memory are retrieved later for similar tasks and imitated. They persist across sessions until purged.
  - The MPBench study argues memory poisoning needs only one successful write, whereas prompt injection must be present in context each time.
  - Trojan Hippo and sleeper-poisoning papers show dormant payloads that activate later. Persistent memory exfiltration has been reported against ChatGPT and Gemini.
  — [MemoryGraft (arXiv 2512.16962)](https://arxiv.org/html/2512.16962); [MPBench (arXiv 2606.04329)](https://arxiv.org/html/2606.04329); [Trojan Hippo (arXiv 2605.01970)](https://arxiv.org/html/2605.01970v2); [Sleeper Memory Poisoning (arXiv 2605.15338)](https://arxiv.org/pdf/2605.15338) (preprints)
- Persistent workspace files (AGENTS.md-like) are studied as cross-session injection vectors. — [Bad Memory (arXiv 2607.14611)](https://huggingface.co/papers/2607.14611.md) (preprint)
- Memory staleness: ChatGPT's chat-history-derived details "can change over time," while saved memories persist until deleted, and deleting a chat does not delete a saved memory derived from it. — [OpenAI Help](https://help.openai.com/en/articles/8590148-memory-faq)
- Zep's design gives each fact validity timestamps and invalidates superseded facts, rather than deleting them, to handle changing information. — [Zep paper](https://arxiv.org/html/2501.13956)

### Inferences
- For a personal second brain, ranked by evidence:
  1. Hybrid search + reranker (strong evidence).
  2. Contextual or heading-path prefixes (strong evidence).
  3. A compact curated profile plus on-demand tools rather than large always-on dumps (consistent evidence; the measured numbers are vendor-run).
  4. Graph or temporal layers only for relational and changing facts (mixed evidence, high cost).
- Mitigations for injection from notes:
  - Tag provenance (user-written vs clipped/web/email/OCR of third-party images).
  - Wrap retrieved content in clearly delimited "data" blocks.
  - Never let retrieved text trigger side-effectful tools without confirmation.
  - Keep agent-written memory reviewable and deletable from the phone UI.
- For stale facts, store "as of" dates in memory entries and prefer the newest when facts conflict. Surface the date in injected snippets so the model can reason about recency.

### Gaps
- I found no rigorous public ablation of "automatic per-turn recall" vs "tool-only retrieval" for personal assistants. Evidence is architectural (ChatGPT vs Claude design choices) and vendor benchmarks.
- I found no quantitative data on how often irrelevant recall degrades answers in consumer memory features. The reports are anecdotal.
- Practitioner reports from Obsidian-AI plugins (Smart Connections, Copilot, Khoj) and local stacks (Ollama + sqlite-vec) were not gathered in this session.
