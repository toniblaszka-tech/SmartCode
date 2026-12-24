# SmartCode – Sicherheitsupdate für den Beta-Release (Dezember 2026)

Dieses Dokument beschreibt, was im Sicherheitsupdate umgesetzt wurde, was bewusst **nicht** umgesetzt wurde, und
welche Informationen sich aus der über SideStore verteilten IPA weiterhin auslesen lassen. Keine erfundenen Werte,
keine vorgetäuschte FairPlay-Verschlüsselung.

## Grundlage (unverändert, hier zur Einordnung)

Die App gilt als **nicht vertrauenswürdig**: Jede IPA lässt sich laden, zerlegen, verändern und mit einer kostenlosen
Apple-ID neu signieren. Deshalb entscheidet ausschließlich der Server über Identität, Rolle, Beta-Zugang, Funktionen
und Limits (`Backend/src/betaRoutes.ts`, Tests in `Backend/test/beta.test.ts`). Eine manipulierte App kann nur, was
dieses Konto ohnehin darf. Das ist der eigentliche Schutz – clientseitige Prüfungen sind nur eine zweite Schicht.

## Umgesetzt

### 1. Härtung des ausgelieferten Programmcodes
- **Reflection-Metadaten ohne Namen** (`SWIFT_REFLECTION_METADATA_LEVEL = without-names`): Die Struktur, die SwiftUI
  und SwiftData brauchen, bleibt erhalten, aber die **Feldnamen** der Laufzeit-Reflection (Mirror) stehen nicht mehr im
  Binary. **Ehrliche Grenze:** Reine **Typnamen** (Klassen, Strukturen) bleiben im Typ-Metadatenbereich lesbar – das
  lässt sich auf iOS nur durch vollständiges Umbenennen im Quelltext entfernen, was wir bewusst nicht tun (siehe unten).
- **Keine Debug-Symbole**, kein dSYM (`GCC_GENERATE_DEBUGGING_SYMBOLS = NO`, `DEBUG_INFORMATION_FORMAT = dwarf`),
  lokale Symbole beim Linken entfernt (`-Xlinker -x`), toter Code entfernt (`DEAD_CODE_STRIPPING`), zusätzlich zu den
  schon vorhandenen `STRIP_*`-Einstellungen.
- Die Pipeline nennt am fertigen Binary die Zahl der verbliebenen lokalen Symbole und Reflection-Feldnamen, damit ein
  Rückschritt sichtbar wird, und bricht wie bisher bei Geheimnissen, Debug-Symbolen oder Testcode ab (`.github/workflows/ios-build.yml`).

### 1b. Interne Anweisungen verschlüsselt (AES-256-GCM, CryptoKit)
32 Texte mit gut 22.000 Zeichen (Agenten, DeepSearch, 3D/Blender, Prompt-Optimierung, Qualitätsprüfung, Antwortregeln) stehen nicht mehr im Programmcode, sondern in `Protected/rules.json`.
1. **Build:** `.github/scripts/seal_rules.mjs` erzeugt pro Build einen neuen zufälligen 256-Bit-Schlüssel, verschlüsselt die Texte mit AES-256-GCM und verpackt den Schlüssel mit dem öffentlichen RSA-3072-Schlüssel
   unseres Servers (RSA-OAEP, SHA-256, an diese Datei gebunden). Danach ist der Schlüssel im Build vergessen. In der IPA liegen nur `rules.dat` (verschlüsselt) und der verpackte Schlüssel.
2. **Server:** Der private Schlüssel wird beim ersten Start erzeugt und liegt nur in `DATA_DIR/keys/resources.json` (Rechte 600, nicht in normalen Backups, wohl aber im verschlüsselten Export).
   `POST /v1/resources/unlock` gibt den Inhaltsschlüssel nur an angemeldete Konten mit bestätigter E-Mail und gültigem Beta-Zugang heraus; Abruf wird protokolliert (ohne Schlüssel), 20 pro 10 Minuten.
3. **App:** `Core/ProtectedRules.swift` öffnet die Datei mit CryptoKit; der Schlüssel liegt danach im iOS-Schlüsselbund (nur dieses Gerät). Bei gesperrtem oder widerrufenem Zugang und beim Abmelden werden Schlüssel und Texte gelöscht.
Nach jedem Update ist einmal eine Verbindung zum Server nötig. Bis dahin funktioniert der normale Chat mit Grundanweisung; Agenten, DeepSearch und Blender melden, dass sie noch freigeschaltet werden müssen.

