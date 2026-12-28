# Home Overview: External App Connectivity & Latency Probe (iOS / iPadOS)

## Overview

Adds an **App Connectivity** card to the iOS / iPadOS Home Overview dashboard (`MobileHomeOverviewDashboard`) that checks reachability and latency to common external services from a user-selected SSH server's exit network.

- **Probe source**: Runs **only** on the selected SSH server via its existing `MonitorSession.withShell(_:)` connection — never probes the iPhone/iPad's own network and never requires installing a remote agent.
- **Platform scope**: Shared logic in `Foundation/TamioModule/Sources/TamioModule/Connectivity/`; UI in `Application/TamioMobile` (`Application/Tamio` macOS UI is untouched).
- **AI service entries**: Built-in entries for ChatGPT (`https://chatgpt.com/`), Claude (`https://claude.ai/`), and Gemini (`https://gemini.google.com/`) check plain HTTPS web reachability only. No AI API, model call, or agent feature is involved.

## Architecture

### Shared Module (`Foundation/TamioModule/Sources/TamioModule/Connectivity/`)

| File | Responsibility |
|---|---|
| `AppConnectivityModels.swift` | Probe kinds (`https`, `tcp`), categories (`general`, `aiServices`, `telegram`, `custom`), built-in 16-target catalog (Google, YouTube, GitHub, Cloudflare, Apple, Netflix, Discord, Wikipedia, ChatGPT, Claude, Gemini, Telegram DC1–DC5), honest 4-state status (`reachable`, `restricted`, `failed`, `unknown`), failure taxonomy, sample and report models. |
| `AppConnectivityValidation.swift` | Strict validation for target names, IDs, `http://`/`https://` URLs (rejects `file://`, `ftp://`, `gopher://`, embedded credentials, invalid hosts/ports, whitespace, control characters and shell metacharacters), and TCP `host:port` / `[IPv6]:port` targets (port `1...65535`). |
| `AppConnectivityScript.swift` | `AppConnectivityScriptBuilder` generates a single POSIX `sh` script executing probes in bounded concurrent waves (`maxConcurrency = 6`, `--connect-timeout 3 --max-time 5`) with every parameter escaped via `ShellQuote.single`, no `sudo`, and no `2>/dev/null` error suppression. `AppConnectivityParser` parses tab-delimited `@@TAMIO-APP-META@@` / `@@TAMIO-APP-PROBE@@` / `@@TAMIO-APP-DONE@@` lines. |
| `AppConnectivityStore.swift` | `@MainActor` store persisting custom/toggled targets as versioned JSON in `UserDefaults`, persisting the last selected exit node ID, and caching latest reports per server in memory. |
| `AppConnectivityRunner.swift` | Blocking SSH executor invoked inside `MonitorSession.withShell(_:)` with an overall command timeout budget. |

### Remote Probing Strategy & Honest Classification

- **HTTPS probes**: Uses `curl -I -L --max-redirs 3` (HEAD) with `-w` stage timings (`time_namelookup`, `time_connect`, `time_appconnect`, `time_starttransfer`, `time_total`). Falls back to a bounded GET (`--max-filesize 262144`) when a server returns `405`, `501`, or `000`.
- **TCP probes** (Telegram DC1–DC5 and custom `host:port`): Automatically selects the cleanest available remote tool in order: `python3` (`socket.getaddrinfo` + `socket.connect`), `timeout` + `bash` `/dev/tcp`, `nc -z`, or `curl telnet://` fallback.
- **Status honesty**:
  - **Reachable**: HTTP 2xx/3xx (or configured expected status codes) or successful TCP handshake.
  - **Restricted**: Real HTTP 4xx/5xx responses (e.g. `403`, `429`, `451`, `500`) shown with their actual status code.
  - **Failed**: Categorized into `DNS`, `Refused`, `TLS`, `Timeout`, or `Error` with sanitized stderr detail.
  - **Unknown**: Reported explicitly when `curl` / TCP probe tools are missing, the SSH session is unavailable, or the server returned empty/malformed output — latency is never fabricated.

### iOS / iPadOS UI (`Application/TamioMobile`)

- `MobileAppConnectivityCard.swift`: Compact adaptive card embedded in `MobileHomeOverviewDashboard` with an SSH exit-node selector (defaulting to the most recently active connected `MonitorSession`), Test / Retest / Cancel controls, an enable-Live-Server-Status prompt when monitoring is off, a compact status grid for external apps, and a dedicated Telegram DC1–DC5 strip.
- `MobileAppConnectivityDetailView.swift`: Sheet showing full per-target stage timings (TCP, TLS, TTFB, Total, DNS), real HTTP codes and failure details, plus custom target creation/editing (with live validation preventing invalid saves), enable/disable toggles, swipe-to-delete, and reset to defaults.

## Verification

- **Unit tests**: `Foundation/TamioModule/Tests/TamioModuleTests/AppConnectivityTests.swift` covers default targets, URL & TCP anti-injection validation, script generation & `ShellQuote`, HTTP/TCP/failure/missing-tool/malformed/empty parsing, and `UserDefaults` persistence.
- **Localization**: 70 new user-facing keys translated across all 5 iOS languages (`en`, `zh-Hans`, `zh-Hant`, `ja`, `ko`) in `Application/TamioMobile/TamioMobile/Resources/Localizable.xcstrings`.
