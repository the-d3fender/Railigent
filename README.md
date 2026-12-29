# Railigent
[![Gem Version](https://img.shields.io/gem/v/railigent?label=railigent%20latest&logo=rubygems&logoColor=white&color=red)](https://rubygems.org/gems/railigent)
![Ruby 4.1.0](https://img.shields.io/badge/ruby-4.1.0-CC342D)
[![Rails](https://img.shields.io/badge/rails%20%7C%208.x-D30001)](https://rubyonrails.org)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE.txt)

<p align="center">
  <img src="docs/assets/railigent.png" alt="Railigent" width="600" />
</p>

**Agentic Intelligence on Rails**

Railigent is a production-oriented, open-source agentic AI framework designed specifically for Ruby on Rails. Following Rails conventions over configuration, Railigent makes it simple to build reliable, observable, and security-conscious AI agents without unnecessary gem bloat or mandatory paid API subscriptions.

## Highlights

- **Rails-first conventions**: Railtie integration, Zeitwerk autoloading, Rails generators (`railigent:install`, `railigent:agent`, `railigent:tool`), Rails credentials support, Active Job, optional Active Record persistence, and `ActiveSupport::Notifications`.
- **Provider-independent architecture**: Ships with **Ollama** as the default local provider (no paid subscription required), plus built-in adapters for **OpenAI**, **Anthropic Claude**, **Google Gemini**, an offline **Mock** provider for deterministic tests, and an extensible registry for custom providers.
- **Elegant Agent DSL**: Define models, static or dynamic instructions, tools, execution budgets, and lifecycle hooks in plain idiomatic Ruby.
- **Secure tool calling**: Strict JSON Schema validation (`additionalProperties: false` by default), explicit allowlists, authorization hooks, fail-closed human approval boundaries, execution timeouts, and sanitized audit events. Railigent never executes arbitrary model-generated Ruby, shell commands, or SQL.
- **Optional persistence**: Run completely stateless with zero database tables, in memory, or persisted via Active Record (`railigent_conversations`, `railigent_messages`, `railigent_agent_runs`, `railigent_tool_executions`).
- **Background execution**: Built directly on Active Job with retries, idempotency keys, state tracking, and recovery from interrupted runs.
- **Multi-agent workflows**: Sequential pipelines, conditional steps, agent handoffs, shared context, failure fallbacks, execution tracing, and an optional parallel execution extension.
- **Provider-neutral streaming & observability**: Unified `StreamChunk` interface with helpers for Rails `ActionController::Live` (SSE), Action Cable, and HTML-escaped Turbo Streams, plus structured `ActiveSupport::Notifications` events that never log API keys or prompts by default.

## Requirements

- Ruby `>= 4.1.0`
- Rails `>= 8.1.4.1`
- Optional: [Ollama](https://ollama.com) for free local LLM inference (or an API key for OpenAI / Anthropic / Gemini)

## Installation

Add `railigent` to your Rails application:

```bash
bundle add railigent
```

Run the installer generator:

```bash
bin/rails generate railigent:install
```

If you want Active Record persistence for conversations, runs, and tool executions, run the generated migration:

```bash
bin/rails db:migrate
```

For stateless apps without a database, pass `--skip-migrations`:

```bash
bin/rails generate railigent:install --skip-migrations
```

Generate your first agent and tool:

```bash
bin/rails generate railigent:agent Support --tools search_documents
bin/rails generate railigent:tool SearchDocuments
```

## Quick Start with Local Ollama (Free, No API Key Required)

1. Install and start Ollama locally, then pull a model:

```bash
ollama pull llama3.2
ollama serve
```

2. Define a tool in `app/tools/search_documents_tool.rb`:

```ruby
class SearchDocumentsTool < Railigent::Tool::Base
  tool_name :search_documents
  description "Search customer invoices and support documents"

  param :query, type: :string, required: true, description: "Search keywords"
  param :limit, type: :integer, min: 1, max: 20, description: "Maximum number of results"

  timeout 10

  def call(query:, limit: 5)
    Document.where("title LIKE ?", "%#{ActiveRecord::Base.sanitize_sql_like(query)}%")
            .limit(limit)
            .pluck(:id, :title)
  end
end
```

3. Define an agent in `app/agents/support_agent.rb`:

```ruby
class SupportAgent < Railigent::Agent
  model "llama3.2"
  instructions "You are a helpful support agent."
  tool :search_documents
end
```

4. Run the agent:

```ruby
response = SupportAgent.run("Help me find my invoice")
puts response.content
puts response.usage.to_h
```

## Configuration

Configure Railigent in `config/initializers/railigent.rb`:

```ruby
Railigent.configure do |config|
  config.default_provider = :ollama
  config.default_model = "llama3.2"
  config.max_iterations = 10
  config.max_tool_calls = 25
  config.timeout = 60
  config.persistence = :none # :none, :in_memory, or :active_record
  config.log_prompts = false # safe default: never log prompts or API keys

  # Optional cost estimation (USD per 1M tokens)
  config.cost_per_million_tokens["gpt-4o-mini"] = { input: 0.15, output: 0.60 }
end
```

Never hardcode API keys. Providers automatically read environment variables (`OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `GEMINI_API_KEY`, `OLLAMA_HOST`) or Rails encrypted credentials (`railigent.openai_api_key`, `railigent.anthropic_api_key`, `railigent.gemini_api_key`).

## Secure Tool Calling

Tools support both service objects (`Railigent::Tool::Base`) and allowlisted agent methods:

```ruby
class RefundPaymentTool < Railigent::Tool::Base
  tool_name :refund_payment
  description "Issue a refund for a payment"
  param :payment_id, type: :string, required: true
  param :amount, type: :number, required: true, min: 0.01

  permission :issue_refunds
  requires_approval true
  timeout 15

  def call(payment_id:, amount:)
    PaymentGateway.refund(payment_id: payment_id, amount: amount)
  end
end

response = BillingAgent.run(
  "Refund payment pay_123 for $25",
  actor: current_user,
  approval: ->(tool:, arguments:, actor:, **) { ApprovalService.approve?(actor, tool, arguments) }
)
```

## Background Execution with Active Job

```ruby
SupportAgent.run_later(
  "Summarize ticket #402",
  idempotency_key: "ticket-402-summary",
  queue: :ai_agents
)
```

`Railigent::Jobs::AgentRunJob` uses Active Job's `retry_on` for transient network/rate-limit errors, skips duplicate runs when `idempotency_key` has already completed, and recovers cleanly if a previous run was interrupted.

## Multi-Agent Workflows

```ruby
class SupportWorkflow < Railigent::Workflow::Base
  step :triage, agent: TriageAgent
  handoff from: :triage, to: :billing, when: ->(res, _ctx) { res.content.include?("BILLING") }

  step :technical, agent: TechnicalAgent, unless: ->(ctx) { ctx.handed_off_to?(:billing) }
  step :billing, agent: BillingAgent, if: ->(ctx) { ctx.handed_off_to?(:billing) }
  step :summary, agent: SummaryAgent, on_error: :continue
end

result = SupportWorkflow.run("I was charged twice on invoice #9")
puts result.output
puts result.trace.to_h
```

## Streaming

```ruby
SupportAgent.stream("Explain Active Record callbacks") do |chunk|
  print chunk.delta if chunk.text?
end
```

See [docs/streaming_and_rails.md](docs/streaming_and_rails.md) for complete Rails `ActionController::Live` (SSE), Action Cable, and Turbo Streams examples.

## Testing Offline with the Mock Provider

All tests run without paid AI services using `Railigent::Providers::Mock`:

```ruby
class SupportAgentTest < ActiveSupport::TestCase
  setup do
    Railigent::Providers::Mock.reset!
  end

  test "answers customer questions" do
    Railigent::Providers::Mock.enqueue("Your invoice #42 is paid.")

    response = SupportAgent.run("Where is my invoice?", provider: :mock)

    assert response.success?
    assert_equal "Your invoice #42 is paid.", response.content
  end
end
```

## Security Notice

Railigent enforces strict tool allowlists, JSON Schema validation, explicit authorization hooks, fail-closed human approvals, execution budgets, and API key/prompt redaction. **However, prompt injection cannot be completely prevented at the model layer.** Always treat model outputs and tool arguments as untrusted input, apply least-privilege permissions, and require human approval for destructive or financial actions. Read [SECURITY.md](SECURITY.md) and [docs/security.md](docs/security.md) before deploying to production.

## Documentation

- [Architecture Guide](docs/architecture.md)
- [Provider Integration Guide](docs/providers.md)
- [Streaming Guide (Controllers, Action Cable, Turbo Streams)](docs/streaming_and_rails.md)
- [Security Guide](docs/security.md)
- [Contributing](CONTRIBUTING.md)
- [Security Policy](SECURITY.md)
- [Changelog](CHANGELOG.md)

## License

Railigent is released under the [MIT License](LICENSE).
