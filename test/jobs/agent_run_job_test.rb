# frozen_string_literal: true

require "test_helper"
require "active_job"

class AgentRunJobTest < Minitest::Test
  include ActiveJob::TestHelper

  class AsyncSupportAgent < Railigent::Agent
    provider :mock
    model "llama3.2"
    instructions "You handle background support tickets."
  end

  def setup
    super
    ActiveJob::Base.queue_adapter = :test
    ActiveJob::Base.logger = Logger.new(nil)
    Railigent::Memory.reset_in_memory_store!
    Railigent.configure { |c| c.persistence = :in_memory }
    clear_enqueued_jobs
    clear_performed_jobs
  end

  def test_run_later_enqueues_and_tracks_queued_to_completed
    Railigent::Providers::Mock.enqueue("Ticket resolved asynchronously.")

    enqueued = AsyncSupportAgent.run_later(
      "Resolve ticket #42",
      idempotency_key: "ticket-42",
      metadata: { ticket_id: 42 }
    )

    assert_equal 1, enqueued_jobs.size
    store = Railigent::Memory.resolve(:in_memory)
    queued_run = store.find_run_by_idempotency_key("ticket-42")
    assert_equal :queued, queued_run[:status]

    perform_enqueued_jobs

    completed_run = store.find_run_by_idempotency_key("ticket-42")
    assert_equal :completed, completed_run[:status]
    assert_equal "Ticket resolved asynchronously.", completed_run[:output]
    assert_equal enqueued.arguments.first[:options][:run_id], completed_run[:id]
  end

  def test_idempotency_prevents_duplicate_provider_calls
    Railigent::Providers::Mock.enqueue("First execution result")

    perform_enqueued_jobs do
      AsyncSupportAgent.run_later("Process order #7", idempotency_key: "order-7")
    end
    assert_equal 1, Railigent::Providers::Mock.requests.size

    # Second execution with same idempotency_key returns cached result without calling provider again
    replayed = Railigent::Jobs::AgentRunJob.perform_now(
      agent_class_name: AsyncSupportAgent.name,
      input: "Process order #7",
      options: { idempotency_key: "order-7" }
    )

    assert replayed.success?
    assert_equal "First execution result", replayed.content
    assert_equal true, replayed.metadata[:idempotent_replay]
    assert_equal 1, Railigent::Providers::Mock.requests.size
  end

  def test_recovery_from_interrupted_run
    store = Railigent::Memory.resolve(:in_memory)
    store.create_conversation(id: "conv_interrupted", agent_name: AsyncSupportAgent.name)
    store.create_run(
      id: "run_interrupted",
      conversation_id: "conv_interrupted",
      agent_name: AsyncSupportAgent.name,
      model: "llama3.2",
      provider: "mock",
      status: :running,
      idempotency_key: "recover-me"
    )

    Railigent::Providers::Mock.enqueue("Recovered successfully")

    result = Railigent::Jobs::AgentRunJob.perform_now(
      agent_class_name: AsyncSupportAgent.name,
      input: "Resume work",
      options: { idempotency_key: "recover-me" }
    )

    assert result.success?
    assert_equal "run_interrupted", result.run_id
    assert_equal "conv_interrupted", result.conversation_id
    assert_equal "Recovered successfully", result.content

    updated = store.find_run("run_interrupted")
    assert_equal :completed, updated[:status]
    assert_equal 1, updated[:metadata]["recovery_attempts"]
  end

  def test_rejects_non_agent_classes_for_security
    assert_raises(Railigent::ConfigurationError) do
      Railigent::Jobs::AgentRunJob.new.perform(
        agent_class_name: "Kernel",
        input: "exploit"
      )
    end
  end

  def test_retry_on_transient_network_error
    Railigent::Providers::Mock.enqueue(
      Railigent::NetworkError.new("Temporary glitch", provider: :mock),
      "Succeeded on retry"
    )

    perform_enqueued_jobs do
      AsyncSupportAgent.run_later("Flaky call", idempotency_key: "flaky-1")
    end

    store = Railigent::Memory.resolve(:in_memory)
    run = store.find_run_by_idempotency_key("flaky-1")
    assert_equal :completed, run[:status]
    assert_equal "Succeeded on retry", run[:output]
    assert_equal 2, Railigent::Providers::Mock.requests.size
  end
end
