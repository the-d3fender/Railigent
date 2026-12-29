# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.1.0] - 2026-12-29

### Added
- Standalone Ruby gem foundation with Zeitwerk autoloading, MIT license, and Rails 8.1+ Railtie integration.
- Global `Railigent.configure` API with validation, execution budgets, and redacted `inspect` output.
- Provider-independent adapter architecture (`Railigent::Providers`) with stdlib `Net::HTTP` client featuring timeouts, exponential backoff retries, structured errors, secret redaction, and streaming:
  - Ollama (default local provider, `/api/chat`, NDJSON streaming, tool calling)
  - OpenAI (`/v1/chat/completions`, SSE streaming, tool calling)
  - Anthropic Claude (`/v1/messages`, SSE streaming, `tool_use` / `tool_result`)
  - Google Gemini (`/v1beta/models/{model}:generateContent`, `x-goog-api-key` header, SSE streaming, function declarations)
  - Offline deterministic `Mock` provider for automated tests
  - Extensible custom provider registration (`Railigent::Providers.register`)
- Idiomatic `Railigent::Agent` DSL with static/dynamic instructions, lifecycle callbacks, conversation context, budgets, cooperative cancellation, and structured responses.
- Secure tool calling (`Railigent::Tool::Base`, agent methods, block tools) with strict JSON Schema validation, allowlist enforcement, explicit permissions, fail-closed human approval boundaries, execution timeouts, and sanitized `AuditEvent` records.
- Optional persistence layer (`Railigent::Memory`) supporting `:none` (stateless), `:in_memory`, and `:active_record` (conversations, messages, agent runs, tool executions, status, usage metrics).
- Active Job integration (`Railigent::Jobs::AgentRunJob` and `Agent.run_later`) with retries, idempotency keys, state tracking, and recovery from interrupted runs.
- Multi-agent workflow orchestration (`Railigent::Workflow::Base`) with sequential steps, conditional execution (`if:` / `unless:`), declarative & dynamic handoffs, shared context, failure fallbacks, execution tracing, and optional `Railigent::Workflow::Parallel` extension.
- Provider-neutral token streaming (`Execution::StreamChunk`) with helpers for Rails controllers (`SSEFormatter`), Action Cable (`CableBroadcaster`), and HTML-escaped Turbo Streams (`TurboBroadcaster`).
- `ActiveSupport::Notifications` observability (`Railigent::Instrumentation`) and safe `LogSubscriber` that never logs API keys or prompts by default.
- Rails generators: `railigent:install`, `railigent:agent`, and `railigent:tool`.
