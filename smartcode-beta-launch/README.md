# SmartCode – Official Beta Launch (Trailer, 65 s)

Eigenständiges Remotion-Projekt (React, TypeScript, Three.js / React Three Fiber, SVG, FFmpeg),
zwei vollständige Sprachfassungen (EN / DE) in 16:9 und 9:16.
Der App-Quellcode von SmartCode wurde nicht verändert.

## Szenen

| # | Szene | Zeit | Datei |
|---|-------|------|-------|
| 1 | The Beginning – Partikel formen das Logo | 0:00–0:07 | `src/scenes/B1Beginning.tsx` |
| 2 | Introducing SmartCode – iPhone mit Kamerafahrt, Chat / Sidebar / Projekte / Modellauswahl schweben heraus | 0:07–0:15 | `B2Introducing.tsx` |
| 3 | Connected Intelligence – Anbieter docken per API-Datenstrom an die Engine, danach Manager + 7 Agenten | 0:15–0:24 | `B3Connected.tsx` |
| 4 | Discover More – Kamerafahrt durch 11 Funktionen, jede mit eigener Animation | 0:24–0:35 | `B4Discover.tsx` |
| 5 | The Beta Is Here – alles fällt ins Logo, Schwarzbild, Stille, Einschlag, „SMARTCODE BETA“ | 0:35–0:45 | `B5Beta.tsx` |
| 6 | Shape the Future – Beta-Badge, Kreislauf Entdecken → Testen → Feedback → Verbessern, Hinweis „Fehler möglich“ | 0:45–0:52 | `B6Shape.tsx` |
| 7 | Windows – Coming Soon – iPhone → Monitor, Konzeptvorschau mit Datenstrom | 0:52–0:57 | `B7Windows.tsx` |
| 8 | Final Reveal – Logo, „Intelligence without limits.“, „Join the Beta.“ | 0:57–1:05 | `B8Final.tsx` |

3900 Frames @ 60 fps. Szenentabelle: `src/Beta.tsx`, Kompositionen: `src/Root.tsx`
(`SmartCodeBeta-EN-16x9`, `SmartCodeBeta-EN-9x16`, `SmartCodeBeta-DE-16x9`, `SmartCodeBeta-DE-9x16`).

## 30-Sekunden-Fassung
`src/cut30.json` legt pro Szene fest, ab welchem Bild sie einsteigt (`off`) und wie schnell sie läuft (`speed`).
Kompositionen `SmartCodeBeta30-{EN|DE}-{16x9|9x16}` (1800 Frames), Musik `CUT=30 python3 scripts/make_audio.py`
(→ `soundtrack_30.wav`), Export `CUT=30 ./render.sh all` → `export/SmartCode_Beta_30s_*.mp4`.
Sprechertexte: `voiceover_30s_en.txt` / `voiceover_30s_de.txt`; einmischen mit `CUT=30 python3 scripts/add_voice_scenes.py …`.

## Hook-Trailer (16 s)
Für TikTok, Reels und Shorts: Problem („Too many AI apps?“) → Logo-Slam → Montage im 120-BPM-Takt mit großen Schlagworten
→ Beta-Reveal → „Join the Beta.“ mit Hinweis „Beta · in active development“.
Code: `src/Hook.tsx`, `src/hook/` (Chaos-Szene, Logo-Slam, Kinetic-Typo); die Montage nutzt die Trailer-Szenen mit eigenem Startpunkt und Tempo.
Musik: `python3 scripts/make_hook_audio.py` (→ `public/audio/hook.wav`). Export: `CUT=hook ./render.sh all` → `export/SmartCode_Hook_*.mp4`.
Sprechertexte: `voiceover_hook_en.txt` / `voiceover_hook_de.txt`; einmischen mit `CUT=hook python3 scripts/add_voice_scenes.py …`.
Die Werkzeug-Fenster in der Chaos-Szene tragen nur allgemeine Bezeichnungen (Chat, Code, Notes …), keine echten Produkte.

