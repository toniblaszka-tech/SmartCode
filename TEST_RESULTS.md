# SmartCode – Testergebnisse Closed Beta

Nur, was tatsächlich gelaufen ist.

## 26.12.2026 – Build 140 (verschlüsselte App-Ressourcen)

Lauf `51924804537`, Commit `c04c56d`, SHA-256 `bf0a70c4bb9c4efda749a57223947e779b1d1db3bbfc4a9e5326bcecd462dd8b`. Die von der Release-Seite geladene IPA selbst analysiert (`ipa_report.py`, gleiche Messung für beide):
lesbare Anweisungen 32 → 0, Funktionsnamen 6.632 → 0, Typdaten 1.166 → 1.175 (Klassennamen bleiben lesbar), Reflection-Namen 217 → 219, Geheimnisse 0, `cryptid` 0, 6,39 MB.
Release-Prüfung mit echtem Serverschlüssel (`51924542061`): 73 Tests, zwei Starts im Simulator. **Nicht geprüft:** Freischaltung am echten Server, SideStore, echtes iPhone; Herkunftsnachweis (Sigstore von hier nicht erreichbar).

## 24.12.2026 – Verschlüsselte App-Ressourcen

Backend **149 bestanden, 1 übersprungen**; Server-Pipeline `51609279924` grün (Neuinstallation, Upgrades, Rollback). iPhone-Simulator macOS 15 (`51614507130`): alle Logik- und Oberflächentests bestanden.
**Echte Release-Variante** (`51609176037`, `release-check.yml`): baut, startet zweimal und zeigt die Anmeldung. Messung mit `ipa_report.py`:

| Prüfung | Build 139 | neu |
|---|---|---|
| Lesbare interne Anweisungen | 32 von 32 | **0** |
| Lesbare Swift-Funktionsnamen | 6.632 | **0** |
| Reflection-Namen | 217 | 219 |
| `cryptid` (FairPlay) | 0 | 0 (nicht verändert) |
| Geheimnisse, Testcode | 0 | 0 |

Weitere Fälle: falscher Schlüssel, veränderte Datei und vertauschte Kennung werden abgelehnt; Klartext wird nicht anstelle der verschlüsselten Datei angenommen; Schlüssel nur für Konten mit gültigem Zugang
(ohne Anmeldung, ohne Beta, gesperrt, widerrufen, abgelaufen: abgelehnt); Texte Zeichen für Zeichen identisch mit Build 139.
**O-MVLL 1.7.0** (Probelauf, Job `159645310982`): Arithmetik 248 Tests ohne Fehler, Texte 2 Fehler, Ablauf Absturz; nicht übernommen.
**Offen:** Freischaltung der Release-App am echten Server, Installation mit SideStore, echtes iPhone.

## 24.12.2026 – Sicherheitsupdate (Build 139)

Gehärteter Release-Build; echte Analyse der heruntergeladenen `SmartCode.ipa` (SHA-256 `b387532ef93940c26125294903f621a9714c7146633e34b0addb2ebdb91a1da9`):

| Prüfung | Ergebnis |
|---|---|
| Mach-O arm64, Position Independent (PIE) | ✓ |
| FairPlay / `LC_ENCRYPTION_INFO cryptid` | `0` – keine App-Store-Verschlüsselung (bei SideStore normal, nicht vorgetäuscht) |
| Code-Signatur (`_CodeSignature`) | keine – IPA absichtlich unsigniert, SideStore signiert beim Installieren |
| Private Schlüssel / Secrets im Bundle | **0 gefunden** |
| Debug-Symbole | je 1 unkritischer Eintrag pro Datei |
| Lesbare Swift-Funktionsnamen | App: 0. **`SmartCodeKit`: 6.632** (exportiert, weil eigene Bibliothek) |
| Reflection-Namen | App 162 (Build 136: 2.379), Kit 55 (Build 136: 1.245) |
| Interne KI-Anweisungen | **im Klartext lesbar** |
| Testcode / Demodaten | **0** |
| Herkunftsnachweis (GitHub Attestation, Tag = main `4965f9c`) | ✓ |
| Schlüsselbund-Klasse im Binary | `AfterFirstUnlockThisDeviceOnly` (nur dieses Gerät) |
| Lokale Datenbank an Verschlüsselungsklasse gebunden (`LocalProtection`) | ✓ |

