# Provider Integration Guide

Railigent abstracts AI model providers behind `Railigent::Providers::Base`, allowing you to switch models or providers per agent or per environment without changing agent or tool code.

## Built-in Providers

| Provider | Symbol | API Endpoint | Auth Source | Default Model Example |
| --- | --- | --- | --- | --- |
| **Ollama (Default)** | `:ollama` | `POST /api/chat` | None required locally (`OLLAMA_HOST`, optional `OLLAMA_API_KEY`) | `llama3.2` |
| **OpenAI** | `:openai` | `POST /v1/chat/completions` | `OPENAI_API_KEY` or Rails credentials `railigent.openai_api_key` | `gpt-4o-mini` |
| **Anthropic Claude** | `:anthropic` | `POST /v1/messages` | `ANTHROPIC_API_KEY` or Rails credentials `railigent.anthropic_api_key` | `claude-sonnet-4-5` |
| **Google Gemini** | `:gemini` | `POST /v1beta/models/{model}:generateContent` | `GEMINI_API_KEY` (`x-goog-api-key` header) or Rails credentials `railigent.gemini_api_key` | `gemini-2.5-flash` |
| **Mock (Offline)** | `:mock` | In-process | None | Any |

## Local Development with Ollama

No paid subscription or API key is required:

```bash
ollama pull llama3.2
ollama serve
```

```ruby
Railigent.configure do |config|
  config.default_provider = :ollama
  config.default_model = "llama3.2"
  config.configure_provider(:ollama, base_url: ENV.fetch("OLLAMA_HOST", "http://localhost:11434"))
end
```

## Cloud Providers with Rails Credentials

Never hardcode API keys in source code. Store them in `bin/rails credentials:edit`:

```yaml
railigent:
  openai_api_key: sk-...
  anthropic_api_key: sk-ant-...
  gemini_api_key: AIza...
```

Railigent checks explicit provider config first, then environment variables, then Rails encrypted credentials.

You can override provider/model per agent or per call:

```ruby
class AnalystAgent < Railigent::Agent
  provider :anthropic
  model "claude-sonnet-4-5"
  instructions "Analyze financial summaries."
end

# Or override at call time:
AnalystAgent.run("Summarize Q4", provider: :gemini, model: "gemini-2.5-flash")
```

## Building a Custom Provider

Subclass `Railigent::Providers::Base`, implement `#chat`, and register it:

```ruby
class MyGatewayProvider < Railigent::Providers::Base
  def provider_name
    :my_gateway
  end

  def chat(messages:, model:, tools: [], system: nil, temperature: nil, max_tokens: nil, stream: false, &block)
    raw = http_client.post_json(
      path: "/v1/generate",
      body: { model: model, system: system, messages: messages }
    )

    Railigent::Providers::Response.new(
      content: raw["text"].to_s,
      model: model,
      provider: :my_gateway,
      usage: build_usage(model: model, input_tokens: raw["in_tokens"], output_tokens: raw["out_tokens"])
    )
  end
end

Railigent::Providers.register(:my_gateway, MyGatewayProvider)
Railigent.configuration.configure_provider(:my_gateway, base_url: "https://llm.internal.example")
```
