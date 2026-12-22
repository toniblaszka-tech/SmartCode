# SmartCode – Security Audit (Übersicht)

Stand 22.12.2026. Das Repository ist öffentlich, deshalb stehen hier Bereiche und Ergebnisse, aber keine Angriffswege.
Den vollständigen Bericht hat der Inhaber.

| Schweregrad | Anzahl | Offen |
|---|---|---|
| Critical | 0 | 0 |
| High | 2 | 0 |
| Medium | 11 | 0 |
| Low | 6 | 0 |
| Informational | 1 | 0 |

| Bereich | Schweregrad | Status |
|---|---|---|
| Zwei-Faktor-Anmeldung | High | behoben, nachgetestet |
| Kontoverknüpfung (GitHub, Google, Discord) | High | behoben, nachgetestet |
| Anfragelimits | Medium | behoben, nachgetestet |
| Speicherplatz für Chats | Medium | behoben, nachgetestet |
| Inhaber-Rechte | Medium | behoben, nachgetestet |
| Blender-Container | Medium | behoben, nachgetestet |
| Verwaltung | Medium | behoben, nachgetestet |
| Anmelde-Hook und Beta-Gate | Medium | behoben, nachgetestet |
| Server Connect und DeepSearch (SSRF) | Medium | behoben, nachgetestet |
| Build-Pipeline | Medium | behoben, nachgetestet |
| Aufgabenlimits | Medium | behoben, nachgetestet |
| Lesbare Kopie der Nutzerdaten | Medium | behoben, nachgetestet |
| Backups | Medium | behoben, nachgetestet |
| Redis und Container | Low | behoben, nachgetestet |
| Anmelde-Code der App | Low | behoben, nachgetestet |
| DeepSearch (DNS-Rebinding) | Low | behoben, nachgetestet |
| Blender-Aufgaben | Low | behoben, nachgetestet |
| Tresor-Verschlüsselung | Low | behoben, nachgetestet |
| IPA | Low | behoben, nachgetestet |
| Abhängigkeiten und Image | Informational | behoben, nachgetestet |

## Womit geprüft wurde

- Von Hand: Backend-Routen, Anmeldung, Tresor, Server Connect, Blender, DeepSearch, Beta- und Inhaber-System, Deploy-Skripte, Workflows; in der App gezielt Schlüsselbund, Webansichten, Anmeldung und Verwaltung
- Werkzeuge: Semgrep, CodeQL (Backend und Web), Gitleaks (gesamter Verlauf), npm audit, OSV-Scanner, Trivy (Backend-Image), zizmor, Shellcheck
- Grundlage: OWASP API Security Top 10, ASVS und MASVS als Prüfraster, keine formale Zertifizierung

## Was nicht geprüft wurde

- **Der VPS selbst** (Pakete, Ports, SSH, Protokolle): kein Zugang von hier. Das Prüfskript liegt bereit und wurde nur auf Testmaschinen ausgeführt.
- CodeQL für Swift, MobSF, OWASP ZAP, Grype und Lynis liefen nicht; ebenso kein CIS-Benchmark-Lauf.
- Das Blender-Image wurde nicht mit Trivy geprüft (auf dem Server standardmäßig aus).
- Die Installation und Bedienung der neuen App auf einem echten iPhone.
- Kein unabhängiger Test durch Dritte. Finder und Reparateur waren derselbe.
