# Connectors (MCP)

SmartCode connects to external services through the official **Model Context Protocol** (Streamable HTTP),
the same standard Claude's connectors and ChatGPT's apps use.

## How it works
- `Connectors/MCPClient.swift` (SmartCodeKit) is a dual-era client: it speaks the stateless
  2026-07-28 protocol (`_meta`, `Mcp-Method`, `Mcp-Name`, `Mcp-Param-*` headers) and falls back to the
  legacy `initialize` handshake with `Mcp-Session-Id` (2025-03-26 … 2025-11-25) as the spec describes.
- `Connectors/MCPOAuth.swift` implements MCP authorization: RFC 9728 resource metadata, RFC 8414 / OIDC
  discovery, RFC 7591 dynamic client registration, PKCE S256, RFC 8707 `resource`, RFC 9207 `iss` check,
  refresh tokens. The sign-in page opens in `ASWebAuthenticationSession`; passwords never touch the app.
- Services without app registration (GitHub) use a personal access token the user creates.
- Tokens are stored only in the Keychain and are never sent to an AI provider.

## Safety
- Tools are offered to the model as `service__tool`. Tool results are marked as untrusted data in the
  system prompt.
- Approval per connector: *Ask before changes* (default — tools without `readOnlyHint` need a tap),
  *Always ask*, *Never ask*. Every call is written to the audit log.
- Max. 8 tool rounds per answer, max. 128 tools per request.

## Built-in gallery
GitHub (token), Context7, DeepWiki, Microsoft Learn, Cloudflare Docs, Hugging Face (no sign-in),
Notion, Linear, Sentry, Vercel, Supabase, Stripe (OAuth), plus any custom MCP URL.
Whether an OAuth service accepts SmartCode's automatic registration is decided by the service.