**Korrektur vom 24.12. (nachmittags):** Hier stand zuerst „0 lokale Symbole, 0 Debug-Symbole“. Das war nicht gemessen: Das verwendete GNU-`nm` kann Mach-O-Dateien nicht lesen, sein Fehler wurde
als 0 gezählt. Die Werte oben sind mit einem eigenen Leser neu gemessen und mit `llvm-nm` abgeglichen (`.github/scripts/ipa_report.py`). Außerdem liefen die Oberflächentests nur in der
Debug-Variante; die Release-Variante war zu diesem Zeitpunkt nicht gestartet worden.

**Weiterhin auslesbar (ehrlich):** Server-Adresse `https://api.aloune.com` (Klartext in `Info.plist`, kein Geheimnis);
Swift-**Typnamen** im Metadatenbereich (z. B. `BetaGate`, `KeychainStore` – Eigenschaft von Swift auf iOS, gibt nichts
Sensibles preis); Oberflächentexte. Details und Begründungen in `Documentation/SECURITY_HARDENING_2026-12.md`.

**Backend:** 144 Tests bestanden (unverändert); die serverseitige Zugriffskontrolle (Rollen, Beta, Limits) war bereits
die eigentliche Schutzschicht und ist durch das Update nicht geändert. **Nicht getestet:** echtes iPhone, echte
SideStore-Installation, Host-Härtung des VPS (`deploy/security-check.sh` läuft erst nach Einrichtung dort).

## 24.12.2026 – Sprache (Englisch als Standard, Umschalter)

Backend: **144 bestanden, 1 übersprungen**; Server-Pipeline `51554568066` grün. iPhone-Simulator macOS 15:

| Fall | Ergebnis |
|---|---|
| Erster Start auf deutschem iPhone ist Englisch; Tipp auf 🇩🇪 stellt sofort um, ohne Neustart | ✓ |
| Auswahl bleibt nach Neustart; Flaggen auch über den Nutzungsbedingungen; Umschalten in Einstellungen › Sprache | ✓ |
| Texte aus App und Kit, eingesetzte Werte und Datumsangaben wechseln mit | ✓ |
| Servermeldungen und Webseiten auf Englisch; ohne Angabe weiter Deutsch; Inhalte von Nutzern bleiben unverändert | ✓ |
| Kein deutscher Servertext ohne Übersetzung (Test durchsucht den Quelltext) | ✓ |
| Alle übrigen Logik- und Oberflächentests | ✓ |

**Nicht getestet:** echtes iPhone, echte E-Mails, Diktat in beiden Sprachen.

## 24.12.2026 – Zugangshilfe, Nutzungsbedingungen, saubere Protokolle

Backend lokal mit echter Postgres, Redis und sshd: **139 bestanden, 1 übersprungen** (braucht einen echten OpenAI-Schlüssel). Server-Pipeline `51446977156` auf dem Zweig: Neuinstallation, HTTPS über Caddy,
Sicherung/Wiederherstellung, Rollback und Upgrade von zwei alten Versionen grün. iPhone-Simulator macOS 26 (Lauf auf `work/arm`, Commit `bd144fd`): alles bestanden bis auf eine falsche Beschriftung im neuen Oberflächentest; danach mit richtiger Beschriftung wiederholt.

| Fall | Ergebnis |
|---|---|
| Zugangshilfe nur für den Inhaber: Tester, Administrator und Unangemeldete werden abgelehnt, das Inhaberkonto selbst ist ausgenommen | ✓ |
| Passwort-Link: einmalig, neuer Link ersetzt alten, zu schwaches Passwort verbraucht ihn nicht, danach alle Geräte abgemeldet | ✓ |
| Passwort-Link zum Weitergeben bestätigt keine E-Mail-Adresse | ✓ |
| Neue E-Mail-Adresse erst nach Bestätigung im neuen Postfach; alte Adresse informiert; alter Reset-Link ungültig; vergebene Adresse abgelehnt | ✓ |
| Zwei-Faktor-Link nur mit richtigem Passwort | ✓ |
| Anmeldesperre aufheben, offene Links ungültig machen, Bestätigung erneut senden | ✓ |
| Protokoll nennt jeden Schritt, nie den Link; Benachrichtigung enthält den Link nicht | ✓ |
| Neue Bedingungen werden allen einmal neu vorgelegt, auch bei gespeicherten alten Einstellungen; ältere Apps bleiben nutzbar und zählen nicht als Zustimmung | ✓ |
| Links und Anmeldecodes nicht mehr im API-Protokoll (Test) und nicht mehr im Caddy-Protokoll (mit Caddy 2.8.4 und 2.10.2 nachgestellt, auch bei Fehlern) | ✓ |
| Tastatur schließt in einer Schreibpause: Chat läuft weiter mit (neuer Test; vorher in 1 von 3 Läufen hängen geblieben) | ✓ |

