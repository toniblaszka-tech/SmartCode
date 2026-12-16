# Provider

## `AIProvider`

```swift
public protocol AIProvider: Sendable {
    var id: ProviderID { get }
    func connectionStatus() async -> ConnectionStatus        // real, never simulated
    func availableModels() async throws -> [AIModel]        // loaded live
    func stream(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error>
    func usageInfo() async -> UsageSnapshot?                 // only official data
}
```

Fähigkeiten pro Provider:

| Fähigkeit | OpenAI (Abo / API) | Anthropic (API) |
|---|---|---|
| Authentifizierung | SIWC OAuth + PKCE / API-Schlüssel | API-Schlüssel |
| Modellliste | `GET /v1/models` | `GET /v1/models` |
| Chat + Streaming | Responses API, SSE | Messages API, SSE |
| Tool Calling | `function`-Tools (Stream-Events werden geparst) | `tool_use`-Blöcke |
| Bilder | `input_image` (data URL) | `image` (base64) |
| Dateien | `input_file` (PDF/Text) | `document` (PDF), Text inline |
| Nutzungsinfo | nicht offiziell verfügbar → `nil` | nicht im API → `nil` |
| Abbruch | Task-Cancellation beendet die HTTP-Verbindung | dito |

## Fehlerabbildung

| Quelle | `AIProviderError` | UI |
|---|---|---|
| Keine Verbindung | `.offline` | „Keine Internetverbindung“ + Erneut versuchen |
| 401 bei SIWC | `.sessionExpired` | „Erneut anmelden“ |
| `subscription_sharing_usage_limit_exceeded`, 429 | `.usageLimitReached` | Hinweis; Modell 15 Min. im Router gesperrt; Fallback |
| `subscription_sharing_usage_unavailable` | `.providerApprovalMissing` | Hinweis auf fehlende Freigabe |
| 404 / `model_not_found` | `.modelUnavailable` | Fallback / Hinweis |
| 5xx, `overloaded_error` | `.server` | Fallback; Circuit Breaker nach 3 Fehlern |
| API ohne Zustimmung | `.apiCostsNotApproved` | Hinweis auf *API-Verbindungen* |
| Budget | `.budgetExceeded` | Abbruch mit Grund |
| Abgebrochen | `.cancelled` | „Gestoppt“ an der Teilantwort |

## Capability Registry

Anbieter liefern keine Stärkeprofile. Die Registry ordnet deshalb Modellfamilien (z. B. `haiku`, `sonnet`, `opus`,
`mini`, `nano`, `codex`, `o3`, `gpt-5`) Profilen zu: Qualität, Geschwindigkeit, Coding, Reasoning, Schreiben, Tier.
Neue, unbekannte Modelle erhalten ein neutrales Profil. Preise sind konservative **Schätzungen pro Tier**, werden in der UI
als „Schätzung“ markiert und lassen sich überschreiben (`pricingOverrides`).

## Geplante Anbieter

Google Gemini, Mistral, DeepSeek und Ollama lassen sich als weitere `AIProvider`-Typen ergänzen, siehe
ARCHITECTURE.md, Abschnitt „Einen neuen Anbieter hinzufügen“. Für jeden Anbieter vorher prüfen, welche
Authentifizierung für Drittanbieter-Apps erlaubt ist.
