# frozen_string_literal: true

require "test_helper"
require "logger"
require "stringio"

class StreamingAndObservabilityTest < Minitest::Test
  class EchoTool < Railigent::Tool::Base
    tool_name :echo
    description "Echo a message"
    param :text, type: :string, required: true

    def call(text:)
      text
    end
  end

  class ObservedAgent < Railigent::Agent
    provider :mock
    model "llama3.2"
    instructions "You are observed."
    tool EchoTool
  end

  def teardown
    Railigent::Instrumentation::LogSubscriber.detach!
    super
  end

  def test_sse_formatter_writes_valid_server_sent_events
    io = StringIO.new
    formatter = Railigent::Streaming::SSEFormatter.new(io)

    Railigent::Providers::Mock.enqueue(content: "Hello world", chunks: ["Hello ", "world"])
    ObservedAgent.stream("Say hi", &formatter)

    output = io.string
    assert_includes output, "event: text\n"
    assert_includes output, '"delta":"Hello "'
    assert_includes output, '"delta":"world"'
    assert_includes output, "event: done\n"
  end

  def test_cable_broadcaster_emits_provider_neutral_chunks
    broadcasts = []
    fake_server = Object.new
    fake_server.define_singleton_method(:broadcast) { |stream, data| broadcasts << [stream, data] }

    broadcaster = Railigent::Streaming::CableBroadcaster.new(stream_name: "chat_42", server: fake_server)
    Railigent::Providers::Mock.enqueue(content: "Hi!", chunks: ["Hi", "!"])

    ObservedAgent.stream("Greet", &broadcaster)

    assert_equal 3, broadcasts.size
    assert_equal "chat_42", broadcasts.first[0]
    assert_equal :text, broadcasts.first[1][:type]
    assert_equal "Hi", broadcasts.first[1][:delta]
    assert_equal :done, broadcasts.last[1][:type]
  end

  def test_turbo_broadcaster_escapes_html_by_default
    appended = []
    fake_channel = Object.new
    fake_channel.define_singleton_method(:broadcast_append_to) do |streamable, target:, html:|
      appended << { streamable: streamable, target: target, html: html }
    end

    broadcaster = Railigent::Streaming::TurboBroadcaster.new(
      streamable: "conversation_1",
      target: "messages",
      channel: fake_channel
    )

    Railigent::Providers::Mock.enqueue(content: "<script>alert(1)</script>", chunks: ["<script>alert(1)</script>"])
    ObservedAgent.stream("Test XSS", &broadcaster)

    assert_equal 1, appended.size
    refute_includes appended.first[:html], "<script>"
    assert_includes appended.first[:html], "&lt;script&gt;alert(1)&lt;/script&gt;"
  end

  def test_notifications_track_agent_provider_tool_usage_and_cost_without_leaking_prompts
    Railigent.configure do |c|
      c.log_prompts = false
      c.cost_per_million_tokens["llama3.2"] = { input: 2.0, output: 4.0 }
    end

    events = []
    sub = Railigent::Instrumentation.subscribe do |name, _start, _finish, _id, payload|
      events << [name, payload]
    end

    log_io = StringIO.new
    Railigent::Instrumentation::LogSubscriber.attach!(logger: Logger.new(log_io))

    Railigent::Providers::Mock.enqueue(
      {
        content: "",
        tool_calls: [{ id: "tc_1", name: "echo", arguments: { "text" => "TOP_SECRET_PROMPT_DATA" } }],
        usage: { input_tokens: 500_000, output_tokens: 250_000 }
      },
      { content: "Done", usage: { input_tokens: 500_000, output_tokens: 250_000 } }
    )

    ObservedAgent.run("PRIVATE_USER_PROMPT_123")

    event_names = events.map(&:first)
    assert_includes event_names, "railigent.agent.run"
    assert_includes event_names, "railigent.provider.request"
    assert_includes event_names, "railigent.tool.execute"
    assert_includes event_names, "railigent.tool.audit"

    agent_event = events.find { |n, _| n == "railigent.agent.run" }.last
    assert_equal :completed, agent_event[:status]
    assert_equal 1_500_000, agent_event[:usage][:total_tokens]
    assert_in_delta 4.0, agent_event[:usage][:estimated_cost], 0.0001
    refute agent_event.key?(:input)

    provider_event = events.find { |n, _| n == "railigent.provider.request" }.last
    assert provider_event[:latency] >= 0.0
    refute provider_event.key?(:messages)
    refute provider_event.key?(:system)

    # Logs must never contain the private user prompt or tool arguments
    refute_includes log_io.string, "PRIVATE_USER_PROMPT_123"
    refute_includes log_io.string, "TOP_SECRET_PROMPT_DATA"
    assert_includes log_io.string, "event=railigent.agent.run"
  ensure
    Railigent::Instrumentation.unsubscribe(sub) if sub
  end
end
