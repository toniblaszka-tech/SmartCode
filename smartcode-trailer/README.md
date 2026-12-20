# SmartCode – Cinematic Product Trailer

30-Sekunden-Produkttrailer für SmartCode, gebaut mit **Remotion + React + TypeScript**, **Three.js / React Three Fiber**
(3D-Logo), CSS-3D (iPhone, schwebende UI-Karten) und einem selbst synthetisierten Soundtrack. Der App-Quellcode
wurde nicht verändert; dieser Ordner ist eigenständig.

## Ergebnis

| Datei | Format | Auflösung | FPS |
|---|---|---|---|
| `export/SmartCode-Trailer-16x9-4K60.mp4` | Website / YouTube | 3840 × 2160 | 60 |
| `export/SmartCode-Trailer-9x16-4K60.mp4` | TikTok / Reels / Shorts | 2160 × 3840 | 60 |

H.264 (CRF 15, yuv420p) + AAC 320 kb/s, `faststart` für Web-Streaming. Die MP4-Dateien sind wegen ihrer Größe
nicht im Git-Repository (siehe `.gitignore`).

## Szenen (60 fps, Frames)

| # | Zeit | Inhalt | Text |
|---|---|---|---|
| 1 | 0–4 s | 3D-Logo (Three.js) wird durch einen Lichtschwenk enthüllt, Kamerafahrt | Introducing SmartCode. |
| 2 | 4–9 s | iPhone dreht sich aus dem Dunkel, Modellauswahl (Auto + GPT/Claude/Gemini/Mistral), Demo-Prompt | One app. Multiple AI models. |
| 3 | 9–15 s | Agentennetz: Manager delegiert an 7 Agenten, Fortschritt, Ergebnisse fließen zurück | Meet your AI team. |
| 4 | 15–20 s | Sidebar → Projekte → Entwickler-Tools, Karten: JSON, JWT, Regex, Text-Vergleich | Built for developers. |
| 5 | 20–26 s | 8 Funktionen in zwei Vierergruppen mit Mini-Animationen | Go beyond the ordinary. |
| 6 | 26–30 s | Logo kehrt zurück, Lichtschein, Wortmarke | SmartCode · Intelligence without limits. |

## Originalgetreue Oberfläche, ohne private Daten

Die App-Bildschirme sind als Vektor-Nachbau in `src/ui/Screens.tsx` umgesetzt (vermessen an den Screenshots,
Farben aus `DesignSystem/DesignSystem.swift`, englische Texte aus `Resources/Localizable.xcstrings`, Logo aus
`AppIcon.png`). So bleiben sie in 4K gestochen scharf. Die Oberfläche zeigt die offiziellen englischen App-Texte. Name, E-Mail, Chatverläufe und Projektnamen wurden durch
neutrale Demo-Inhalte ersetzt; das Profil-Panel der Einstellungen wird nicht gezeigt.
Gezeigt werden nur Funktionen, die laut README/DEVELOPMENT_STATUS implementiert sind.

Schriften: SF Pro / New York / SF Mono sind außerhalb von Apple-Plattformen nicht lizenziert, daher werden die
nächstliegenden OFL-Schriften verwendet: Inter, Source Serif 4, JetBrains Mono.

## Sound

`scripts/make_audio.py` erzeugt alle Klänge mathematisch (NumPy): Drone, Whooshes, Bassimpulse, digitale Klicks,
Riser, Logo-Glocke, Hall. Keine Samples, keine Sprecherstimme → frei von Lizenzfragen.

## Bauen

```bash
npm install
pip install numpy
npm run dev            # Remotion Studio (Vorschau)
./render.sh            # rendert beide Versionen + FFmpeg-Mux nach export/
./scripts/qc.sh        # Format, schwarze/eingefrorene Frames, Lautheit
```

Ohne Internetzugang für den Chrome-Download: `REMOTION_BROWSER=/pfad/zu/chrome-headless-shell ./render.sh`.
