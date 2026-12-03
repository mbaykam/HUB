# Multimodal ingestion pipelines for personal AI second-brain / life-logging systems

Scope note: about 20 searches/fetches, December 2026. Many vendor and benchmark figures are vendor-reported, and the notes say so where it applies. Some systems named in the brief (Quivr, Reor, Onyx, Fabric, Smart Connections, Obsidian Copilot, Apple Spotlight) were not researched in this pass. They are listed under Gaps rather than described from memory.

## 1. Which systems do this end to end?

### Takeaway
Only the screen/audio life-loggers (Screenpipe, Microsoft Recall, and Rewind/Limitless until it shut down) capture and process continuously from start to finish. Document-RAG platforms (RAGFlow, Open WebUI, AnythingLLM, Khoj) cover parsing, OCR and indexing well, but audio and video support is thin or undocumented. Consumer services (NotebookLM, Recall/getrecall) take many source types but are cloud-only, and they reduce everything to text. Rewind/Limitless is gone: Meta acquired it in Dec 2025.

### Cited Findings
**Screenpipe (open source, local-first, active 2026)**
- Rust app that captures on OS events (app switch, focus, click/scroll, typing pause, clipboard), with an idle fallback of about every 5 s rather than a fixed frame rate. Identical frames are deduplicated. — [Screenpipe docs: architecture](https://docs.screenpipe.com/architecture)
- Text comes first from the accessibility tree. OCR is a fallback (Apple Vision on macOS, Windows native OCR, Tesseract on Linux) for remote desktops, games and similar cases. — [Screenpipe docs](https://docs.screenpipe.com/architecture)
- OCR is said to be about 10-50x slower than accessibility extraction (100-500 ms vs 10-50 ms). — [Screenpipe docs (search snippet)](https://docs.screenpi.pe/docs/architecture)
- Audio is captured in 30 s chunks (2 s overlap per the security whitepaper) and goes through VAD, speaker diarization and local Whisper. Deepgram is an optional cloud speech-to-text service. — [Screenpipe docs](https://docs.screenpipe.com/architecture); [Screenpipe Security Whitepaper v1.3, Apr 2026](https://screenpi.pe/security)
- Storage: SQLite (`~/.screenpipe/db.sqlite`) for metadata, OCR text, transcripts, speakers and tags, plus a media folder of JPEG/MP4 frames and audio chunks. Growth is about 5-10 GB/month. Resource use is about 600 MB RAM and 5-10% CPU. — [Screenpipe docs](https://docs.screenpipe.com/architecture)
- Exposes a local REST API on localhost:3030 and an MCP server for agents. — [screenpi.pe search results](https://docs.screenpi.pe/docs/architecture); [screenpipe-mcp README](https://cdn.jsdelivr.net/npm/screenpipe-mcp@0.18.14/README.md)
- No independent benchmark has verified its OCR or transcription quality. — [dev.to article](https://dev.to/tekmag/screenpipe-the-open-source-screen-recorder-that-gives-ai-agents-persistent-memory-of-your-work-3l2e)

**Microsoft Recall (Windows Copilot+ PCs)**
- Takes snapshots, runs OCR, and builds a "semantic index" that turns images and text into vectors. The vectors are encrypted with keys protected in a VBS Enclave. — [Windows blog, Sept 2024 (older)](https://blogs.windows.com/windowsexperience/2024/09/27/update-on-recall-security-and-privacy-architecture/)
- Requires a 40 TOPS NPU. — [Microsoft Learn: manage Recall](https://learn.microsoft.com/windows/client-management/manage-recall)
- The sensitive-info filter is on by default and runs on-device using the NPU and the Microsoft Classification Engine. Snapshots with detected passwords or card numbers are not saved. — [Microsoft Support](https://support.microsoft.com/windows/privacy-and-control-over-your-recall-experience-d404f672-7647-41e5-886c-a3c59680af15)
- Kaspersky's testing found the filter misses private mode in less common browsers (e.g. Vivaldi) and remote desktops, and confidential data reached the OCR database. — [Kaspersky 2025](https://www.kaspersky.com/blog/recall-2025-risks-benefits/53407/)

**Rewind / Limitless (discontinued)**
- Meta acquired Limitless (formerly Rewind) in early Dec 2025. Pendant sales stopped. Rewind's screen and audio capture was disabled from Dec 19, 2025. Users can export or delete their data. — [TechCrunch](https://www.techcrunch.com/2025/12/05/meta-acquires-ai-device-startup-limitless/); [9to5Mac](https://9to5mac.com/2025/12/05/rewind-limitless-meta-acquisition/)

**Document-RAG platforms (self-hostable)**
- RAGFlow: its DeepDoc module does OCR, layout recognition (10 classes: text, title, figure, figure caption, table, table caption, header, footer, reference, equation) and table structure recognition. MinerU and Docling can replace DeepDoc as the PDF parser. Standalone images get OCR. No source covered audio or video parsing. — [DeepDoc README (HF mirror)](https://huggingface.co/datasets/pandaall/ragflow/blob/main/ragflow-main/deepdoc/README.md); [Zilliz FAQ (secondary)](https://zilliz.com/ai-faq/what-document-formats-does-ragflow-support.md)
- Open WebUI: the extraction engine is pluggable (default, Docling, external engines and others). Only the external engine receives image and video uploads for extraction by default. A community report says the default engine does no image OCR. — [Open WebUI docs: external extraction](https://docs.openwebui.com/features/chat-conversations/rag/document-extraction/external); [Docling integration](https://docling-project.github.io/docling/integrations/openwebui/); [GitHub discussion #17621](https://github.com/open-webui/open-webui/discussions/17621)
- AnythingLLM: images (PNG/JPG/WEBP) and image-only PDFs go through Tesseract.js OCR (English by default), via the UI or a REST API. — [mintlify.wiki mirror, unofficial](https://mintlify.wiki/Mintplex-Labs/anything-llm/features/document-ingestion)
- Khoj: the official docs list Org-mode, Markdown, PDF, plaintext, GitHub and Notion. Image and .docx support appears only on Mintlify and marketing pages, so the sources conflict. — [Khoj docs](https://docs.khoj.dev/features/all-features); [Mintlify Khoj](https://www.mintlify.com/khoj-ai/khoj)

**Self-hosted photo library: Immich**
- A separate Python ML service produces CLIP/SigLIP2 embeddings for smart search, insightface face embeddings and OCR text (rapidocr, per a deepwiki summary). After a model change you re-run the "Smart Search" job from the admin panel. — [deepwiki: Immich ML service](https://deepwiki.com/immich-app/immich/2.5-machine-learning-service); [Immich HF CLIP collection](https://huggingface.co/collections/immich-app/clip); [serverman guide](https://www.serverman.co.uk/?p=4819)

**Cloud consumer tools**
- NotebookLM transcribes audio on import and rejects audio with no speech. Video is supported only as public YouTube links with captions. Many image formats are accepted, including HEIC. Sources per notebook are capped at 50/100/300/500 by plan tier. — [Google support: add sources](https://support.google.com/gemininotebook/answer/16215270); [Google: upgrade/limits](https://support.google.com/notebooklm/answer/16213268)
- Recall (getrecall.ai, now recall.it) saves full articles, videos, podcasts and PDFs, summarizes them, and offers library-wide chat. Pro costs about $7/mo per a third-party review. — [recall.it (vendor)](https://www.recall.it/compare/readwise-reader-alternative); [aisotools review](https://aisotools.com/blog/recall-ai-review-2026)
- A recall.it comparison page claims Mem has shut down. Unverified: vendor page from a competitor. — [recall.it](https://www.recall.it/compare/best-readwise-reader-alternatives)

### Inferences
- The common architecture across Screenpipe, Recall and Immich: keep the original media in a folder, store derived text and metadata in SQLite or Postgres with full-text search, add embeddings for semantic search, and expose search through an API or MCP. This pattern fits a home PC backend with a phone front end.
- For a Windows home PC, Screenpipe is the only maintained open option for continuous screen and audio capture. Recall needs Copilot+ hardware and has no agent API documented in the sources found.

### Gaps
- Not researched this pass: Quivr, Reor, Onyx, Fabric (Miessler), Smart Connections, Obsidian Copilot, Readwise Reader internals, and Apple Spotlight/Apple Intelligence indexing.
- Screenpipe license and pricing were not stated on the architecture page. It has historically been MIT with a paid app, but this was not verified in this pass.
- The Mem shutdown claim needs a primary source.

## 2. Common tools per modality

### Takeaway
PDFs: Docling (MIT, CPU-able) is the safe default, MinerU leads accuracy benchmarks (GPU, 8 GB VRAM), and Marker is fastest on GPU but has a revenue-capped weights license. Cloud OCR costs about $1.5-10 per 1,000 pages. Audio: faster-whisper or whisper.cpp with VAD is the default. Parakeet-TDT v3 is much faster but covers only 25 European languages (Turkish was not among the languages listed in the sources). On iPhone, Apple's SpeechAnalyzer (iOS 26) is a fast on-device option. Web: Jina Reader or ReaderLM-v2. Images: CLIP/SigLIP embeddings, face embeddings and OCR, with VLM captions as an optional extra.

### Cited Findings
**PDF / documents**
- On Datalab's olmOCR-Bench run (vendor-reported, Datalab makes Marker): Marker 76.0, MinerU pipeline 72.7, Docling 50.3. Marker runs at 2.9 pages/s on a B200 vs MinerU at about 0.54 pages/s. — [LlamaIndex: best AI PDF parsers 2026](https://www.llamaindex.ai/insights/best-ai-pdf-parsers)
- On OmniDocBench (CVPR 2025, from the MinerU group): MinerU2.5-Pro 95.75, MinerU-2.5 93.04, MinerU pipeline 86.47, olmOCR 85.74, Marker 78.44. — [OmniDocBench GitHub](https://github.com/opendatalab/OmniDocBench); [MinerU2.5-Pro paper](https://arxiv.org/pdf/2604.04771)
- Marker scores in the low 50s on olmOCR-Bench's old-scans category. — [Marker GitHub](https://github.com/datalab-to/marker) (via search summary)
- Licenses and hardware:
  - Docling: MIT. Runs locally and air-gapped. CPU works but is slow on long scanned PDFs. First run downloads about 1-2 GB of weights.
  - Marker: code Apache-2.0, weights under modified OpenRAIL-M (free for personal use and companies under $5M). Hosted at $4 or $10 per 1,000 pages.
  - MinerU: Apache-2.0 with extra conditions. GPU build needs 8 GB VRAM and 16 GB RAM.
  - PyMuPDF: AGPL, very fast (7,031 pages in 8 s), no layout understanding.
  - LlamaParse: hosted, about 1.25-1.5 cents/page on the Agentic tier, 10k free credits/month.
  — [LlamaIndex](https://www.llamaindex.ai/insights/best-ai-pdf-parsers)
- Mistral OCR 4 is listed at $4 per 1,000 pages (Document AI tier $5). Google Document AI Enterprise OCR is about $1.50 per 1,000 pages, and its Gemini Layout Parser about $10 per 1,000. A modeled Gemini 2.5 Flash vision-OCR cost is about $0.74 per 1,000 pages (third-party estimate). — [Mistral pricing](https://mistral.ai/pricing/api/); [aicostcheck](https://aicostcheck.com/blog/ai-ocr-document-processing-costs-2026)

**OCR for screens and images**
- Screenpipe uses Apple Vision, Windows native OCR and Tesseract. — [Screenpipe docs](https://docs.screenpipe.com/architecture)
- Immich uses rapidocr. CLIP alone reads some text but not accurately, which drove community requests for a dedicated OCR feature. — [deepwiki](https://deepwiki.com/immich-app/immich/2.5-machine-learning-service); [Immich discussion #3168](https://github.com/immich-app/immich/discussions/3168)
- Obsidian Text Extractor runs Tesseract locally (language files are downloaded on demand) and feeds Omnisearch. Its README warns that PDF extraction often fails, and a review notes no mobile support. Alternatives include OCR Extractor (uses Mistral OCR in the cloud), "VLM OCR" and "AI Image OCR" plugins. — [Text Extractor GitHub](https://www.github.com/scambier/obsidian-text-extractor); [Omnisearch](https://community.obsidian.md/plugins/omnisearch); [OCR Extractor forum post](https://forum.obsidian.md/t/ocr-extractor-extract-text-from-documents-images-etc-as-searchable-markdown/109450); [obsidianstats](https://www.obsidianstats.com/plugins/text-extractor)
- A 2026 arXiv paper benchmarks OCR robustness specifically for RAG ("When Good OCR Is Not Enough"). Its content was not fetched. — [arXiv 2605.00911](https://arxiv.org/pdf/2605.00911)

**Audio**
- Parakeet-TDT-0.6B-v3 is a 600M-parameter model covering 25 European languages with auto language ID. Average WER is 11.97% on FLEURS and 7.83% on MLS. Results against whisper-large-v3 are mixed by language. — [NVIDIA/Canary-Parakeet paper](https://arxiv.org/pdf/2509.14128); [NVIDIA model card](https://build.nvidia.com/nvidia/parakeet-tdt-0_6b/modelcard)
- On the Open ASR Leaderboard, Parakeet TDT 0.6B v3 scores 6.32 WER (English) at RTFx about 3333, and v2 scores 6.05 at RTFx 3386. — [HF blog: Open ASR Leaderboard](https://huggingface.co/blog/open-asr-leaderboard); [arXiv 2510.06961](https://arxiv.org/html/2510.06961v1)
- In a LibriSpeech run on an RTX 5090, whisper-large-v3-turbo scored 1.42%/6.26% WER (clean/other) at 117x RTFx, vs large-v3 at 53x. Whisper covers 99 languages. — [search summary citing benchmark dataset](https://huggingface.co/datasets/witcheer/sovereign-asr-bench)
- faster-whisper ships Silero VAD (`vad_filter=True`, removes silences over 2 s by default) as a hallucination mitigation. — [popularai.org](https://www.popularai.org/p/whisper-hallucinations-during-silence)
- Apple SpeechAnalyzer/SpeechTranscriber (iOS 26/macOS 26) runs on-device:
  - Speed: about 2x Whisper in early tests. A 2026 English benchmark put its WER below Whisper Small at about 1/3 of the processing time.
  - Accuracy: reports conflict (heise says there is a trade-off, 9to5Mac says it matches Whisper).
  - Language coverage is about 30 languages.
  — [AppleInsider](https://appleinsider.com/articles/25/06/18/apple-intelligence-transcription-is-twice-as-fast-as-openais-whisper); [heise](https://heise.de/-10475273); [9to5Mac](https://9to5mac.com/2025/06/18/apple-devices-offer-amazing-speech-to-text-transcription-in-developer-betas-shows-test); [GIGAZINE 2026](https://gigazine.net/news/20260714-apple-speech-analyzer-benchmark/); [hyper.ai](https://hyper.ai/en/stories/f7cc71af96a7107d96de30362b22e820)

**Video**
- NotebookLM handles video only through YouTube captions. No raw video files are processed. — [Google support](https://support.google.com/gemininotebook/answer/16215270)
- Open WebUI routes video uploads only to external extraction engines. — [Open WebUI docs](https://docs.openwebui.com/features/chat-conversations/rag/document-extraction/external)

**Web pages**
- Jina Reader: prepend `r.jina.ai/` to a URL for free use at 20 RPM without a key. A key includes 10M free tokens and 500 RPM (third-party listing). The models, including ReaderLM-v2, are CC-BY-NC 4.0. — [everydev listing](https://www.everydev.ai/tools/jina-reader); [Jina Reader](https://jina.ai/en-US/reader)
- ReaderLM-v2 is a 1.5B-parameter model for HTML-to-Markdown and HTML-to-JSON, supporting 512K tokens and 29 languages. Jina's own chart shows it slightly leading other HTML-to-Markdown libraries. — [Jina blog](https://jina.ai/news/readerlm-v2-frontier-small-language-model-for-html-to-markdown-and-json); [HF model](https://huggingface.co/jinaai/ReaderLM-v2)

### Inferences
- For a home PC with one GPU, a practical stack is:
  - Docling or MinerU for PDFs, with a cloud OCR fallback (Mistral OCR at about $0.004/page) for hard scans.
  - faster-whisper large-v3-turbo with VAD for audio. Parakeet is not suitable for Turkish audio, since Turkish does not appear among its 25 languages.
  - SigLIP2/CLIP embeddings, OCR and EXIF for photos, in the Immich style.
  - Jina Reader, or a local Readability/trafilatura extractor, for web pages.
- A VLM caption per photo is optional. Immich gets good search from embeddings without captions.

### Gaps
- No reliable per-image token cost for VLM captioning was found. It depends on the model's image-token pricing and was not verified.
- Diarization tools (pyannote and others) were not researched beyond Screenpipe's mention of diarization.
- No head-to-head quality comparison of trafilatura, Readability and Jina Reader was found.
- Behavior and quality of Apple Vision `RecognizeDocumentsRequest` (iOS 26) were not found.
- Docling's OmniDocBench score was not in the retrieved table.

## 3. Originals linked to derived text, re-processing, dedup, privacy and redaction

### Takeaway
Mature systems keep the original media and store derived text separately with a timestamp or ID link: Screenpipe (SQLite rows pointing to frame and audio files) and Immich (asset plus ML-derived rows, re-runnable jobs). Re-processing when models improve is explicit only in Immich's job reruns. Dedup is mostly frame-level (Screenpipe). Privacy filtering exists (Recall, and Screenpipe PII redaction), but independent tests show leaks.

### Cited Findings
- Screenpipe stores originals (JPEG/MP4 frames, audio chunks) in the data folder and derived OCR text and transcripts in SQLite. It skips identical frames. PII redaction is listed as a processing step without detail. — [Screenpipe docs](https://docs.screenpipe.com/architecture)
- Screenpipe's SQLite schema reportedly uses FTS5 full-text indexes on OCR text (secondary source, may be outdated). — [mintlify screenpipe architecture](https://mintlify.com/screenpipe/screenpipe/architecture)
- Immich lets an admin re-run Smart Search jobs (Administration > Jobs) after a model change, regenerating embeddings from the original photos. — [serverman guide](https://www.serverman.co.uk/?p=4819)
- Recall encrypts its semantic-index vectors in a VBS Enclave and filters sensitive snapshots on the NPU, but the filter misses some private-browsing modes and remote desktops. — [Windows blog 2024](https://blogs.windows.com/windowsexperience/2024/09/27/update-on-recall-security-and-privacy-architecture/); [Kaspersky](https://www.kaspersky.com/blog/recall-2025-risks-benefits/53407/)
- Rewind/Limitless users had to export or delete data before shutdown dates, which shows the lock-in risk of closed life-logging services. — [9to5Mac](https://9to5mac.com/2025/12/05/rewind-limitless-meta-acquisition/)
- Docling outputs lossless JSON (the full document structure), which helps re-derive chunks later without re-parsing. — [LlamaIndex](https://www.llamaindex.ai/insights/best-ai-pdf-parsers)

### Inferences
- The robust pattern:
  - Keep the immutable original.
  - Store derived artifacts (OCR text, transcript, caption, embedding) with the extractor name and version.
  - Make extraction an idempotent job keyed by content hash, so you can dedup by hash and re-run selectively when a better model arrives.
- No system found documents per-artifact model-version tracking. This is a design choice the project should make itself.

### Gaps
- No documentation was found on content-hash dedup across sources (e.g. the same PDF arriving from phone and web) in any of these systems.
- Screenpipe's redaction method and retention controls were not described in the fetched page.

## 4. Phone capture paths

### Takeaway
iPhone capture almost always runs through iOS Shortcuts or the share sheet. The phone either transcribes on-device (Apple speech, Aiko, Whisper apps) or uploads the raw file to a home server or sync folder (Nextcloud, n8n webhook, Obsidian vault), where Whisper and parsing run. NotebookLM and recall.it use their own share and import flows to the cloud.

### Cited Findings
- An Obsidian forum Shortcut transcribes a Voice Memo on-device with Aiko in two taps from Voice Memos. — [Obsidian forum: iPhone Voice Memo -> Obsidian](https://forum.obsidian.md/t/iphone-voice-memo-obsidian/63540)
- The Obsidian Whisper plugin can be triggered from Shortcuts via URL commands. It works on mobile and accepts any Whisper-compatible API, including a self-hosted one. — [Whisper plugin](https://community.obsidian.md/plugins/whisper); [README](https://raw.githubusercontent.com/nikdanilov/whisper-obsidian-plugin/main/README.md)
- An n8n template takes iOS meeting notes to Obsidian with local AI transcription. — [n8n workflow 10482](https://n8n.io/workflows/10482-submit-ios-meeting-notes-to-obsidian-using-local-ai-transcription/)
- In a Vikunja community setup, a Shortcut uploads memos to self-hosted Nextcloud, and a Python script on a home server processes them (the author used hosted Whisper). — [Vikunja community](https://community.vikunja.io/t/voice-to-structured-vikunja-tasks-offline-first-ai/4109)
- voxmd (PyPI) chains transcribe (Whisper), extract and render steps into dated Markdown notes, with Ollama support. — [voxmd](https://pypi.org/project/voxmd/)
- Apple's iOS 26 SpeechAnalyzer enables fast on-device transcription before upload. — [MacStories via MacRumors](https://www.macrumors.com/2025/06/18/apple-transcription-api-faster-than-whisper/)

### Inferences
- For a native iPhone app backed by a home PC, the cleanest design is:
  - A share-sheet extension plus an App Intent (Shortcuts) that uploads the original file (photo, screenshot, PDF, audio, URL) to the PC with a capture timestamp and location.
  - Optionally, an on-device first pass (Apple speech, Vision OCR) for instant feedback.
  - The PC re-processes with stronger models and writes sidecar Markdown.
- Screenshots and photos benefit from keeping EXIF (time, GPS) as metadata alongside OCR text.

### Gaps
- No source evaluated automatic import of the iPhone photo library (PhotoKit) into a personal knowledge base, apart from Immich's own mobile backup app, which was not researched here.

## 5. Failure modes and costs

### Takeaway
The main failure modes:
- Whisper hallucinating text on silence or noise. Mitigate with VAD.
- PDF parsers failing on old scans and complex tables, or returning empty text (Obsidian Text Extractor).
- Privacy filters leaking (Recall).
- Vendor shutdowns (Rewind/Limitless, possibly Mem).

Costs are modest for one user. Local stacks need about an 8 GB VRAM GPU for MinerU, while Docling and Tesseract run on CPU. Screenpipe uses about 5-10 GB/month and 600 MB RAM. Cloud OCR costs $1.5-10 per 1,000 pages.

### Cited Findings
- A 2024 Cornell study found Whisper hallucinated in about 1.4% of audio segments, more often for speakers with long non-vocal pauses (aphasia). — [arXiv 2402.08021](https://arxiv.org/pdf/2402.08021.pdf)
- A 2025 paper studies Whisper hallucinations induced by non-speech audio. — [arXiv 2501.11378](https://arxiv.org/pdf/2501.11378)
- VAD filtering (Silero in faster-whisper) reduces hallucinations, but an over-aggressive threshold drops quiet speech. — [popularai.org](https://www.popularai.org/p/whisper-hallucinations-during-silence)
- Marker performs poorly on old and degraded scans (low 50s on olmOCR-Bench old-scans). Docling trails on dense tables and complex reading order and gives no confidence scores. — [LlamaIndex](https://www.llamaindex.ai/insights/best-ai-pdf-parsers)
- Obsidian Text Extractor often returns empty text for PDFs. — [GitHub](https://www.github.com/scambier/obsidian-text-extractor)
- The Recall sensitive-info filter misses some cases. — [Kaspersky](https://www.kaspersky.com/blog/recall-2025-risks-benefits/53407/)
- Hardware and cost reference points:
  - MinerU GPU build: 8 GB VRAM and 16 GB RAM.
  - Docling: about 1-2 GB of weights, slow on CPU for long scans.
  - Screenpipe: 5-10% CPU, about 600 MB RAM, 5-10 GB/month disk.
  - Recall: a 40 TOPS NPU.
  — [LlamaIndex](https://www.llamaindex.ai/insights/best-ai-pdf-parsers); [Screenpipe docs](https://docs.screenpipe.com/architecture); [Microsoft Learn](https://learn.microsoft.com/windows/client-management/manage-recall)
- Cloud OCR: Mistral OCR 4 is $4 per 1,000 pages. Google Document AI OCR is about $1.50 per 1,000. LlamaParse Agentic is about $12.5-15 per 1,000. — [Mistral](https://mistral.ai/pricing/api/); [aicostcheck](https://aicostcheck.com/blog/ai-ocr-document-processing-costs-2026); [LlamaIndex](https://www.llamaindex.ai/insights/best-ai-pdf-parsers)
- Apple SpeechTranscriber was very slow in some early-beta cases (14+ s). — [Apple Developer Forums](https://developer.apple.com/forums/thread/795924)
- The NotebookLM source cap (50 per notebook on the base tier) limits it as a whole-life knowledge base. — [Google](https://support.google.com/notebooklm/answer/16213268)

### Inferences
- For one user, the dominant cost is GPU time and disk, not API fees. Even 10,000 scanned pages through Mistral OCR would cost about $40.
- The biggest quality risks to label honestly in a product: silent transcription hallucinations, and OCR or parse errors that look like real text. Keeping the original reachable from every search hit is the main safeguard.

### Gaps
- No quantitative data was found on VLM captioning token costs, or on captioning error and hallucination rates for personal photos.
- No independent accuracy data exists for Screenpipe's OCR or transcripts.
