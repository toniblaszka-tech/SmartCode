# SmartCode – Bedrohungsmodell (Closed Beta)

Stand 22.12.2026. Methode: Datenflüsse und Vertrauensgrenzen, STRIDE je Grenze, Abgleich mit OWASP ASVS, API Security Top 10 und MASVS.

## Was geschützt wird
1. API-Schlüssel, SSH-Zugänge und Anbieter-Tokens der Nutzer
2. Chats, Projekte und Dateien
3. Konten und Sitzungen, besonders das Inhaber-Konto
4. Der VPS und seine Rechenleistung
5. Die Auslieferung (Repository, Pipeline, IPA)

## Grundannahme
Die App ist **nicht vertrauenswürdig**. Jede IPA lässt sich herunterladen, zerlegen, verändern und neu signieren. Deshalb entscheidet
ausschließlich der Server über Identität, Rolle, Beta-Zugang, Funktionen und Limits. Eine veränderte App kann nur, was dieses Konto ohnehin darf.

## Vertrauensgrenzen

| Grenze | Bedrohung | Gegenmaßnahme | Rest |
|---|---|---|---|
| App → API | gefälschte Rolle, Nutzer-ID, Build-Nummer | Rolle und Besitz nur aus der Datenbank, Prüfung an der zugeordneten Route | Build-Nummer ist nur ein Hinweis |
| Internet → Anmeldung | Passwort-Raten, Code-Raten | Limits pro Adresse (IPv6 /64) und Konto, scrypt, Sperre auch für den zweiten Faktor | Ein Angreifer kann ein Konto 15 Min. sperren |
| Browser → Verknüpfung | fremdes Konto unterschieben | Bestätigung mit Einmal-Code durch die angemeldete App, PKCE, State, Nonce | – |
| Konto → Konto | Zugriff auf fremde Jobs, Modelle, Server, Tresor | Jede Abfrage mit Besitzer-Bedingung; Tresor an Konto und Eintrag gebunden | – |
| Tester → Verwaltung | Rechteausweitung, gestohlene Sitzung | Serverrolle, Protokoll; frischer zweiter Faktor für Anbieter-Zugangsdaten, für die übrige Verwaltung einschaltbar | Übernommene Sitzung eines Verwaltungskontos; Schadsoftware auf dem Gerät des Inhabers |
| Server → Netz (DeepSearch, SSH) | Zugriff auf interne Dienste, DNS-Rebinding | nur öffentliche Adressen, Prüfung beim Verbindungsaufbau, eigener Server gesperrt | – |
| Webseite/Datei → KI | Prompt Injection | Inhalte gelten als Daten; Werkzeuge haben eigene Prüfungen; Serverbefehle nur nach Freigabe mit gebundenem Inhalt | Ein Modell kann falsche Texte liefern |
| KI-Skript → Blender | Ausbruch aus dem Skript | Prüfung, eigener Container ohne Geheimnisse des Dienstes, kein Internet, Limits; standardmäßig aus | Der Worker kennt Datenbank- und Redis-Zugang |
| Container → Host | Ausbruch | nicht privilegiert, keine Capabilities, schreibgeschützt, kein Docker-Socket | Kernel-Lücken |
| Pipeline → IPA | eingeschleuster Code | nur Lese-Rechte, festgelegte Actions, Scans blockieren, signierter Herkunftsnachweis | Übernahme des GitHub-Kontos |

## Angreifer außerhalb des Modells
Physischer Zugriff auf ein entsperrtes iPhone, ein kompromittierter Contabo-Host und staatliche Angreifer.