**Ehrliche Grenzen:** (a) Wer die App benutzen darf, kann die Anweisungen in den Anfragen an seinen KI-Anbieter sehen. Geschützt ist das Auslesen aus der IPA. (b) **Das GitHub-Projekt ist öffentlich** –
Quelltext, `Protected/rules.json` und alte IPAs sind dort lesbar. Solange das so ist, schützt keine Verschlüsselung der IPA vor jemandem, der auf GitHub nachsieht.

### 1c. Programmcode
`SmartCodeKit` wird in Release-Builds direkt in die App gelinkt (vorher eigene Bibliothek mit 6.632 lesbaren Funktionsnamen). `.github/scripts/ipa_report.py` liest jede IPA selbst aus und bricht die Veröffentlichung ab bei
lesbaren Anweisungen, Funktionsnamen, Geheimnissen, Testcode, fehlenden Bibliotheken oder `cryptid` ungleich 0. `release-check.yml` startet die echte Release-Variante im Simulator.

### 2. Lokale Daten verschlüsselt
- iOS verschlüsselt alle Dateien der App bereits im Ruhezustand. `Security/LocalProtection.swift` macht diese Zusage
  für die Datenbank (Chats, Projekte, Memory, Agenten) **ausdrücklich** und bindet sie an die Klasse „nach dem ersten
  Entsperren“, inklusive der SQLite-Begleitdateien (`-wal`, `-shm`). So kann eine künftige Änderung des System-Standards
  sie nicht unbemerkt abschwächen.
- „Nach dem ersten Entsperren“ statt „vollständig“ ist Absicht: Die App synchronisiert im Hintergrund und muss dafür
  bei gesperrtem Gerät schreiben können. Diese Klasse schützt gegen das Auslesen des ausgeschalteten Geräts.
- API-Schlüssel, Anmelde-Tokens und Anbieter-Tokens liegen **nicht** in diesen Dateien, sondern im iOS-Schlüsselbund,
  nur auf diesem Gerät (`Security/KeychainStore.swift`).

### 3. Sensible Funktionen auf dem Server
Schon vorher serverseitig und dort geblieben: Anmeldung, Rollen, Beta-Freischaltung, Verschlüsselung der Anbieter- und
SSH-Zugänge (AES-256-GCM, an Konto und Eintrag gebunden), Server Connect, Websuche mit Server-Schlüsseln. In der IPA
liegt kein Geheimnis, das sich verlagern ließe. Der einzige Rest, der zwangsläufig auf dem Gerät läuft, ist der Chat
mit **eigenen** API-Schlüsseln des Nutzers direkt zum Anbieter – das ist der Schlüssel des Nutzers zu seinem eigenen
Konto und kann nicht auf unseren Server verlagert werden, ohne seine Schlüssel dorthin zu übertragen.

### 4. Serverseitige Absicherung unabhängig vom Client
Unverändert und getestet: Jede geschützte `/v1`-Route läuft nach der Anmeldung durch das Gate; Rollen und Besitz
kommen nur aus der Datenbank; abgelehnte Verwaltungszugriffe werden protokolliert; kurzlebige Zugriffstokens mit
Rotation und Wiederverwendungs-Erkennung (ein erneut gesendetes altes Token beendet die Sitzung); Rate-Limits pro
Adresse und Konto; Einmal-Codes nur einmal einlösbar (Transaktion mit Zeilensperre). HTTPS erzwungen (HSTS, Caddy).

### 5. O-MVLL geprüft (24.12.2026), nicht im Release

Auf Zustimmung des Inhabers getrennt getestet (Zweig `obf-probe`, Lauf mit Job `159645310982`): offizielles Release 1.7.0, Prüfsumme festgelegt, Xcode 26.3 / Swift 6.2.4, ohne Geheimnisse, ohne Veröffentlichung.

| Stufe | Ergebnis |
|---|---|
| 0 unverändert (optimiert) | 248 Tests, 0 Fehler |
| 1 Arithmetik | 248 Tests, 0 Fehler; ganze App baut und startet zweimal im Simulator; Programm 14,6 → 16,8 MB |
| 2 dazu Texte (214 Funktionen) | **2 Fehler**: OAuth-Rücksprungadresse leer (`MCPOAuthTests`), Anbieter gilt als nicht verbunden (`AnthropicProviderTests`) |
| 3 dazu umgebauter Ablauf (2.374 Funktionen) | **Absturz** (Signal 10) in den `Scene3D`-Tests |

