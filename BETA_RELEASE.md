# SmartCode – Closed Beta 1.0

## Verteilung

- **TestFlight:** nicht möglich ohne kostenpflichtiges Apple Developer Program (99 $/Jahr). Noch nicht freigegeben.
- **Aktuell:** unsignierte IPA aus GitHub Releases (`build-N`), Installation per SideStore/AltStore mit eigener Apple-ID.
  Jede Release-Notiz enthält Commit und **SHA-256** der IPA; zusätzlich liegt `SmartCode.ipa.sha256` am Release.
  Mit kostenloser Apple-ID muss SideStore die App alle 7 Tage auffrischen (Apple-Vorgabe).

## Was die Beta schützt

- Ohne Anmeldung **und** gültigen Beta-Zugang kommt niemand über den Willkommens-Bildschirm hinaus.
- Der Server lehnt jede geschützte Anfrage ohne Zugang ab (`SECURITY.md`).
- Codes, Tester, Funktionen, Wartung und Versionen steuert der Inhaber in der App oder per Konsole (`ADMIN_GUIDE.md`).

## Ablauf für Tester

1. IPA installieren (Link + SHA-256 vom Inhaber)
2. App öffnen → „Willkommen bei SmartCode Beta“ → anmelden oder Konto erstellen (E-Mail, Google, GitHub, Discord)
3. Einladungscode `SC-BETA-…` eingeben (Groß-/Kleinschreibung und Bindestriche egal, Einfügen-Knopf)
4. Beta-Bedingungen lesen und bestätigen
5. Feedback: Einstellungen › Beta & Feedback

## Ablauf für den Inhaber

Siehe `DEPLOYMENT.md` (Reihenfolge) und `ADMIN_GUIDE.md` (Bedienung).

## Freigabe-Regeln

Eine IPA wird nur veröffentlicht, wenn Sicherheits-Scans, Backend-Tests und App-Build bestanden haben. Jedes Release enthält SHA-256, Stückliste (SBOM)
und einen signierten Herkunftsnachweis: `gh attestation verify SmartCode.ipa --repo toniblaszka-tech/SmartCode`.
Die IPA selbst ist unsigniert; SideStore signiert sie mit deiner Apple-ID.

## Status dieses Releases

Siehe `TEST_RESULTS.md` (was wirklich getestet ist) und `KNOWN_ISSUES.md` (was fehlt).