**Release `build-135`** (Commit `b47eb06`): Logik-Tests 244/244, Backend-, Sicherheits- und Server-Pipelines grün. IPA heruntergeladen: Bundle-ID, Build-Nummer, SHA-256 und Tag-Commit stimmen; kein Testcode, keine Schlüssel.
Der Herkunftsnachweis ist auf GitHub hinterlegt, seine Signatur wurde hier nicht nachgerechnet (Netzsperre).
CodeQL hatte „Anmeldesperre aufheben“ als von Eingaben abhängig gemeldet; es hat jetzt eine eigene Adresse, keine Ausnahme eingetragen.

**Oberflächentests des Release-Laufs** (`51468955586`, langsamer Intel-Mac): 13 bestanden, darunter Zugangshilfe, Beta-Codes, Sitzung und Denkstärke; **6 fehlgeschlagen**:
- 5 × Arbeitsanzeige (`WorkSummaryTests`): Der Test-Roboter war auf diesem Rechner zu langsam, die Schritte waren schon vorbei. Auf macOS 26 (ARM) mit demselben Chat-Code alle bestanden (Commit `bd144fd`).
- 1 × Anmeldung: Der erste Tipp auf „Konto erstellen“ ging verloren, während der Bildschirm lud. Der erweiterte Test (Registrierung öffnen, Bedingungen lesen und schließen, echte Serverantwort)
  besteht auf macOS 15 und macOS 26 (Lauf `51485390659`); auf macOS 26 war dabei ein zweiter Tipp nötig.

**Nicht getestet:** echtes iPhone; Versand über den echten E-Mail-Dienst; der Produktionsserver (Ausrollen macht der Inhaber). Die Nutzungsbedingungen sind nicht anwaltlich geprüft.

## 23.12.2026 (Nachmittag) – Theme der Denkstärke und neue Arbeitsanzeige

iPhone-Simulator: Lauf `51343888105` (macOS 15, Commit `46da63c`) und Lauf `51358923033` (macOS 26, Commit `43231dc`, Inhalt des Releases): beide **alles bestanden**, je ein Test übersprungen (Textauswahl per Geste, im Simulator nicht prüfbar).
Backend lokal mit echter Postgres, Redis und sshd: **136 bestanden, 1 übersprungen**. Die Schritte kommen im Test aus Ereignissen einer Test-KI, die nur im Debug-Build steckt, durch denselben Code wie bei echten Anbietern.

| Fall | Ergebnis |
|---|---|
| Vom Senden bis zur fertigen Antwort: eine Zeile, eingeklappt, danach „In … abgeschlossen“ | ✓ |
| Zusammenfassung zeigt genau das Geschehene (Modell, Stufe, Nachdenken, Websuche, Quellen, Antwort), nichts anderes | ✓ |
| Öffnen und Schließen während die Antwort wächst: Position bleibt; am unteren Rand rückt die Zusammenfassung ganz ins Bild | ✓ |
| Abbrechen: „abgebrochen“, nur einmal gemeldet | ✓ |
| Fehler: verständlicher Grund beim betroffenen Schritt | ✓ |
| Mehrere Agenten: wartend → läuft → fertig, abhängig voneinander | ✓ |
| Alle 11 Themes mit allen Zuständen, Bilder angesehen (Frese dunkel, Chromium, helle Themes) | ✓ |
| Denkstärke-Menü nach Theme-Wechsel ohne Neustart | ✓ |
| Markierungen sichtbar in allen Themes und in eigenen Themes mit ungünstigen Farben | ✓ |
| Gespeichert, nach Neustart lesbar; Zeit läuft weiter statt neu zu beginnen (Logik- und Speichertest) | ✓ |
| Zusammenfassung kommt auf dem zweiten Gerät an, ohne die Ergebnisse der Werkzeuge | ✓ |
| Server speichert die Zusammenfassung, begrenzt die Größe, ältere Apps löschen sie nicht | ✓ |
| Alle Scroll-, Tastatur-, Sitzungs- und Denkstärke-Tests von heute Morgen | ✓ |

