# Authentifizierung und Anbieterfreigaben

Recherche-Stand: **16.12.2026**. Anbieterbedingungen ändern sich, deshalb vor jedem Release erneut prüfen.

## Grundsätze

- Nur offiziell unterstützte Verfahren. Keine inoffiziellen Web-Endpunkte, keine extrahierten Cookies oder Session-Tokens.
- SmartCode sieht und speichert **nie** Passwörter. Die Anmeldung läuft im System-Browser-Sheet
  (`ASWebAuthenticationSession`), nie in einer eingebetteten WebView.
- Tokens und API-Schlüssel liegen ausschließlich im iOS-Schlüsselbund
  (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, kein iCloud-Sync).
- Tokens werden **nie** zwischen Anbietern weitergegeben.
- Ein Verbindungsstatus wird nie simuliert. Angezeigt wird immer der tatsächlich geprüfte Zustand.

## OpenAI – Sign in with ChatGPT (SIWC)

Quellen:
- https://developers.openai.com/siwc/quickstart
- https://developers.openai.com/siwc/native-mobile
- https://developers.openai.com/siwc/token-sharing-open-source
- https://developers.openai.com/siwc/token-sharing-open-source/sign-in
- https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference

### Was OpenAI dokumentiert

- SIWC ist für ausgewählte kommerzielle Partner in einer **begrenzten Testphase** verfügbar.
- **ChatGPT-Abonutzung** (Inferenz über den Plan) steht allen **Open-Source-Partnern** und ausgewählten privaten
  Clients offen. Berechtigt sind ChatGPT-**Plus**- und **Pro**-Abonnenten.
- Kostenpflichtige oder gehostete (remote) Apps müssen sich über ein **Interessenformular** bewerben.
- OpenAI bietet für iOS kein eigenes SDK. Vorgeschrieben ist `ASWebAuthenticationSession`, eingebettete WebViews können abgelehnt werden.

### Was SmartCode implementiert (Open-Source-Flow)

| Schritt | Umsetzung |
|---|---|
| Host-ID | Zufällige UUIDv4 als `urn:uuid:…`, einmal erzeugt und im Schlüsselbund gespeichert (`HostIdentity`) – keine E-Mail, keine Nutzer-ID |
| Registrierung | Erste Anmeldung mit `client_id=dynamic_agent_client`, `agent_name_hint=SmartCode`, `ext_agent_host_id`. Die zurückgegebene `oaiapp_…`-ID wird pro Konto gespeichert und bei Neuanmeldung wiederverwendet |
| Authorize | `https://auth.openai.com/api/accounts/authorize` mit `response_type=code`, `scope=openid profile email offline_access resource.invoke chatgpt.tokens.use.direct`, `resource=https://api.openai.com/v1`, `state`, `nonce`, `code_challenge` (S256) |
| Redirect | `http://127.0.0.1:1455/auth/callback` (Loopback, wie für Open-Source-Clients verlangt). Ein In-App-Listener (`LoopbackCallbackServer`, nur 127.0.0.1) nimmt den Code an und leitet auf `smartcode://oauth/complete` weiter. Damit schließt sich das Anmeldefenster |
| Token | `POST https://auth.openai.com/api/accounts/oauth/token` (form-encoded, `authorization_code`, `code_verifier`, `redirect_uri`, `resource`, ohne Client-Secret) |
| ID-Token | RS256-Signatur gegen JWKS (aus OIDC-Discovery), `iss`, `aud` = ausgegebene Client-ID, `exp`, `nonce`. `sub` = Kontoidentität |
| Scopes | Wird `chatgpt.tokens.use.direct` nicht gewährt, zeigt die App das an. Inferenz ist dann nicht möglich |
| Inferenz | `POST https://api.openai.com/v1/responses` mit `Authorization: Bearer`, **immer `store: false` und `stream: true`** |
| Modelle | `GET https://api.openai.com/v1/models`, Feld `models[]`, nur `visibility == "list"`, `slug`/`display_name` |
| Limits | Fehler `subscription_sharing_usage_limit_exceeded` / `subscription_sharing_usage_unavailable` werden verständlich angezeigt. Das Modell pausiert 15 Minuten im Router |
| Refresh | Access-Token, Ablauf, Scopes und rotierender Refresh-Token werden **gemeinsam** ersetzt. Der Request nutzt den OAuth-2.0-Standard (`grant_type=refresh_token`). **Annahme**, weil die OpenAI-Seite das Format nicht nennt |
| Mehrere Konten | Ein Token-Satz pro `sub`. Kontowechsel, Entfernen und Neuanmeldung in *Verbundene Konten* |

