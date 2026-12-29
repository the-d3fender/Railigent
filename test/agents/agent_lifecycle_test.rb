# frozen_string_literal: true

require "test_helper"

class AgentLifecycleTest < Minitest::Test
  class BasicSupportAgent < Railigent::Agent
    provider :mock
    model "llama3.2"
    instructions "You are a helpful support agent."
  end

  class DynamicAgent < Railigent::Agent
    provider :mock
    model "llama3.2"
    instructions { "You assist #{context[:customer]}." }

    before_run :record_start
    after_run :record_finish
    on_error :record_error

    def events
      @events ||= []
    end

    private

    def record_start(input:, **)
      events << [:before_run, input]
    end

    def record_finish(response:, **)
      events << [:after_run, response.status]
    end

    def record_error(error:, **)
      events << [:on_error, error.class.name]
    end
  end

  def test_simple_agent_run_returns_structured_response
    Railigent::Providers::Mock.enqueue(
      content: "Your invoice #1042 is ready.",
      usage: { input_tokens: 25, output_tokens: 10 }
    )

    response = BasicSupportAgent.run("Help me find my invoice")

    assert response.success?
    refute response.failed?
    assert_equal "Your invoice #1042 is ready.", response.content
    assert_equal "Your invoice #1042 is ready.", response.to_s
    assert_equal 1, response.iterations
    assert_equal :mock, response.provider
    assert_equal "llama3.2", response.model
    assert_equal 35, response.usage.total_tokens
    assert_equal 2, response.messages.size
    assert_equal "You are a helpful support agent.", Railigent::Providers::Mock.requests.first[:system]
  end

  def test_conversation_context_multi_turn
    Railigent::Providers::Mock.enqueue("Hello Alice!", "Your balance is $50.")
    conversation = Railigent::Conversation::Context.new

    r1 = BasicSupportAgent.run("Hi, I'm Alice", conversation: conversation)
    r2 = BasicSupportAgent.run("What is my balance?", conversation: conversation)

    assert_equal r1.conversation_id, r2.conversation_id
    assert_equal 4, conversation.size
    assert_equal "Your balance is $50.", r2.content
    assert_equal 3, Railigent::Providers::Mock.requests.last[:messages].size
  end

  def test_dynamic_instructions_and_lifecycle_callbacks
    Railigent::Providers::Mock.enqueue("Welcome!")
    agent = DynamicAgent.new(context: { customer: "Acme Corp" })
    response = agent.run("Hello")

    assert response.success?
    assert_equal "You assist Acme Corp.", Railigent::Providers::Mock.requests.first[:system]
    assert_equal [[:before_run, "Hello"], [:after_run, :completed]], agent.events
  end

  def test_cancellation_token_aborts_run
    token = Railigent::Execution::CancellationToken.new
    token.cancel!(reason: "User aborted")

    error = assert_raises(Railigent::CancelledError) do
      BasicSupportAgent.run("Do work", cancellation: token)
    end
    assert_equal "User aborted", error.message

    safe = BasicSupportAgent.run("Do work", cancellation: token, raise_on_error: false)
    assert safe.cancelled?
    refute safe.success?
    assert_instance_of Railigent::CancelledError, safe.error
  end

  def test_budget_limits_token_and_cost
    Railigent.configure do |c|
      c.cost_per_million_tokens["llama3.2"] = { input: 100.0, output: 100.0 }
    end

    limited_agent = Class.new(Railigent::Agent) do
      provider :mock
      model "llama3.2"
      max_tokens 20
    end

    Railigent::Providers::Mock.enqueue(content: "Too big", usage: { input_tokens: 15, output_tokens: 15 })
    assert_raises(Railigent::BudgetExceededError) do
      limited_agent.run("Hello")
    end
  end

  def test_agent_streaming
    Railigent::Providers::Mock.enqueue(content: "Streamed answer", chunks: ["Streamed ", "answer"])
    received = []

    response = BasicSupportAgent.stream("Tell me") { |chunk| received << chunk }

    assert_equal "Streamed answer", response.content
    assert_equal ["Streamed ", "answer"], received.select(&:text?).map(&:delta)
  end

  def test_error_callback_invoked_on_failure
    Railigent::Providers::Mock.enqueue(Railigent::NetworkError.new("Connection dropped", provider: :mock))
    agent = DynamicAgent.new

    assert_raises(Railigent::NetworkError) { agent.run("Hello") }
    assert_equal [[:before_run, "Hello"], [:on_error, "Railigent::NetworkError"]], agent.events
  end
end
