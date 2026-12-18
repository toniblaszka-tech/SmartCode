# Worker Server

Optionaler, selbst gehosteter Dienst für lange Hintergrundaufgaben und isolierte Code-Ausführung.
Normale Chats brauchen ihn nicht.

## Komponenten

| Teil | Technologie |
|---|---|
| API | Fastify 5 (TypeScript, Node 22) |
| Queue | BullMQ 5 auf Redis 7 |
| Datenbank | PostgreSQL 16 (Jobs, Events, Audit-Log, LLM-Kosten) |
| Live-Fortschritt | Server-Sent Events (`/v1/jobs/:id/events`): Backlog aus der DB, dann live über Redis Pub/Sub, `Last-Event-ID` wird unterstützt |
| Isolation | Je Job ein Docker-Container: `--network none`, `--read-only`, `--cap-drop ALL`, `no-new-privileges`, User 1000, Limits für CPU, RAM und PIDs, tmpfs `/tmp`, nur der eigene Workspace beschreibbar, Image-Allowlist, Zeitlimit, Workspace wird danach gelöscht |
| Wiederherstellung | BullMQ erkennt hängende Jobs eines abgestürzten Workers und stellt sie erneut ein. LLM-Jobs werden mit Backoff wiederholt |

## API

Alle `/v1/*`-Routen verlangen `Authorization: Bearer <token>`.

| Methode | Pfad | Zweck |
|---|---|---|
| GET | `/healthz` | Liveness (ohne Auth, ohne Details) |
| GET | `/v1/health` | Status, Version, Queue-Zahlen, Ressourcen |
| POST | `/v1/jobs` | Job anlegen (`sandbox.exec` oder `llm.complete`) |
| GET | `/v1/jobs` | Liste |
| GET | `/v1/jobs/:id` | Status/Ergebnis |
| GET | `/v1/jobs/:id/events` | SSE-Fortschritt |
| POST | `/v1/jobs/:id/cancel` | Abbrechen (wartend: entfernen, laufend: Container stoppen) |

Beispiel:

```json
POST /v1/jobs
{ "type": "sandbox.exec",
  "payload": { "image": "node:22-alpine", "commands": ["npm test"],
               "files": [{ "path": "package.json", "content": "…" }], "timeoutSeconds": 300 } }
```

## Sicherheit

- Tokens werden serverseitig nur als SHA-256-Hash gespeichert (`WORKER_TOKEN_HASHES`) und in konstanter Zeit geprüft.
- Rate Limiting pro Token, Body-Limit 12 MB, Eingabevalidierung mit zod (Pfade, Anzahl, Größe).
- Logs und Audit-Log werden redigiert (Schlüssel, Bearer-Tokens, JWTs).
- **Docker-Socket = Root-Rechte auf dem Host.** Den Worker auf einer eigenen VM betreiben oder rootless Docker nutzen.
- Nur über HTTPS veröffentlichen (Reverse Proxy). Die App lehnt in Release-Builds `http://` ab.

## LLM-Jobs und Abonnements

`llm.complete` nutzt **nur** offizielle APIs mit API-Schlüsseln, die der Server-Betreiber hinterlegt. Die Abrechnung
läuft über diesen Schlüssel. Ab Werk ist es aus (`LLM_DAILY_BUDGET_USD=0`). Mit Budget gelten Tageslimit und
Job-Limit, geprüft **vor** dem Aufruf.

Abo-Zugangsdaten werden **nicht** an den Server übertragen:
- Claude-Abos dürfen generell nicht von Drittanbietern genutzt werden.
- Für ChatGPT verlangt OpenAI pro Host eine eigene `ext_agent_host_id`, und die Übertragung von SIWC-Zugangsdaten
  auf selbst gehostete VMs ist eigens geregelt. Das ist noch nicht umgesetzt. Bis dahin laufen Abo-Anfragen nur
  direkt aus der App.

## DeepSearch-Jobs (`research.crawl`)

Große Recherchen (Modus DeepSearch und Ultra, bis 10.000 Seiten) laufen als Job auf dem Worker. Der Worker
**sucht, lädt und bewertet** Seiten, ruft aber **kein KI-Modell** auf und bekommt **keine Schlüssel der App**.
Planung, Faktenprüfung und die Antwort übernimmt die App mit dem Modell des Nutzers.

- Suchquellen: offizielle APIs `BRAVE_API_KEY`, `TAVILY_API_KEY` oder `SEARXNG_URL` (Kosten trägt der Inhaber des
  Schlüssels) sowie kostenlos Wikipedia und OpenAlex.
- Crawler: robots.txt (längste Regel gewinnt, Crawl-delay), Pause pro Host, Wiederholungen bei 429/5xx,
  6-MB-Grenze, nur HTML/Text (PDFs liest nur die App), SSRF-Schutz mit DNS-Prüfung bei jedem Redirect.
- Fortschritt: SSE-Ereignisse `research` mit echten Zählern; `POST /v1/jobs/:id/pause|resume|cancel`.
- Grenzen: `RESEARCH_MAX_PAGES` (Standard 10000), `RESEARCH_CONCURRENCY` (16), `RESEARCH_ENABLED=false` schaltet ab.

