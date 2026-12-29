# frozen_string_literal: true

require "test_helper"

class WorkflowTest < Minitest::Test
  class TriageAgent < Railigent::Agent
    provider :mock
    model "llama3.2"
    instructions "Classify incoming requests."
  end

  class BillingAgent < Railigent::Agent
    provider :mock
    model "llama3.2"
    instructions "Resolve billing issues."
  end

  class TechnicalAgent < Railigent::Agent
    provider :mock
    model "llama3.2"
    instructions "Resolve technical issues."
  end

  class FallbackAgent < Railigent::Agent
    provider :mock
    model "llama3.2"
    instructions "Provide safe fallback response."
  end

  class SummaryAgent < Railigent::Agent
    provider :mock
    model "llama3.2"
    instructions "Summarize the final answer."
  end

  class SupportWorkflow < Railigent::Workflow::Base
    step :triage, agent: TriageAgent
    handoff from: :triage, to: :billing, when: ->(res, _ctx) { res.content.include?("BILLING") }

    step :technical, agent: TechnicalAgent, unless: ->(ctx) { ctx.handed_off_to?(:billing) }
    step :billing, agent: BillingAgent, if: ->(ctx) { ctx.handed_off_to?(:billing) }
    step :summary, agent: SummaryAgent
  end

  class ResilientWorkflow < Railigent::Workflow::Base
    step :primary, agent: TechnicalAgent, on_error: :fallback, fallback: FallbackAgent
    step :optional_enrichment, agent: SummaryAgent, on_error: :continue
  end

  class ParallelResearchWorkflow < Railigent::Workflow::Base
    parallel :gather, branches: {
      billing: BillingAgent,
      technical: TechnicalAgent
    }
    step :combine do |ctx, results|
      "Combined: #{results[:billing].content} | #{results[:technical].content}"
    end
  end

  def test_sequential_workflow_with_handoff_and_tracing
    Railigent::Providers::Mock.enqueue(
      { content: "Category: BILLING", usage: { input_tokens: 10, output_tokens: 5 } },
      { content: "Refund eligible for invoice #9.", usage: { input_tokens: 12, output_tokens: 8 } },
      { content: "Summary: Refund approved for #9.", usage: { input_tokens: 15, output_tokens: 7 } }
    )

    result = SupportWorkflow.run("Double charge on invoice #9")

    assert result.success?
    assert_equal "Summary: Refund approved for #9.", result.output
    assert_equal 57, result.usage.total_tokens
    assert_equal 1, result.trace.handoffs.size
    assert_equal :billing, result.trace.handoffs.first.to

    step_statuses = result.trace.spans.map { |s| [s.step_name, s.status] }
    assert_equal [[:triage, :handed_off], [:billing, :completed], [:summary, :completed]], step_statuses
    refute result.context.step_completed?(:technical)
  end

  def test_conditional_execution_without_handoff
    Railigent::Providers::Mock.enqueue(
      "Category: TECHNICAL",
      "Restart the worker process.",
      "Summary: Restart worker."
    )

    result = SupportWorkflow.run("Worker stuck")

    assert result.success?
    assert result.context.step_completed?(:technical)
    refute result.context.step_completed?(:billing)
    assert_equal :skipped, result.trace.spans.find { |s| s.step_name == :billing }.status
  end

  def test_failure_handling_with_fallback_and_continue
    Railigent::Providers::Mock.enqueue(
      Railigent::NetworkError.new("Primary down", provider: :mock),
      "Fallback resolution succeeded",
      Railigent::NetworkError.new("Optional step failed", provider: :mock)
    )

    result = ResilientWorkflow.run("Need help")

    assert result.success?
    assert_equal "Fallback resolution succeeded", result.output
    assert_equal :fallback, result.trace.spans[0].status
    assert_equal :failed, result.trace.spans[1].status
  end

  def test_parallel_workflow_extension
    Railigent::Providers::Mock.handler = lambda do |req|
      if req[:system].include?("billing")
        { content: "Billing OK", usage: { input_tokens: 5, output_tokens: 5 } }
      else
        { content: "Tech OK", usage: { input_tokens: 6, output_tokens: 4 } }
      end
    end

    result = ParallelResearchWorkflow.run("Check account health")

    assert result.success?
    assert_equal "Combined: Billing OK | Tech OK", result.output
    assert_equal 20, result.usage.total_tokens
  end
end
