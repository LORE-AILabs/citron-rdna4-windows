# Security policy

0.1.0-beta.1 is a local single-user candidate. HTTP is unauthenticated; loopback is default. Do not expose directly to untrusted clients. Use an authenticated, rate-limited reverse proxy if remote access is required. Treat models as trusted local input; untrusted GGUF files are out of scope. No automatic downloads or model distribution by the engine. Use supported dependencies and keep driver/OS updated. Status/metrics are operational metadata; disable metrics when not needed. Redact paths, prompts, tokens, credentials and logs before reporting.

Completion request bodies are limited to 128 MiB and the HTTP server admits at most eight concurrent clients. Oversized requests are rejected with HTTP 413 and the connection is closed. The limits are per request and per connection rather than an aggregate memory budget; slow or long-running clients can occupy the available connection slots and delay monitoring endpoints. These bounds do not authenticate clients or make the server safe for untrusted networks; JSON metadata also counts toward the body limit.

Report vulnerabilities privately to the maintainer via GitHub private vulnerability reporting if enabled; otherwise request a private reporting channel without publishing exploit details. No production or multi-tenant security guarantee.

See [public-tree portability and privacy](docs/VALIDATION.md#public-repository-portability-and-privacy). Before submitting diagnostics, redact machine-specific identifiers and review the tracked-tree guard; it is not a secret scanner or history cleanup.