## Hook-Trailer 2 „POV“ (17,5 s, TikTok 9:16)
App-Umschalter wischt durch fünf KI-Tools („POV: 1 task. 5 AI apps.“) → „Or…“ → Logo-Slam „…just one.“ → Montage
(„Just ask.“, „Your models.“, „8 AI agents.“, Search/Code/Create/Remember, Windows-Teaser als Konzeptvorschau) → Beta-Reveal.
Variante `v2` in `src/Hook.tsx`, Intro `src/hook/V2Switch.tsx`, Musik `VARIANT=v2 python3 scripts/make_hook_audio.py` (→ `hook2.wav`),
Export `CUT=hook2 FORMATS=9x16 ./render.sh all` → `export/SmartCode_Hook2_POV_{EN|DE}_9x16.mp4`.
Sprechertexte: `voiceover_hook2_en.txt` / `voiceover_hook2_de.txt`.

## Hook-Trailer 3 „10 Dinge. EINE App.“ (28 s, TikTok 9:16, Phonk-Beat)
Listicle mit Köder „(warte auf #10)“: #1 Modellwahl, #2 eigene API-Schlüssel, #3 8 KI-Agenten, #4–#9 DeepSearch, Entwickler-Tools,
3D-Studio, Gedächtnis, Plugins & Skills, Geplante Aufgaben → Build-up „#10 – Gleich…“ → Schwarzbild → Beta-Reveal (#10)
→ Entdecken/Testen/Mitgestalten (mit „Fehler möglich“) → Windows-Teaser (Konzeptvorschau) → „Werde Beta-Tester.“
144 BPM (25 Frames pro Schlag), jede Nummer landet auf einem Takt, Zoom-Puls auf jedem Kick.
Variante `v3` in `src/Hook.tsx`, Intro/Build-up `src/hook/V3Intro.tsx`, Beat `python3 scripts/make_phonk_audio.py` (→ `hook3.wav`),
Export `CUT=hook3 FORMATS=9x16 ./render.sh all` → `export/SmartCode_Hook3_10Things_{EN|DE}_9x16.mp4`.
Sprechertexte: `voiceover_hook3_en.txt` / `voiceover_hook3_de.txt`.

## Weihnachtsgruß (22 s, TikTok 9:16, EN/DE)
Schneefall, Weihnachtsbaum aus Lichtpunkten → „Geschenkideen? Einfach fragen.“, „Rezepte? DeepSearch.“,
„Feiertage planen? Geplante Aufgaben.“, „8 KI-Agenten. Dein KI-Team.“ → „Danke, dass ihr SmartCode mit uns gestaltet.“
→ Logo, „Frohe Weihnachten & einen guten Rutsch.“, Beta-Hinweis. Keine Termine, keine neuen Behauptungen.
Musik: eigene Spieluhr-Fassung von „Jingle Bells“ (Pierpont 1857, gemeinfrei), `python3 scripts/make_xmas_audio.py`.
Variante `v5` in `src/Hook.tsx`, Szenen in `src/xmas/Xmas.tsx`, Export `CUT=xmas FORMATS=9x16 ./render.sh all`.

## Song-Schnitte (eigener Song des Nutzers, wird nie committet)
Die Hooks sind auf ein 144-BPM-Raster gebaut. `scripts/song_cut.sh` rechnet das gerenderte Video auf das Song-Tempo um
(setpts) und legt mit `scripts/mix_song.py` den Song darunter (Stille im Schwarzbild, Einschläge, −14 LUFS).
Zusätzlich entsteht eine Fassung ohne Ton, um den Sound direkt in TikTok hinzuzufügen.
- Hook 3, 27,6 s: `scripts/song_cut.sh SONG.mp3 48.662 148 TwoFaced`
- Hook 4 „lang“, 58,4 s: `CUT=hook4 FORMATS=9x16 ./render.sh all`, dann `VARIANT=v4 scripts/song_cut.sh SONG.mp3 48.662 148 TwoFaced`
  Aufbau auf die 32 Drop-Takte: Chaos-Intro → „Meet SmartCode.“ → 14 Funktionen (ein Takt je Funktion) → „ABER… das Beste:“
  → Schwarzbild → Beta-Reveal → Halbtakt-Recap → Windows-Vorschau → „10 KI-Anbieter. 8 Agenten. 1 App.“ → Endkarte im Breakdown.
Startpunkt 48,662 s und 148 BPM gelten für „two faced“ (purc): kommerzieller Titel, nicht lizenzfrei. Für TikTok die
NoMusic-Fassung hochladen und den Sound in der App ab 0:48,7 wählen.

## Ehrlichkeit / Datenschutz
* UI-Texte stammen aus `Resources/Localizable.xcstrings` (EN und die offiziellen deutschen Übersetzungen), nachgebaut nach den SwiftUI-Views.
* Nur neutrale Demodaten: Beispielprojekte und -chats, `*.example.com`, maskierte Schlüssel. Keine Namen, E-Mail-Adressen, echten Chats, Server oder Zugangsdaten.
* Alle gezeigten Funktionen existieren in der App. Die Engine ist Orchestrierung über die verbundenen Modelle, kein eigenes Sprachmodell.
* Beta: dauerhafter Hinweis „In active development · bugs may occur“ / „In aktiver Entwicklung · Fehler möglich“.
* Feedback wird als Kreislauf der Beta gezeigt, nicht als App-Funktion (die App hat kein eigenes Feedback-Formular).
* Windows: dauerhaft „CONCEPT PREVIEW · NOT FINAL“, nur „Coming soon“, kein Datum.
* Keine Aussagen über Verschlüsselung, Datenschutz oder absolute Sicherheit.
* Kein Link / keine URL im Abspann: Das Repository enthält keinen öffentlichen Beta- oder TestFlight-Link.
  Sobald es einen gibt, kann er in `src/scenes/B8Final.tsx` unter dem „Join the Beta.“-Button ergänzt werden.

## Sprachfassungen
`src/lib/i18n.tsx` übersetzt jeden Text im Bild: zuerst `src/lib/de-extra.ts` (Trailer-Texte),
dann die App-Übersetzungen (`src/lib/de-app.json`), dann Regeln. `LOGTR=1 node scripts/stills.mjs …`
meldet nicht übersetzte Texte.

## Audio
`scripts/make_audio.py` erzeugt Musik und Sounddesign vollständig synthetisch (NumPy/SciPy, keine Samples,
keine Fremdrechte): langsamer Aufbau, Stille im Schwarzbild, Höhepunkt bei der Beta-Ankündigung.
Ergebnis: `public/audio/soundtrack.wav` (Mix) sowie `music.wav` und `sfx.wav` (Stems).

## Sprecher (ElevenLabs)
`voiceover_en.txt` / `voiceover_de.txt`: 9 Zeilen mit Zeitfenster, SSML-Pausen und empfohlenen Einstellungen.
Clips als `01.mp3 … 09.mp3` in einen Ordner legen, dann:
```bash
python3 scripts/add_voice_scenes.py voice_en EN 16x9
```
Das ergibt `export/SmartCode_Beta_EN_16x9_Voice.mp4`; die Musik duckt automatisch unter der Stimme.
Alternativ für eine einzige Datei: `scripts/add_voice.sh voice.mp3 EN 16x9 0.8`.

## Rendern
```bash
npm install
python3 scripts/make_audio.py
REMOTION_BROWSER=/pfad/zu/chrome-headless-shell ./render.sh all        # alle vier Fassungen
REMOTION_BROWSER=/pfad/zu/chrome-headless-shell ./render.sh DE 9x16    # einzelne Fassung
scripts/qc.sh                                                          # Format, Schwarzbilder, Lautheit
```
Ausgabe:
* `export/SmartCode_Beta_{EN|DE}_{16x9|9x16}.mp4`: 3840×2160 bzw. 2160×3840, 60 fps, H.264 High, BT.709, AAC 320 kbit/s. Musik + Effekte, ohne Stimme.
* `export/preview/…_1080p.mp4`: 1920×1080 bzw. 1080×1920, 30 fps.

Vorschau im Studio: `npx remotion studio`.
