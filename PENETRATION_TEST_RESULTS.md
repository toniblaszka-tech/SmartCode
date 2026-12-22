# SmartCode – Ergebnisse des Penetrationstests

Stand 22.12.2026. Ziel: ausschließlich lokale und CI-Testumgebungen mit echter Postgres-, Redis- und SSH-Instanz. **Nicht** gegen die Produktion.
Die Angriffe sind automatische Tests und laufen vor jeder Veröffentlichung. 13 davon waren vor der Reparatur erfolgreich.

| Angriff | Ergebnis | Test |
|---|---|---|
| Anfragen ohne Beta-Freigabe, auch mit veränderter Pfad-Schreibweise | abgelehnt | beta, jobIsolation |
| Gefälschte Rolle in Kopfzeile oder Profil-Daten | wirkungslos | security |
| Verwaltung ohne Rolle; mit `ADMIN_SECOND_FACTOR=true` auch ohne 2FA, mit abgelaufener oder fremder Bestätigung | abgelehnt | security |
| Wiederholter Zwei-Faktor-Code | abgelehnt | security, accounts |
| Zugriff auf fremde Aufgaben, Modelle, Server, Dateien | nicht gefunden (404) | jobIsolation, security, serverConnect |
| Fremde Tresor-Einträge, vertauschte oder gekürzte Verschlüsselung | abgelehnt | vault, security |
| Limits umgehen: erfundene Token, parallele Anfragen, volle Chats | gebremst | security |
| Inhaber-Code zweimal, erraten, als Beta-Code | abgelehnt | beta |
| Beta-Code: falsch, abgelaufen, gleichzeitig von 4 Konten | höchstens eine Aktivierung | beta |
| Ungültige, abgelaufene, wiederverwendete Sitzungsschlüssel | abgelehnt, Sitzung beendet | accounts |
| SSH-Freigabe verändern oder doppelt nutzen, geänderter Host-Schlüssel | abgelehnt | serverConnect |
| Verbindung zu internen Adressen, DNS-Rebinding, zum SmartCode-Server | gesperrt | security |
| Konto-Verknüpfung unterschieben, Anmelde-Code abfangen | abgelehnt | security |
| Unerlaubte KI-Skripte für Blender | vor dem Start abgelehnt | blender |
| Datei-Upload, der kein Bild ist | abgelehnt | beta, accounts |
| Beschädigtes Backup, falsche Passphrase beim Export | erkannt | stack-test |
| Redis ohne Passwort, Datenbank vom Proxy aus | abgelehnt | stack-test |

**Prompt Injection:** Geprüft ist, dass Werkzeuge unabhängig vom Modell nur eigene Daten erreichen und Serverbefehle ohne Freigabe nicht laufen.
Ob ein Modell durch eine Webseite zu falschen *Aussagen* verleitet wird, lässt sich nicht ausschließen.

**Nicht getestet:** Produktion, Überlastung (DoS) in großem Umfang, der VPS selbst.
