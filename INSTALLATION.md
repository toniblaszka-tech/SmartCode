# Installation

## Voraussetzungen

- macOS mit **Xcode 26** (für Liquid Glass; die App läuft ab iOS 17, Liquid Glass erst ab iOS 26)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`
- Für ein echtes iPhone: Apple-ID (kostenlos) oder Apple Developer Program (für TestFlight/App Store)
- Optional für den Worker Server: Docker + Docker Compose, eine Domain mit TLS

## 1. Xcode-Projekt erzeugen

```bash
cd SmartCode
xcodegen generate
open SmartCode.xcodeproj
```

`project.yml` definiert diese Targets:

| Target | Inhalt |
|---|---|
| `SmartCodeKit` | Framework: Core, Provider, Smart Engine, Agents, OAuth |
| `SmartCode` | iOS-App (iPhone + iPad) |
| `SmartCodeKitTests` | Unit-Tests für Kern, Provider, Smart Engine, Agenten |
| `SmartCodeTests` | Unit-Tests für App-Logik (Markdown, Sicherheit, Einstellungen) |
| `SmartCodeUITests` | UI-Tests (starten mit `-uitesting`, In-Memory-Daten) |

## 2. Signing

1. In Xcode das Projekt auswählen, dann Target **SmartCode** › *Signing & Capabilities*.
2. **Team** wählen (oder in `project.yml` bei `DEVELOPMENT_TEAM` eintragen und `xcodegen generate` erneut ausführen).
3. Die Bundle-ID `app.smartcode.ios` muss eindeutig sein. Ändere sie bei Bedarf (z. B. `com.deinname.smartcode`),
   ebenso `app.smartcode.kit`.
4. Das Gleiche gilt für das Target `SmartCodeKit` (Framework), sofern Xcode danach fragt.

## 3. Auf einem echten iPhone installieren

1. iPhone per Kabel verbinden und **Entwicklermodus** aktivieren (*Einstellungen › Datenschutz & Sicherheit › Entwicklermodus*).
2. In Xcode oben das iPhone als Ziel wählen und **Run** (⌘R) drücken.
3. Mit kostenloser Apple-ID: auf dem iPhone unter *Einstellungen › Allgemein › VPN & Geräteverwaltung* dem
   Entwicklerzertifikat vertrauen. Kostenlose Profile laufen nach 7 Tagen ab.

## 4. Tests

```bash
# Kern-Tests ohne App (macOS)
swift test

# Alle Tests im Simulator
xcodebuild test -project SmartCode.xcodeproj -scheme SmartCode \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```

## 5. TestFlight

1. Apple Developer Program (kostenpflichtig) und eine App in **App Store Connect** mit derselben Bundle-ID anlegen.
2. `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in `project.yml` setzen, dann `xcodegen generate`.
3. In Xcode: *Product › Archive*, dann *Distribute App › App Store Connect › Upload*.
4. In App Store Connect unter *TestFlight* den Build freigeben und Tester einladen.
5. Exportkonformität: `ITSAppUsesNonExemptEncryption = false` ist gesetzt (nur Standard-HTTPS/Keychain).
6. Hinweis zur Prüfung: Beschreibe in den Review-Notizen, dass Konten über offizielle Flows verbunden werden
   und dass ohne verbundenes Konto ein Hinweis erscheint. Für die Prüfung brauchst du ggf. einen Test-API-Schlüssel.

## 6. Konten verbinden

In der App: *Profil › Einstellungen › Verbundene Konten*.

- **Sign in with ChatGPT**: öffnet die OpenAI-Anmeldung im System-Browser-Sheet. Voraussetzungen und
  Freigabeprozess: [Documentation/AUTHENTICATION.md](Documentation/AUTHENTICATION.md).
- **Claude**: Abo-Verbindung ist nicht möglich (Anthropic-Richtlinie). Optional einen Anthropic-API-Schlüssel
  hinzufügen und danach unter *Einstellungen › API-Verbindungen* die kostenpflichtige Nutzung ausdrücklich aktivieren.
- **OpenAI-API-Schlüssel** (optional): wie oben.

## 7. Worker Server (optional)

```bash
cd Backend
cp ../.env.example .env                 # Werte setzen, v. a. POSTGRES_PASSWORD
docker compose build
docker compose run --rm api node dist/cli/createToken.js
#   → Token im App-Eintrag verwenden, Hash in .env bei WORKER_TOKEN_HASHES eintragen
docker compose up -d
```

Den Port 8787 hinter einen TLS-Reverse-Proxy stellen (Beispiel mit Caddy):

```
worker.example.com {
    reverse_proxy 127.0.0.1:8787
}
```

In der App: *Einstellungen › Worker Server*, die URL `https://worker.example.com` und das Token eintragen.
Details, Sicherheitshinweise und lokale Entwicklung: [Documentation/WORKERS.md](Documentation/WORKERS.md).

### Lokale Entwicklung des Servers

```bash
cd Backend
npm install
npm run typecheck && npm test
# Integrationstest gegen echte Dienste:
TEST_DATABASE_URL=postgresql://… TEST_REDIS_URL=redis://… npm test
```
