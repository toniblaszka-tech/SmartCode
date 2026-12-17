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