**Release `build-133`** (Commit `e31ebeb`): Logik-Tests 244/244, Backend-, Sicherheits- und Server-Pipelines (Upgrade von zwei alten Versionen, Neuinstallation) grün. IPA heruntergeladen:
Bundle-ID, Build-Nummer, SHA-256, Tag-Commit und Herkunftsnachweis stimmen; kein Testcode, keine Schlüssel. Zwischen `43231dc` und dem Release änderten sich nur Dokumentation und Build-Ablauf.

**Scrollen:** Bewegung nach oben am Ende einer Antwort vorher bis 72 pt, jetzt 0 pt.

**Offen:** In einem früheren Lauf (`51326398854`) wurden in einer von vier Messungen alle Zeilen immer wieder neu aufgebaut (112 statt 4), die App lief dort langsamer. In den Läufen davor und danach trat es nicht auf,
die Ursache ist nicht gefunden. Die Messung nennt künftig den Grund.

**Nicht getestet:** echtes iPhone; echte Anbieter und ein echter OpenAI-Hintergrundauftrag bei geschlossener App; Genehmigung eines Werkzeugs, DeepSearch-Phasen und Prüfdurchgang in der Oberfläche (nur die Logik dahinter).

## 23.12.2026 (Morgen) – Sitzung, Chat-Scrolling und Denkstärke

Gelaufen auf einem iPhone-Simulator (macOS 15, ARM), Lauf `51214135471`, Inhalt = Commit `f76c6a2`: **alles bestanden**, ein Test übersprungen
(Textauswahl per Geste, im Simulator nicht prüfbar). Backend lokal mit echter Postgres, Redis und sshd: **136 bestanden, 1 übersprungen** (braucht einen echten OpenAI-Schlüssel).
Test-Server und Test-KI stecken nur im Debug-Build; die IPA-Prüfung lehnt ein Release ab, das sie enthält.

### Sitzung (`SessionStartTests`, `SessionTokensTests`, `SessionAppTests`, `accounts.test.ts`, `beta.test.ts`)

| Fall | Ergebnis |
|---|---|
| 20 Kaltstarts nacheinander mit abgelaufenem Zugangs-Token: nie ein Anmeldebildschirm | ✓ |
| Start offline und mit langsamem Server: Sitzung bleibt | ✓ |
| Rückkehr aus dem Hintergrund | ✓ |
| Vom Server widerrufene Sitzung: Anmeldung wird verlangt | ✓ |
| Verlorene Antwort bei der Token-Erneuerung wiederholbar; gestohlener Token beendet die Sitzung weiterhin | ✓ |
| Mehrere Anfragen gleichzeitig: nur eine Erneuerung | ✓ |

### Chat (`ChatScrollTests`, `KeyboardChatTests`, `KeyboardNavigationTests`, `ChatFollowTests`, `StreamingTextTests`)

| Fall | Ergebnis |
|---|---|
| Langer Chat (80 Nachrichten) mit langer Antwort: folgt, endet am Schluss | ✓ (höchstens 72 pt Korrektur nach oben, einmal am Antwortende) |
| Erste Nachrichten eines neuen Chats | ✓ |
| Hochscrollen hält an, Pfeil bringt zurück, danach folgt der Chat wieder | ✓ |
| Tastatur öffnen und schließen während der Antwort | ✓ |
| Wechsel zwischen Chats, die gleichzeitig antworten: alle drei Antworten vollständig | ✓ |
| Sehr langer Prompt | ✓ |
| Alle 11 Themes während einer Antwort | ✓ |

