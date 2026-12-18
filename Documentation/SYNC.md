# SmartCode-Konto und Synchronisierung

Das SmartCode-Konto läuft über den eigenen Server (Contabo-VPS, `https://api.aloune.com`, Einrichtung in
`deploy/README.md`). Die Adresse ist in der App fest eingebaut – niemand muss eine Serveradresse eingeben.
Die Website auf derselben Adresse dient nur der Anmeldung, Registrierung und Kontoverwaltung (kein Chat).

## Was im Konto gespeichert wird

| Daten | Im Konto (Server) | Nur auf dem Gerät |
|---|---|---|
| Chats (Titel, angeheftet, archiviert, Projektzuordnung, gelöscht) | ja | |
| Nachrichtentext, Modellname | ja | |
| Projekte mit Dateien bis 3 MB, Gedächtnis, eigene Agenten, Arbeitssitzungen | ja | |
| Persönliche Einstellungen (Theme, Anweisungen, Modelle, Research-Modus …) | ja | |
| Profil, Profilbild | ja | |
| Bild- und PDF-Anhänge, Projektdateien über 3 MB | | vorerst ja |
| API-Schlüssel, Anmeldungen bei KI-Anbietern, Konnektoren, Worker-Token | | ja (Keychain, pro Konto) |
| Zustimmungen zu API-Kosten, Face ID, Stimmen | | ja (pro Konto) |

Konflikte: Die zuletzt gespeicherte Änderung gewinnt; eine lokale Änderung, die noch nicht hochgeladen ist,
wird nie von einer älteren Server-Version überschrieben. Gelöschtes wird auf allen Geräten gelöscht.
Speicher pro Konto: 1 GB (`SYNC_QUOTA_MB`).

## Ein Bereich pro Konto auf dem iPhone

Jedes Konto hat auf dem Gerät einen eigenen Bereich (`App/AccountSpace.swift`):

- eigene Datenbank (`Application Support/Accounts/<Konto-ID>/SmartCode.store`),
- eigene Einstellungen, eigene Keychain-Einträge (API-Schlüssel, Anbieter-Anmeldungen, Konnektoren),
  eigene Plugins, 3D-Szenen, Entwürfe und Sync-Stände.

Meldet man sich ab und mit einem anderen Konto an, startet die App mit dessen Daten, Schlüsseln und
Einstellungen. Vom vorherigen Konto ist nichts sichtbar und nichts wird benutzt. Beim Abmelden wird vorher
hochgeladen, was noch wartet. Wahlweise lässt sich die Kopie des Kontos danach vom Gerät entfernen – das geht
nur, wenn das Hochladen geklappt hat; Schlüssel, Anhänge und Dateien über 3 MB liegen nicht auf dem Server
und werden dabei gelöscht (der Dialog sagt das).

Die Daten aus der Zeit vor den Konten gehören genau einem Konto: dem, das beim Update angemeldet war, oder dem
ersten Konto, das sie übernimmt („In mein Konto übernehmen“, vorher wird eine Sicherung erstellt). Mit
„Nicht jetzt“ bleiben sie unverändert auf dem Gerät und lassen sich später in den Kontoeinstellungen übernehmen.

Während niemand angemeldet ist, läuft die App auf einem leeren Bereich im Arbeitsspeicher; erreichbar ist nur
die Anmeldung.

## Anmeldung

- E-Mail + Passwort (scrypt auf dem Server), optional Zwei-Faktor (TOTP mit Wiederherstellungscodes),
  „Mit Google anmelden/registrieren“ (erscheint erst, wenn `GOOGLE_CLIENT_ID`/`GOOGLE_CLIENT_SECRET` gesetzt sind).
- Kurzer Access-Token (60 min) und rotierender Refresh-Token (90 Tage) im Keychain; Netzwerkfehler melden nie ab.
- „Angemeldet bleiben“ aus: Die Sitzung endet beim nächsten App-Start.

## Wenn der Sync hängt

Kontoeinstellungen › Sync zeigt den Grund (keine Verbindung, Server-Fehler, Speicher voll, Server-Update nötig).
„Chats sind synchronisiert. Für Projekte … braucht der Server das Update“ heißt: auf dem Server
`./deploy/deploy.sh` ausführen.
