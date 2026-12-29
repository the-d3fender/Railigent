# frozen_string_literal: true

require "test_helper"

class ProvidersTest < Minitest::Test
  def test_ollama_chat_and_tool_calls
    server = FakeHTTPServer.new do |req, _n|
      assert_equal "/api/chat", req[:path]
      assert_equal "llama3.2", req[:body]["model"]
      assert_equal false, req[:body]["stream"]
      assert_equal "system", req[:body]["messages"].first["role"]
      assert_equal "search_documents", req[:body]["tools"].first.dig("function", "name")

      [200, { "Content-Type" => "application/json" }, JSON.generate({
        model: "llama3.2",
        message: {
          role: "assistant",
          content: "",
          tool_calls: [
            { function: { name: "search_documents", arguments: { query: "invoice" } } }
          ]
        },
        done: true,
        done_reason: "stop",
        prompt_eval_count: 42,
        eval_count: 18
      })]
    end

    provider = Railigent::Providers.resolve(:ollama, config: { base_url: server.base_url })
    response = provider.chat(
      model: "llama3.2",
      system: "You are helpful.",
      messages: [{ role: :user, content: "Find my invoice" }],
      tools: [{ name: "search_documents", description: "Search docs", parameters: { type: "object", properties: { query: { type: "string" } } } }]
    )

    assert_equal :ollama, response.provider
    assert_equal "llama3.2", response.model
    assert response.tool_calls?
    assert_equal "search_documents", response.tool_calls.first[:name]
    assert_equal({ "query" => "invoice" }, response.tool_calls.first[:arguments])
    assert_equal 42, response.usage.input_tokens
    assert_equal 18, response.usage.output_tokens
    assert_equal 60, response.usage.total_tokens
  ensure
    server&.shutdown
  end

  def test_ollama_streaming_ndjson
    ndjson = [
      JSON.generate({ model: "llama3.2", message: { role: "assistant", content: "Hello " }, done: false }),
      JSON.generate({ model: "llama3.2", message: { role: "assistant", content: "Rails!" }, done: false }),
      JSON.generate({ model: "llama3.2", message: { role: "assistant", content: "" }, done: true, prompt_eval_count: 10, eval_count: 4 })
    ].join("\n") + "\n"

    server = FakeHTTPServer.new do |req, _n|
      assert_equal true, req[:body]["stream"]
      [200, { "Content-Type" => "application/x-ndjson" }, ndjson]
    end

    chunks = []
    provider = Railigent::Providers.resolve(:ollama, config: { base_url: server.base_url })
    response = provider.chat(
      model: "llama3.2",
      messages: [{ role: :user, content: "Hi" }],
      stream: true
    ) { |chunk| chunks << chunk }

    assert_equal "Hello Rails!", response.content
    assert_equal ["Hello ", "Rails!"], chunks.select(&:text?).map(&:delta)
    assert chunks.any?(&:done?)
    assert_equal 14, response.usage.total_tokens
  ensure
    server&.shutdown
  end

  def test_openai_chat_and_streaming
    sse = [
      "data: #{JSON.generate({ model: "gpt-4o-mini", choices: [{ delta: { content: "Hi " }, finish_reason: nil }] })}",
      "data: #{JSON.generate({ model: "gpt-4o-mini", choices: [{ delta: { content: "there" }, finish_reason: "stop" }] })}",
      "data: #{JSON.generate({ model: "gpt-4o-mini", choices: [], usage: { prompt_tokens: 12, completion_tokens: 3, total_tokens: 15 } })}",
      "data: [DONE]"
    ].join("\n\n") + "\n\n"

    server = FakeHTTPServer.new do |req, _n|
      assert_equal "/v1/chat/completions", req[:path]
      assert_equal "Bearer test-openai-key", req[:headers]["authorization"]
      [200, { "Content-Type" => "text/event-stream" }, sse]
    end

    chunks = []
    provider = Railigent::Providers.resolve(:openai, config: { base_url: server.base_url, api_key: "test-openai-key" })
    response = provider.chat(
      model: "gpt-4o-mini",
      messages: [{ role: :user, content: "Hello" }],
      stream: true
    ) { |c| chunks << c }

    assert_equal "Hi there", response.content
    assert_equal 15, response.usage.total_tokens
    assert_equal ["Hi ", "there"], chunks.select(&:text?).map(&:delta)
  ensure
    server&.shutdown
  end

  def test_anthropic_chat_and_tool_use
    server = FakeHTTPServer.new do |req, _n|
      assert_equal "/v1/messages", req[:path]
      assert_equal "test-anthropic-key", req[:headers]["x-api-key"]
      assert_equal "2023-06-01", req[:headers]["anthropic-version"]
      assert_equal "Be concise", req[:body]["system"]

      [200, { "Content-Type" => "application/json" }, JSON.generate({
        model: "claude-sonnet-4-5",
        stop_reason: "tool_use",
        content: [
          { type: "text", text: "Let me look that up." },
          { type: "tool_use", id: "toolu_123", name: "lookup", input: { id: 99 } }
        ],
        usage: { input_tokens: 20, output_tokens: 15 }
      })]
    end

    provider = Railigent::Providers.resolve(:anthropic, config: { base_url: server.base_url, api_key: "test-anthropic-key" })
    response = provider.chat(
      model: "claude-sonnet-4-5",
      system: "Be concise",
      messages: [{ role: :user, content: "Lookup 99" }]
    )

    assert_equal "Let me look that up.", response.content
    assert_equal 1, response.tool_calls.size
    assert_equal "toolu_123", response.tool_calls.first[:id]
    assert_equal({ "id" => 99 }, response.tool_calls.first[:arguments])
    assert_equal 35, response.usage.total_tokens
  ensure
    server&.shutdown
  end

  def test_gemini_uses_header_not_query_param_and_parses_response
    server = FakeHTTPServer.new do |req, _n|
      assert_equal "/v1beta/models/gemini-2.5-flash:generateContent", req[:path]
      refute_includes req[:path], "test-gemini-key"
      assert_equal "test-gemini-key", req[:headers]["x-goog-api-key"]

      [200, { "Content-Type" => "application/json" }, JSON.generate({
        candidates: [
          {
            finishReason: "STOP",
            content: {
              role: "model",
              parts: [{ text: "Invoice #42 is paid." }]
            }
          }
        ],
        usageMetadata: { promptTokenCount: 11, candidatesTokenCount: 7, totalTokenCount: 18 }
      })]
    end

    provider = Railigent::Providers.resolve(:gemini, config: { base_url: server.base_url, api_key: "test-gemini-key" })
    response = provider.chat(
      model: "gemini-2.5-flash",
      messages: [{ role: :user, content: "Status?" }]
    )

    assert_equal "Invoice #42 is paid.", response.content
    assert_equal 18, response.usage.total_tokens
  ensure
    server&.shutdown
  end

  def test_http_client_retries_on_503_and_succeeds
    attempts = 0
    server = FakeHTTPServer.new do |_req, _n|
      attempts += 1
      if attempts == 1
        [503, { "Content-Type" => "application/json" }, JSON.generate({ error: "temporary overload" })]
      else
        [200, { "Content-Type" => "application/json" }, JSON.generate({
          model: "llama3.2",
          message: { role: "assistant", content: "Recovered!" },
          done: true
        })]
      end
    end

    provider = Railigent::Providers.resolve(
      :ollama,
      config: { base_url: server.base_url, max_retries: 2, retry_base_delay: 0.01 }
    )
    response = provider.chat(model: "llama3.2", messages: [{ role: :user, content: "Hi" }])

    assert_equal 2, attempts
    assert_equal "Recovered!", response.content
  ensure
    server&.shutdown
  end

  def test_authentication_error_never_leaks_api_key
    server = FakeHTTPServer.new do |_req, _n|
      [401, { "Content-Type" => "application/json" }, JSON.generate({ error: { message: "Invalid key sk-secret1234567890abcd" } })]
    end

    provider = Railigent::Providers.resolve(:openai, config: { base_url: server.base_url, api_key: "sk-secret1234567890abcd" })
    error = assert_raises(Railigent::AuthenticationError) do
      provider.chat(model: "gpt-4o-mini", messages: [{ role: :user, content: "Hi" }])
    end

    refute_includes error.message, "sk-secret1234567890abcd"
    assert_includes error.message, "[FILTERED]"
  ensure
    server&.shutdown
  end

  def test_custom_provider_registration
    custom_class = Class.new(Railigent::Providers::Base) do
      def provider_name
        :custom_echo
      end

      def chat(messages:, model:, **)
        Railigent::Providers::Response.new(
          content: "ECHO: #{messages.last[:content]}",
          model: model,
          provider: :custom_echo
        )
      end
    end

    Railigent::Providers.register(:custom_echo, custom_class)
    provider = Railigent::Providers.resolve(:custom_echo)
    res = provider.chat(model: "v1", messages: [{ role: :user, content: "ping" }])

    assert_equal "ECHO: ping", res.content
    assert_equal :custom_echo, res.provider
  end

  def test_mock_provider_offline
    Railigent::Providers::Mock.enqueue(content: "Offline reply", usage: { input_tokens: 5, output_tokens: 7 })
    provider = Railigent::Providers.resolve(:mock)
    chunks = []
    res = provider.chat(model: "test-model", messages: [{ role: :user, content: "hi" }], stream: true) { |c| chunks << c }

    assert_equal "Offline reply", res.content
    assert_equal 12, res.usage.total_tokens
    assert_equal 1, Railigent::Providers::Mock.requests.size
    assert_equal "Offline reply", chunks.select(&:text?).map(&:delta).join
  end
end
