# Railigent Architecture

Railigent is organized into clean, loosely coupled components aligned with Ruby and Rails conventions and autoloaded via Zeitwerk:

```text
Railigent
├── Configuration          Global defaults, budgets, provider settings, redaction
├── Railtie                Rails integration (logger, autoload paths, log subscriber, generators)
├── Agent                  Declarative Ruby DSL for defining and running agents
├── Providers              Provider-independent adapters (Ollama, OpenAI, Anthropic, Gemini, Mock, custom)
│   └── HTTPClient         Stdlib Net::HTTP wrapper with timeouts, retries, streaming, redaction
├── Tool                   Service objects, allowlisted methods, JSON Schema validation, permissions, approvals, audits
├── Conversation           Stateless Message & Context value objects
├── Execution              Engine loop, Budget, CancellationToken, Usage, StreamChunk, Response
├── Memory                 Optional Store adapters (:none, :in_memory, :active_record)
├── Jobs                   Active Job AgentRunJob (retries, idempotency, state tracking, recovery)
├── Workflow               Sequential steps, conditions, handoffs, Context, Trace, optional Parallel
├── Streaming              SSEFormatter (ActionController::Live), CableBroadcaster, TurboBroadcaster
└── Instrumentation        ActiveSupport::Notifications wrapper, Sanitizer, LogSubscriber
```

## Execution Lifecycle

When `SupportAgent.run("Help me find my invoice")` is called:

1. `Railigent::Execution::Engine` creates (or loads) a `Conversation::Context`, builds an `Execution::Budget`, resolves the configured `Providers::Base` adapter, and optionally persists a `:running` run record via `Railigent::Memory::Store`.
2. `before_run` callbacks execute; the user message is appended to the conversation (and persisted if memory is enabled).
3. Inside the agentic loop:
   - Cooperative cancellation (`CancellationToken#check!`) and budget checks (`max_iterations`, `timeout`) run first.
   - `provider.chat(...)` runs wrapped in `railigent.provider.request` instrumentation.
   - Usage tokens and optional estimated cost accumulate and are checked against `max_tokens` and `max_cost`.
   - If the provider returns tool calls:
     - `Tool::Executor` enforces allowlist lookup, `SchemaValidator`, authorization, fail-closed human approval, timeout-bounded execution, structured `Tool::Result`, and immutable `Tool::AuditEvent`.
     - Tool outputs are serialized back into the conversation as `:tool` messages and the loop continues.
   - Otherwise, the loop completes and returns a structured `Execution::Response`.
4. `after_run` (or `on_error`) callbacks run and final run status/metrics are recorded.

## Zero Unnecessary Dependencies

Runtime dependencies are intentionally minimal:

- `activesupport` (`>= 8.1.4.1`) — notifications and core Rails helpers
- `activejob` (`>= 8.1.4.1`) — background agent execution
- `railties` (`>= 8.1.4.1`) — Railtie and Rails generators
- `zeitwerk` (`>= 2.6`) — autoloading

HTTP networking uses Ruby's standard library `net/http`, `uri`, `json`, and `openssl`. Active Record is strictly optional and loaded lazily only when `:active_record` persistence is used.