Lesbare Texte in Stufe 1: 8.324 vorher, 8.324 nachher. Die Stufen, die wirklich Texte und Ablauf verbergen, beschädigen also Anmeldung und Anbieter. Die funktionierende Stufe verändert nur Rechenschritte
und brächte eine fremde Binärdatei in den Release-Build. Deshalb nicht aufgenommen. Erneut prüfen, wenn eine neuere O-MVLL-Version oder ein neueres Xcode verwendet wird: Zweig `obf-probe` anpassen und pushen.

## Bewusst nicht umgesetzt (mit Begründung)

- **FairPlay-/IPA-Verschlüsselung:** Nur der App Store kann das. Mit SideStore technisch nicht möglich – wird nicht
  vorgetäuscht. `CryptID 0` und „nicht verschlüsselt“ im Dateiprüfer sind bei dieser Verteilung normal.
- **App Attest / DeviceCheck:** Brauchen eine App-ID mit bezahltem Entwicklerkonto; SideStore signiert mit wechselnder
  kostenloser ID neu. Nicht zuverlässig nutzbar, daher aus.
- **Prüfung der eigenen Signatur, Jailbreak- und Debugger-Erkennung, die die App beendet:** Durch das Neusignieren ist
  **jede** SideStore-Installation „verändert“. Eine solche Prüfung würde ehrliche Beta-Tester aussperren (Fehlalarme),
  während ein Angreifer sie in Minuten aus dem Binary entfernt. Der Schutz liegt deshalb bewusst auf dem Server, der
  nicht umgangen werden kann. Das entspricht der im `THREAT_MODEL.md` festgehaltenen Linie.
- **Vollständiges Umbenennen aller Typen/Funktionen:** Erschwert nur das Lesen, schützt kein Geheimnis (es gibt keins in
  der App) und bricht leicht SwiftUI/SwiftData. Nicht gemacht; stattdessen die oben beschriebene, risikolose Härtung.

## Was weiterhin aus der IPA auslesbar ist (ehrlich)

- **Die Server-Adresse** (`api.aloune.com`) steht als Klartext in `Info.plist`. Das ist kein Geheimnis, sondern ein
  öffentlicher, durch Anmeldung geschützter Endpunkt.
- **Der Programmablauf** ist aus dem Maschinencode rekonstruierbar (disassemblieren). Verschleierung erschwert das,
  verhindert es nicht. Es stehen aber keine Geheimnisse darin.
- **Oberflächentexte** (jetzt Deutsch und Englisch) sind als Zeichenketten lesbar – unkritisch.
- **Swift-Typnamen** (Klassen, Strukturen) stehen im Typ-Metadatenbereich und sind lesbar. Eigenschaft von Swift auf iOS;
  da in der App kein Geheimnis liegt, gibt das nichts Sensibles preis.
- **Öffentliche OAuth-Client-IDs** der Anbieter, falls im Build gesetzt – IDs sind öffentlich; die zugehörigen Secrets
  liegen nur auf dem Server.

Nicht auslesbar: private API-Schlüssel, Server-Passwörter, administrative Zugangsdaten, OAuth-Client-Secrets – sie sind
nicht Teil der App. Die Pipeline sucht vor jeder Veröffentlichung nach typischen Secret-Mustern und bricht sonst ab.

## Notwendige Serverkonfiguration
- `ADMIN_SECOND_FACTOR=true` in `/etc/smartcode/.env`, wenn Verwaltungsaktionen zusätzlich einen frischen zweiten
  Faktor verlangen sollen (Entscheidung des Inhabers; derzeit aus).
- `deploy/security-check.sh` einmal auf dem VPS einrichten, damit das Security Center die Host-Härtung anzeigt.

## Analyse der fertigen IPA
Die tatsächliche Analyse des Release-Builds (Mach-O, Code-Signatur, Secret-Suche, SideStore-Kompatibilität) wird nach
dem Build in `TEST_RESULTS.md` mit echten Werten eingetragen – keine simulierten Ergebnisse.