### Freigabeprozess (zu erledigen durch den Herausgeber)

1. Klären, ob SmartCode als **Open-Source**-Client veröffentlicht wird (Quellcode öffentlich, läuft lokal auf dem
   Gerät des Nutzers). Nur dann gilt der dokumentierte Open-Source-Flow.
2. Wird SmartCode **kostenpflichtig** oder **gehostet** angeboten, über das Interessenformular auf
   developers.openai.com eine Freigabe beantragen. Bis zur Freigabe die Abo-Nutzung nicht bewerben.
3. Als freigegebener Partner einen **öffentlichen Client** pro Umgebung (iOS) registrieren
   (https://developers.openai.com/siwc/request-client-id) und eine **HTTPS-Callback-URL** eintragen.
4. Für den Partner-Flow den Universal Link einrichten:
   - Entitlement `com.apple.developer.associated-domains` mit `applinks:<domain>` und `webcredentials:<domain>`
     (Vorlage in `App/SmartCode.entitlements`)
   - `/.well-known/apple-app-site-association` auf der Domain mit dem Callback-Pfad unter `applinks` und der App-ID unter `webcredentials.apps`
   - `ChatGPTAuthConfiguration.redirectURI` auf die HTTPS-URL setzen. Der Code nutzt dann automatisch
     `ASWebAuthenticationSession(callback: .https(host:path:))` (iOS 17.4+)
5. Branding-Vorgaben einhalten: Schaltfläche „Sign in with ChatGPT“ / „Continue with ChatGPT“, nur freigegebene
   OpenAI-Logos. Das SmartCode-App-Icon enthält bewusst kein fremdes Logo.

### Zu verifizieren am Gerät

- Ob OpenAIs Autorisierungsserver den Loopback-Redirect aus dem iOS-Browser-Sheet annimmt und der In-App-Listener
  den Aufruf erhält. Falls nicht, ist der Partner-Flow mit Universal Link der vorgesehene Weg.

## Anthropic – Claude

Quelle: https://code.claude.com/docs/en/legal-and-compliance (Abschnitt *Authentication and credential use*).

Anthropic schreibt sinngemäß:
- OAuth-Anmeldung ist ausschließlich für Käufer von Claude-Abos gedacht und unterstützt die normale Nutzung von
  Claude Code und anderen nativen Anthropic-Anwendungen.
- Entwickler von Produkten, die mit Claude interagieren (auch mit dem Agent SDK), sollen API-Schlüssel über die
  Claude Console oder einen unterstützten Cloud-Anbieter nutzen.
- Drittanbietern ist es **nicht erlaubt**, einen Claude.ai-Login anzubieten oder Anfragen über Free-, Pro-, Max-
  oder Ultra-Zugangsdaten im Namen ihrer Nutzer zu leiten. Claude.ai-Zugangsdaten oder Session-Tokens dürfen nicht
  gesammelt, gespeichert oder vermittelt werden.

### Konsequenz für SmartCode

- **Keine Claude-Abo-Verbindung.** In *Verbundene Konten* steht „Claude-Abonnement: Nicht verfügbar“ mit Begründung
  und Link zur Richtlinie (`AnthropicProvider.subscriptionStatus`).
- **Optional:** offizielle Claude API mit eigenem API-Schlüssel des Nutzers.
  - Der Schlüssel wird vor dem Speichern mit `GET /v1/models` geprüft (kostenlos).
  - Gespeichert wird er nur im Schlüsselbund.
  - Kostenpflichtige Anfragen sendet SmartCode erst, wenn der Nutzer unter *Einstellungen › API-Verbindungen* zustimmt.
    Die Zustimmung prüft der Provider selbst noch einmal.
- Fehlende Voraussetzung für eine Abo-Integration: eine ausdrückliche Vereinbarung mit Anthropic
  (Kontakt: https://www.anthropic.com/contact-sales). Ohne sie bleibt die Funktion aus.

## Worker Server

Siehe [WORKERS.md](WORKERS.md): Bearer-Token, serverseitig nur als SHA-256-Hash gespeichert, Prüfung in konstanter Zeit.
