# Security Guide

Deploying AI agents in a Rails application introduces distinct security risks compared to deterministic request/response code. Railigent provides concrete guardrails and safe defaults, while encouraging defense-in-depth at the application layer.

## Understanding Prompt Injection

**Prompt injection cannot be completely prevented.** Untrusted text in user prompts, emails, PDFs, web pages, or database records can instruct an LLM to ignore system prompts or attempt unauthorized tool calls.

Because the model itself is an untrusted caller, Railigent enforces security boundaries in deterministic Ruby code outside the model:

1. **Tool Allowlists**: Only tools explicitly declared on the agent can execute. Calling any unregistered tool name raises `Railigent::ToolNotFoundError`.
2. **Strict Schema Validation**: Every tool argument payload is validated against JSON Schema (`Railigent::Tool::SchemaValidator`) with `additionalProperties: false` by default.
3. **Explicit Authorization**:
   - Declare `permission :issue_refunds` on tools or override `authorize?(actor:, arguments:, context:)`.
   - Configure a global `Railigent.configuration.authorization_handler` to integrate with Pundit, CanCanCan, or custom RBAC.
   - Scope every Active Record query inside tools to `actor` (never rely on a model-supplied `user_id` without checking ownership!).
4. **Human-in-the-Loop Approval**:
   - Declare `requires_approval true` (or a conditional block such as `requires_approval { |arguments:, **| arguments[:amount].to_f > 100 }`).
   - Tools requiring approval fail closed (`ToolApprovalRequiredError`) if no approval handler is provided or if approval is denied (`ToolApprovalDeniedError`).
5. **Execution Budgets**:
   - Always enforce `max_iterations`, `max_tool_calls`, `timeout`, and optionally `max_tokens` / `max_cost`.
6. **Secret & PII Hygiene**:
   - Keep `config.log_prompts = false` in production so prompts and tool arguments are omitted from `ActiveSupport::Notifications` and logs.
   - Store API keys in environment variables or Rails encrypted credentials.
   - `Railigent::Instrumentation::Sanitizer` redacts configured `filter_keys` and common API key/Bearer patterns from error messages, audit events, and logs.
7. **Active Job Class Validation**:
   - `Railigent::Jobs::AgentRunJob` strictly verifies that `agent_class_name` resolves to a subclass of `Railigent::Agent` before instantiation.
