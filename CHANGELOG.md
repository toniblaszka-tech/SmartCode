# Changelog

## Unreleased – Blender AI

- New 3D method "Blender AI" next to Auto, Meshy and Tripo. A connected model (ChatGPT, Claude, Gemini … or Auto) plans the scene and writes a bpy script; the Worker Server runs it in a real headless Blender (validated, isolated, time/memory-limited), errors go back to the model (up to 3 attempts), and the GLB opens in the existing viewer and Studio.
- Auto routing: technical, architectural and parametric models → Blender; organic and photorealistic subjects → Meshy/Tripo – only among methods that are really available.
- Follow-up changes continue the saved .blend instead of rebuilding; every result is a scene version that can be restored.
- Exports from Blender: original .blend, FBX, USDZ, Cycles PNG and MP4 (plus the existing GLB/glTF/OBJ/STL/USDZ exports).
- Live progress only from real events (model output, Blender phases, render frames); server jobs continue while the app is closed, interrupted AI steps wait for "Continue" (no automatic extra cost).
- Settings › 3D Studio › Blender AI: worker and Blender status, network isolation, controlling model, generation and render quality, time limit, cost note.

## Unreleased – Dynamic UI Engine, DeepSearch 2.0, motion

- Dynamic UI: answers can contain native components (`smartui` blocks) – interactive tables (sort, filter, horizontal scroll), bar/line/pie charts with tap-to-inspect, key figures, comparisons, timelines, maps, calculators (safe formula parser, no code execution), source cards, checklists, accordions, forms (sent only on tap), progress bars, info cards, code previews. Validated schema with readable text fallback; placeholder while streaming; stored with the chat; export as CSV, Excel, JSON, Markdown, PDF and image. Toggle in Settings › Dynamic answers.
- DeepSearch 2.0: Research Manager, Search, Crawler, Analysis, Fact-Checking, Source Review, Synthesis and Visualization agents. Official search APIs (Brave, Tavily, SearXNG) plus Wikipedia and OpenAlex; robots.txt, per-host pacing, retries, no private networks, URL and near-duplicate detection, BM25 and on-device embeddings, source tiers, cross-domain corroboration, model fact check, early stop when sources suffice. Modes Quick (20), Standard (100), DeepSearch (1,000), Ultra (10,000 on the Worker Server) and Auto; time, token and cost limits. Live card with real counters, pause and cancel; cited answers with clickable [n] links and a verified source list; research export.
- Worker Server: new job `research.crawl` with SSE progress, pause/resume and DNS-checked SSRF protection.
- Motion: one AnimationManager for drawer, tabs, menus, theme cross-fade, messages, composer growth, expanding steps and components; Reduce Motion uses short fades.

## Unreleased – Prompt Intelligence

- Messages are analysed and optimised by a fast model of the same provider before they are sent (modes Off, Fast, Smart, Advanced, Auto – default Auto). Greetings, code-only messages and error logs are sent unchanged.
- Code is masked and never sent to the optimiser; numbers, paths, identifiers, flags and quotes are verified – otherwise the original is sent. Timeouts and errors fall back to the original.
- Live status: "Analysing prompt…", "Checking context…", "Optimising prompt…", "AI is processing your request…".
- ✦ under a message: view, copy and compare original and sent prompt. Optional confirmation before sending, with editing. Own optimisation instructions.
- Agents' goals are optimised too; the "sent data" view names the optimiser model.

## Unreleased – Coding workspace

- Code blocks: "Explain" button plus Improve, Write tests and Find bugs.
- Projects: import single files or whole ZIP archives (also from the chat's + menu); the AI now receives the project's file tree and the most relevant file contents within the model's context budget.
- Proposed changes: in project chats, files in an answer are compared with the project; review each file as a diff and accept changes hunk by hunk.
- Error help: pasted errors and stack traces are detected; answers follow cause → fix → why → prevention.
- Quick actions on the start screen (write a function, fix an error, tests, improve, website, explain).
- Move a chat into a project from the chat's project menu.
- Transparency: every answer records what was sent to which provider (hand icon under the answer); privacy page summarises Keychain storage and consent.

## Unreleased – Stability

- Chats no longer break off after a few messages: lost connections and timeouts are retried quietly; a cut-off answer is continued exactly where it stopped (automatically when you come back or are online again, or with "Continue").
- Answers keep running while you switch apps (iOS 26 continued processing task where permitted, otherwise extra background time) and while you open other chats.
- Fixed crashes when a failed answer was removed while on screen, when a chat was deleted during an answer, and when SwiftData objects were read after deletion.
- Streaming is lighter: no syntax colouring or caching of partial text while an answer is written.
- Notification when an answer finishes in the background; offline banner; scroll-to-bottom button that does not pull you down while reading; drafts are kept per chat.
- Crash and hang reports from iOS (MetricKit) in Settings › Advanced › Diagnostics, stored on the device only.

## Unreleased
- Connectors (MCP) like Claude/ChatGPT: GitHub, Context7, DeepWiki, Microsoft Learn, Cloudflare Docs, Hugging Face, Notion, Linear, Sentry, Vercel, Supabase, Stripe, custom servers; OAuth with dynamic registration; approval sheet for write actions.
- Tool calling for OpenAI (Responses), Anthropic and OpenAI-compatible providers, incl. echoing reasoning/thinking items.
- Thinking effort picker (Auto, Low … Max) mapped per model (GPT-6 Astra up to max, Claude adaptive thinking + effort).
- Project export: files from answers as ZIP, live website preview, file browser; /website and /project plugins.
- CI runs SmartCodeKit tests (incl. live MCP servers) after the build.

## [1.0.0] – 2026-12-16 (Entwicklungsstand, noch nicht veröffentlicht)

### Hinzugefügt
- SmartCodeKit: Modelle, `AIProvider`, ProviderRegistry, SSE-Parser, HTTP-Transport.
- OpenAIProvider: Sign in with ChatGPT (Abonutzung über Responses API, `store:false`/`stream:true`) und offizielle API mit eigenem Schlüssel.
- AnthropicProvider: offizielle Claude API mit eigenem Schlüssel. Abo-Status transparent als „nicht verfügbar“.
- OAuth: PKCE, dynamische Client-Registrierung, ID-Token-Prüfung (JWKS), Token-Manager mit gemeinsamem Refresh, mehrere Konten.
- Smart Engine: Task Classifier, Capability Registry, Model Router mit Begründung, Cost/Usage Manager, Fallback, Context Manager, Execution Planner, Health Monitoring.
- Agenten: 8 integrierte Agenten, eigene Agenten, Planvalidierung, Orchestrator (parallel, Abhängigkeiten, Retries, Timeouts, Kosten, Pause, Abbruch), Work-Pipeline, Datei-Extraktion.
- iOS-App: Chat, Composer, Modellauswahl, Sidebar, Einstellungen (alle Bereiche), Projekte, Work-Modus, Memory, Face ID, Diktat, TTS, App Shortcuts, DE/EN, App-Icon, Liquid Glass ab iOS 26.
- Worker Server: Fastify, BullMQ, Redis, PostgreSQL, SSE, Docker-Sandbox, Token-Auth, Rate Limiting, Audit-Log, Docker Compose.
- Tests: SmartCodeKit (Provider, Auth, Engine, Agenten), App-Logik, UI-Tests, Backend (20 Tests inkl. Integration).
- Dokumentation.

### Bekannt
- Swift-Code ist noch nicht in Xcode kompiliert (in Linux-Umgebung entwickelt).