Gemessen im Simulator, 26 s Antwort: 138 → 1037 gezeichnete Bilder, Aussetzer 114 → 18. Neuaufbauten der Seitenleiste 244 → 18.
Das ist ein Vergleich vorher/nachher auf Testrechnern, keine Aussage über die Bildrate eines iPhones.

### Denkstärke (`ThinkingTests`, `ThinkingAppTests`, `llm.test.ts`)

| Fall | Ergebnis |
|---|---|
| Gewählte Stufe kommt in der Anfrage an (Weg vom Button bis zur Anfrage) | ✓ |
| SmartCode-Stufen Instant bis Max kommen in der Anfrage an | ✓ |
| Modell ohne Stufen: kein Button | ✓ |
| Auswahl pro Modell, nach Neustart und mit dem Konto erhalten | ✓ |
| Menü in den Themes, auch Frese und Chromium mit Tastatur | ✓ |
| Inhalt der Anfragen je Anbieter; nicht unterstützte Stufe wird zur nächstniedrigeren | ✓ |

### Release `build-131` (Commit `48b1a70`)

- Logik-Tests **231/231**, Backend-, Sicherheits- und Server-Pipelines (Upgrade von zwei alten Versionen, Neuinstallation) grün.
- UI-Tests für diesen Commit auf einem Intel-Rechner in reduzierter Auswahl: Anmeldung, Sitzung, Denkstärke, Beta, Verknüpfungen – 12/12 bestanden.
  Die Scroll-Tests liefen nur mit `f76c6a2`; danach änderten sich nur Tests und Dokumentation.
- IPA heruntergeladen: Bundle-ID, Build 131, SHA-256, Tag-Commit und Herkunftsnachweis stimmen; kein Testcode, keine Schlüssel.

### Zweiter Lauf auf einem langsamen Intel-Rechner (`f76c6a2`): 5 von 19 Tests nicht bestanden

Dieser Rechner zeichnet ohne Grafikchip und stand bis zu 21 s still. Nicht bestanden:

- **Themes:** zwei Themes lagen beim Mitscrollen 583 und 665 pt zurück (Grenze 450).
- **Neuer Chat, sehr langer Prompt:** Korrektur am Antwortende 148 und 146 pt (Grenze 130; ARM: 67 und 48).
- **Chatwechsel, Denkstufe in der Anfrage:** Ergebnis stand nach der festen Wartezeit noch nicht in der Anzeige. Der Denkstufen-Test bestand auf demselben Rechnertyp für `48b1a70`.

Auf dem ARM-Rechner bestand derselbe Stand alles. Dass allein die Langsamkeit die Ursache ist, ist wahrscheinlich, aber nicht bewiesen.

### Nicht getestet

- Ein echtes iPhone: 120 Hz, Wechsel zwischen WLAN und Mobilfunk, stundenlange Pause (nachgestellt mit abgelaufenen Tokens).
- Anfragen an die echten KI-Anbieter mit Denkstufen: hier gibt es keine Schlüssel. Geprüft ist, was die App sendet, nicht die Antwort der Anbieter.
- iOS 26 in diesem Lauf (kein freier Testrechner).
- Offen: Debug-Builds melden beim Start einmal „AttributeGraph: cycle detected“. Ohne sichtbare Folge, Ursache nicht untersucht.

---

# Stand 21.12.2026

## Backend (Vitest, echte Postgres 16 / Redis / sshd)

Lokal: **11 Dateien, 114 bestanden, 1 übersprungen** (der übersprungene braucht einen echten OpenAI-Schlüssel).
CI-Job `backend-tests` für Commit `7d10968`: **grün**.

`test/beta.test.ts` (7 Tests) prüft:

| Fall | Ergebnis |
|---|---|
| Nur angemeldet, kein Code → geschützte Route 403 `beta_required`; `/v1/me` bleibt nutzbar | ✓ |
| Ohne Rolle keine Admin-Routen (403, protokolliert) | ✓ |
| Inhaber-Code nur als Hash gespeichert, einmalig, nicht als Beta-Code nutzbar, falscher Code abgelehnt | ✓ |
| Kein zweiter Inhaber-Code, solange ein Inhaber existiert; Rolle überlebt Anmeldung auf anderem Gerät | ✓ |
| Code-Erstellung: voller Code nur einmal, in DB und Listen nie im Klartext, maskiert | ✓ |
| Falscher Code / richtiger Code (Kleinschreibung, Leerzeichen) / Einmal-Code zweimal → `used_up` | ✓ |
| **Liste zeigt E-Mail des Einlösers**, Suche nach E-Mail | ✓ |
| **Code umbenennen**, **Tester umbenennen**, Testerliste ohne Passwort/Token/Secret | ✓ |
| **Code löschen**: aus Liste weg, vergebener Zugang bleibt | ✓ |
| Mehrfach-Code, Widerruf mit Zugang → `beta_revoked` | ✓ |
| Abgelaufener / deaktivierter / wieder aktivierter Code | ✓ |
| Max. Tester erreicht → `full` | ✓ |
| Zugang abgelaufen → `beta_expired`; verlängert → wieder frei | ✓ |
| Funktion global aus / pro Tester aus → 403 `feature_disabled` | ✓ |
| Tageslimit Aufgaben → 429 | ✓ |
| Wartungsmodus: Tester 503 mit Nachricht, Inhaber arbeitet weiter | ✓ |
| Mindest-Build → 426 | ✓ |
| Sperren beendet Sitzungen; gesperrter Tester kann sich nicht per neuem Code freischalten | ✓ |
| Admin: darf Codes, nicht globale Einstellungen, nicht Inhaber ändern, niemanden befördern | ✓ |
| Registrierung geschlossen → 403 | ✓ |
| Beta beendet → nur Inhaber/Admin, Einlösen `ended` | ✓ |
| Dashboard-Zahlen, Audit-Einträge vorhanden | ✓ |
| 4 gleichzeitige Einlösungen eines Einmal-Codes → genau 1 Erfolg, `uses` = 1 | ✓ |
| 8 falsche Codes → Sperre (429) | ✓ |
| Feedback mit PNG-Screenshot, Nicht-Bild abgelehnt, Status setzen, nur Admin sieht es | ✓ |
| Konsole: create/list/inspect (mit E-Mail)/rename/disable/enable/users/stats/maintenance/revoke --access/delete/owner-recover, Akteur `console` im Audit | ✓ |

Server-Workflow (Docker-Build der Images, shellcheck der Deploy-Skripte inkl. `deploy/smartcode`): **grün** für `7d10968`.

## Sicherheitsfund beim Prüfen (behoben in `59c94b3`)

Der Anmelde-Hook und das neue Beta-Gate prüften die rohe URL. Prozentkodierte Pfade (`/%761/...`) erreichten dieselben
Routen, ohne vom Hook erfasst zu werden. Jobs, Sync, Konto, Vault und Server prüfen die Anmeldung zusätzlich selbst;
ohne Anmeldung lesbar war nach Durchsicht der Routen nur `/v1/health` (Serverauslastung, Dienste). Der Fehler steckt auch in älteren Releases,
also bis zum Deploy auch in der Produktion. Jetzt zählt die zugeordnete Route; Regressionstests in
`beta.test.ts` und `jobIsolation.test.ts`.

## iOS (`build-124`, Commit `a2f4764`)

- Kit-Tests: 197/197. IPA heruntergeladen: Bundle-ID, Build-Nummer 124, SHA-256 und Tag-Commit stimmen.
- UI-Tests auf **einem** Simulator (iPhone 17 Pro Max): `testCaptureBetaGateAndCodes` und `LoginTests` bestanden.
- Die Beta-UI-Tests nutzen feste Beispieldaten, keinen Server.
- Nur **reduzierte** UI-Suite: GitHub hatte keine freien ARM-Runner, der Intel-Runner ist für alle Tests zu langsam.
  Die übrigen Screenshot- und Tastaturtests liefen für diesen Build nicht.
- Durch die Tests gefunden und behoben: unlesbarer Aktivieren-Knopf (Frese dunkel), vertauschte Zeichen beim
  schnellen Tippen, Build-Nummer stand immer auf 1.

## Nicht getestet

- Produktion: Das neue Backend ist **noch nicht** auf dem VPS deployt (wartet auf deine Freigabe).
- Tester-Details, Dashboard, Feedback, globale Einstellungen und Bedingungen in der App: kompiliert, aber ohne UI-Test.
- Echte Einlösung auf dem iPhone gegen den Produktionsserver.
