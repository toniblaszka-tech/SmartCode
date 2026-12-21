# SmartCode – Produktfilm „The Next Generation of AI“

Eigenständiges Remotion-Projekt (React, TypeScript, Three.js / React Three Fiber, SVG, FFmpeg).
Der App-Quellcode von SmartCode wurde nicht verändert.

## Inhalt

| # | Szene | Zeit | Datei |
|---|-------|------|-------|
| 1 | Introducing SmartCode – Partikel formen das Logo, iPhone, Fahrt ins Display | 0:00–0:08 | `src/scenes/S01Intro.tsx` |
| 2 | API Connections – 3D-Anbieternetz, echter 5-Schritte-Verbindungsablauf | 0:08–0:20 | `S02Api.tsx` |
| 3 | SmartCode Engine – Prompt → Engine-Kern, 8 Schritte, Modell-Routing (Beispiel) | 0:20–0:32 | `S03Engine.tsx` |
| 4 | Multi-Agent – Manager delegiert an 7 Agenten, sammelt Ergebnisse; echte Agentenliste | 0:32–0:44 | `S04Agents.tsx` |
| 5 | Server-Side Execution – App schließen, Job läuft weiter, Benachrichtigung | 0:44–0:55 | `S05Server.tsx` |
| 6 | Remote Infrastructure – eigener Worker Server, Freigabe-Dialog (Allow / Deny) | 0:55–1:05 | `S06Remote.tsx` |
| 7 | Beyond a Chatbot – Funktionswand (DeepSearch, Projekte, Dev-Tools, 3D Studio …) | 1:05–1:15 | `S07Features.tsx` |
| 8 | Security & Control – Privacy & Security, Usage & Costs (Demodaten) | 1:15–1:24 | `S08Security.tsx` |
| 9 | SmartCode for Windows – Coming Soon (Konzeptvorschau, geplante Funktionen) | 1:24–1:37 | `S09Windows.tsx` |
| 10 | Final Reveal – Architektur-Konstellation → Logo, iPhone, Schlusszeilen | 1:37–1:45 | `S10Final.tsx` |

Gesamtlänge 105 s (6300 Frames @ 60 fps). Szenentabelle: `src/Film.tsx`.

## Ehrlichkeit / Datenschutz
* Alle UI-Texte sind die offiziellen englischen Strings aus `Resources/Localizable.xcstrings`, nachgebaut nach den SwiftUI-Views.
* Nur neutrale Demodaten: `gateway.example.com`, `worker.example.com`, `mcp.example.com`, maskierte Schlüssel, keine Namen/E-Mails/echten Chats/Server.
* Engine wird als Orchestrierung dargestellt (nutzt verbundene Modelle), nicht als eigenes Sprachmodell. Routing ist als „Example routing“ gekennzeichnet.
* Szene 6: Die App hat keine VPS-/SSH-/Deploy-Verwaltung. Gezeigt werden daher der echte optionale **Worker Server** und der echte **Tool-Freigabedialog** (Allow / Deny / Always allow) statt „deploy“.
* Nicht beworben: Code-Ausführung im Sandbox-Worker (in Produktion deaktiviert) und Blender-Jobs.
* Eine Live-Animation in der Chat-Sidebar existiert in der App nicht und wird nicht gezeigt; stattdessen die echte iOS-Benachrichtigung.
* Sicherheit: nur die Aussagen der App selbst (Keychain, HTTPS zum Anbieter, Zustimmung beim Anbieterwechsel, keine Analytics, Face-ID-Sperre, Audit-Log, Freigabe für Tools). Usage-Zahlen sind als „DEMO DATA“ markiert.
* Windows: dauerhaft „CONCEPT PREVIEW · NOT FINAL“, Funktionen ausschließlich als „Planned features“, kein Datum.

## Audio
`scripts/make_audio.py` erzeugt Musik und Sounddesign vollständig synthetisch (NumPy/SciPy, keine Samples):
`public/audio/soundtrack.wav` (Mix), `music.wav`, `sfx.wav` (Stems).

## Sprecher
`voiceover_en.txt` / `voiceover_de.txt` mit Timecodes und ElevenLabs-Copy-Paste-Block.
Fertige Stimme einmischen (Musik duckt automatisch):
```bash
scripts/add_voice.sh voice.mp3 3.0 16x9
```

## Rendern
```bash
npm install
python3 scripts/make_audio.py
REMOTION_BROWSER=/pfad/zu/chrome-headless-shell ./render.sh preview   # 1920×1080 @ 30 fps
REMOTION_BROWSER=/pfad/zu/chrome-headless-shell ./render.sh 16x9      # 3840×2160 @ 60 fps (+ NoAudio)
REMOTION_BROWSER=/pfad/zu/chrome-headless-shell ./render.sh 9x16      # 2160×3840 @ 60 fps (+ NoAudio)
scripts/qc.sh export/*.mp4
```
Vorschau im Studio: `npx remotion studio`.