## Blender AI (`blender.run`)

Eine verbundene KI (ChatGPT, Claude, Gemini …) schreibt ein `bpy`-Skript, der Worker führt es mit einem echten Blender ohne Oberfläche aus und gibt Fehler (Art, Zeile, Code) an die App zurück; die App lässt die KI bis zu 3-mal korrigieren. Ergebnis: `model.glb` (Vorschau/Studio) und `model.blend` (Original für Blender am Computer, Basis für spätere Änderungen). FBX, USDZ, OBJ, STL, Cycles-PNG und MP4 werden auf Anfrage aus der gespeicherten `.blend` erzeugt.

**Ablauf je Durchlauf:** Validierung (AST-Prüfung, `blender/validator.py`) → Ausführung mit eingeschränkten Builtins (`blender/harness.py`) → Prüfung (Objekte, Dreiecke, Materialien, Animation, ungültige Transformationen) → Export → optional Rendern. Fortschritt kommt ausschließlich aus echten Ereignissen von Blender (`event: blender`).

**Sicherheit**

- Skripte dürfen nur `bpy, bmesh, mathutils, math, random, colorsys, itertools, functools` importieren; verboten sind u. a. `open/eval/exec/getattr`, private Attribute, Dateipfade, `bpy.app`, `bpy.utils`, `bpy.ops.wm/script/render/export_*/import_*/file/image`, Texte und Bibliotheken. Speichern/Export/Render macht nur das Harness.
- Blender startet mit `--factory-startup --disable-autoexec` (keine Add-ons, keine Autorun-Skripte) und einer leeren Umgebung (nur PATH/HOME/TMPDIR/LANG – keine Tokens, keine Schlüssel).
- Limits: Zeit (`BLENDER_MAX_SECONDS`, Abbruch mit SIGKILL der ganzen Prozessgruppe), Speicher (`ulimit -v`, `BLENDER_MEMORY_MB`), CPU-Zeit, Dateigröße, höchstens 3 Mio. Dreiecke, 240 Render-Frames.
- Netzwerk: lokal per `unshare -rn` (wenn der Kernel unprivilegierte Namespaces erlaubt – der Status steht in `/health` und in der App), im Docker-Modus `--network none`, schreibgeschützt, `cap-drop ALL`, Benutzer 1000. Der Compose-Dienst `blender-worker` hängt nur am internen Netz.
- Dateien liegen unter `DATA_DIR/blender/<job>/out`, sind nur mit Token abrufbar und werden nach `BLENDER_RETENTION_DAYS` gelöscht (die App behält ihre Kopie der `.blend`).

**Server-Ressourcen (Empfehlung)**

| | Minimum | Empfohlen |
|---|---|---|
| CPU | 2 vCPU | 4 vCPU |
| RAM | 4 GB | 8 GB |
| Speicher | 10 GB (Blender ≈ 1 GB + Ergebnisse) | 30 GB |
| GPU | nicht nötig (Cycles CPU) | optional |

Kleine Szenen brauchen auf 2 vCPU ca. 5–30 s, Cycles-Renderings und MP4 je nach Qualität 30 s bis mehrere Minuten. Kostenlose Tarife mit 512 MB RAM (z. B. Render Free) reichen für Blender **nicht**.

**Starten**

```bash
docker compose --profile blender up -d --build        # API + Blender-Worker (Blender 4.5 LTS)
# oder ohne Docker: BLENDER_MODE=local BLENDER_PATH=/opt/blender/blender ROLE=worker node dist/index.js
```

Variablen: `BLENDER_MODE` (disabled|local|docker), `BLENDER_PATH`, `BLENDER_IMAGE`, `BLENDER_MAX_SECONDS` (900), `BLENDER_MEMORY_MB` (8192), `BLENDER_CPUS` (2), `BLENDER_CONCURRENCY` (1), `BLENDER_RETENTION_DAYS` (14).

**Kosten:** Blender ist kostenlos (GPL). Kosten entstehen nur durch KI-Aufrufe mit API-Schlüsseln (die App zeigt vor dem Start eine Schätzung für bis zu 3 Versuche; über Abos keine Zusatzkosten pro Aufruf) und durch den Server selbst.

## Hintergrund und iOS

iOS beendet Apps im Hintergrund nach kurzer Zeit. Work-Aufgaben, die nach dem Schließen der App weiterlaufen
sollen, müssen daher als Server-Jobs laufen. Für Push-Benachrichtigungen bei Jobende ist eine APNs-Anbindung
(Schlüssel, Device-Token-Registrierung) nötig. Sie ist vorbereitet (Einstellung „Mitteilungen“), aber
serverseitig noch nicht implementiert.

## Konfiguration

Siehe `.env.example` im Projektwurzelverzeichnis.

## Tests

```bash
cd Backend
npm test                     # Unit + API (mit Fakes)
TEST_DATABASE_URL=postgresql://user@127.0.0.1:5432/db TEST_REDIS_URL=redis://127.0.0.1:6379 npm test   # + Integration
```
