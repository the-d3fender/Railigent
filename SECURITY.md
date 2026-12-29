# Security Policy

## Supported Versions

| Version | Supported |
| --- | --- |
| 0.1.x | Yes |

## Reporting a Vulnerability

Please **do not** open a public GitHub issue for security vulnerabilities.
Instead, report security issues privately through GitHub Security Advisories on the repository so maintainers can investigate, prepare a fix, and coordinate disclosure responsibly.

## Security Boundaries & Limitations

Railigent is designed with security-first defaults:

- **No arbitrary code, shell, or SQL execution**: Tools must be explicitly registered and allowlisted on an agent.
- **Strict parameter validation**: Tool inputs are validated against JSON Schema (`additionalProperties: false` by default).
- **Explicit authorization & fail-closed human approvals**: Sensitive tools support `permission` checks, `authorize?` hooks, global `authorization_handler`, and `requires_approval` (which fails closed if no approval handler grants approval).
- **Execution budgets**: Configurable `max_iterations`, `max_tool_calls`, `timeout`, `max_tokens`, and `max_cost` limits mitigate runaway loops and cost spikes.
- **Secret protection**: API keys are resolved from environment variables or Rails encrypted credentials (never hardcoded), sent via HTTP headers (never query strings), and filtered from `inspect`, error messages, audit events, and logs.
- **Prompt privacy**: `config.log_prompts` defaults to `false`, omitting prompts, messages, and tool arguments from telemetry payloads and logs.

### Important Note on Prompt Injection

**Prompt injection cannot be completely prevented.** Large language models can be manipulated by untrusted user messages or retrieved documents (indirect prompt injection) into attempting unintended tool calls or producing malicious content.

To defend your Rails application in depth:

1. Never rely on system prompt wording alone for security enforcement.
2. Scope every tool's data access to the authenticated `actor` (never trust model-supplied user/tenant IDs without authorization checks).
3. Mark state-mutating, destructive, or financial tools with `permission` and `requires_approval true`.
4. Escape or sanitize model output before rendering it in HTML (note: `Railigent::Streaming::TurboBroadcaster` escapes HTML by default).
5. Enforce tight execution budgets (`max_iterations`, `max_tool_calls`, `timeout`, `max_cost`).
