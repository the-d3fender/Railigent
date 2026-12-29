# frozen_string_literal: true

require "test_helper"

class ToolExecutionTest < Minitest::Test
  class SearchDocumentsTool < Railigent::Tool::Base
    tool_name :search_documents
    description "Search customer documents"
    param :query, type: :string, required: true, min_length: 2, description: "Search query"
    param :limit, type: :integer, min: 1, max: 20, description: "Max results"
    timeout 5

    def call(query:, limit: 5)
      [{ id: 101, title: "Invoice for #{query}", limit_used: limit }]
    end
  end

  class RefundPaymentTool < Railigent::Tool::Base
    tool_name :refund_payment
    description "Refund a payment"
    param :payment_id, type: :string, required: true
    param :amount, type: :number, required: true, min: 0.01
    permission :issue_refunds
    requires_approval true

    def call(payment_id:, amount:)
      { refunded: true, payment_id: payment_id, amount: amount }
    end
  end

  class SlowTool < Railigent::Tool::Base
    tool_name :slow_op
    description "Simulates a slow operation"
    timeout 0.05

    def call
      sleep 0.3
      "done"
    end
  end

  class SupportAgent < Railigent::Agent
    provider :mock
    model "llama3.2"
    instructions "You are a support agent."
    tool SearchDocumentsTool
    tool :lookup_order, description: "Lookup order status"

    def lookup_order(order_id:)
      { order_id: order_id, status: "shipped" }
    end
  end

  class BillingAgent < Railigent::Agent
    provider :mock
    model "llama3.2"
    tool RefundPaymentTool
  end

  class SlowAgent < Railigent::Agent
    provider :mock
    model "llama3.2"
    tool SlowTool
  end

  Actor = Struct.new(:id, :permissions, keyword_init: true)

  def test_service_object_and_method_tools_execute_in_agent_loop
    Railigent::Providers::Mock.enqueue(
      {
        content: "",
        tool_calls: [
          { id: "tc_1", name: "search_documents", arguments: { "query" => "April", "limit" => 3 } },
          { id: "tc_2", name: "lookup_order", arguments: { "order_id" => "ORD-9" } }
        ]
      },
      { content: "Found Invoice for April and order ORD-9 is shipped." }
    )

    response = SupportAgent.run("Check April invoice and order ORD-9")

    assert response.success?
    assert_equal 2, response.iterations
    assert_equal 2, response.tool_results.size
    assert response.tool_results.all?(&:success?)
    assert_equal 2, response.audit_events.size
    assert_equal "Found Invoice for April and order ORD-9 is shipped.", response.content
  end

  def test_schema_validation_rejects_missing_or_extra_or_wrong_type_params
    Railigent::Providers::Mock.enqueue(
      {
        content: "",
        tool_calls: [{ id: "tc_bad", name: "search_documents", arguments: { "query" => "a", "unexpected" => true } }]
      }
    )

    err = assert_raises(Railigent::ToolValidationError) do
      SupportAgent.run("Search")
    end
    assert_equal "search_documents", err.tool_name
    assert_includes err.message, "length must be >= 2"
    assert_includes err.message, "not an allowed property"
  end

  def test_unregistered_tool_call_is_blocked
    Railigent::Providers::Mock.enqueue(
      {
        content: "",
        tool_calls: [{ id: "tc_x", name: "system", arguments: { "cmd" => "rm -rf /" } }]
      }
    )

    assert_raises(Railigent::ToolNotFoundError) do
      SupportAgent.run("Try arbitrary tool")
    end
  end

  def test_permission_and_human_approval_enforcement
    Railigent::Providers::Mock.enqueue(
      {
        content: "",
        tool_calls: [{ id: "tc_ref", name: "refund_payment", arguments: { "payment_id" => "pay_1", "amount" => 25.0 } }]
      }
    )

    # No actor -> permission denied
    assert_raises(Railigent::ToolPermissionError) do
      BillingAgent.run("Refund pay_1")
    end

    # Actor with permission, but no approval handler -> approval required
    admin = Actor.new(id: 7, permissions: [:issue_refunds])
    Railigent::Providers::Mock.enqueue(
      {
        content: "",
        tool_calls: [{ id: "tc_ref", name: "refund_payment", arguments: { "payment_id" => "pay_1", "amount" => 25.0 } }]
      }
    )
    assert_raises(Railigent::ToolApprovalRequiredError) do
      BillingAgent.run("Refund pay_1", actor: admin)
    end

    # Approval handler denies -> approval denied
    Railigent::Providers::Mock.enqueue(
      {
        content: "",
        tool_calls: [{ id: "tc_ref", name: "refund_payment", arguments: { "payment_id" => "pay_1", "amount" => 25.0 } }]
      }
    )
    assert_raises(Railigent::ToolApprovalDeniedError) do
      BillingAgent.run("Refund pay_1", actor: admin, approval: ->(**) { false })
    end

    # Approval handler approves -> succeeds and records approved: true in audit event
    Railigent::Providers::Mock.enqueue(
      {
        content: "",
        tool_calls: [{ id: "tc_ref", name: "refund_payment", arguments: { "payment_id" => "pay_1", "amount" => 25.0 } }]
      },
      { content: "Refund processed." }
    )
    response = BillingAgent.run("Refund pay_1", actor: admin, approval: ->(**) { true })
    assert response.success?
    assert_equal true, response.audit_events.first.approved
    assert_equal "Refund processed.", response.content
  end

  def test_tool_timeout_returns_structured_failure_to_model
    Railigent::Providers::Mock.enqueue(
      {
        content: "",
        tool_calls: [{ id: "tc_slow", name: "slow_op", arguments: {} }]
      },
      { content: "The operation timed out, please retry later." }
    )

    response = SlowAgent.run("Run slow op")
    assert response.success?
    assert response.tool_results.first.failure?
    assert_includes response.tool_results.first.error, "timed out"
    assert_equal :timeout, response.audit_events.first.status
  end

  def test_max_tool_calls_limit_enforced
    capped_agent = Class.new(SupportAgent) do
      max_tool_calls 1
    end

    Railigent::Providers::Mock.enqueue(
      {
        content: "",
        tool_calls: [
          { id: "tc_1", name: "lookup_order", arguments: { "order_id" => "1" } },
          { id: "tc_2", name: "lookup_order", arguments: { "order_id" => "2" } }
        ]
      }
    )

    assert_raises(Railigent::MaxToolCallsError) do
      capped_agent.run("Lookup two orders")
    end
  end

  def test_max_iterations_limit_enforced
    looping_agent = Class.new(SupportAgent) do
      max_iterations 2
    end

    3.times do |i|
      Railigent::Providers::Mock.enqueue(
        content: "",
        tool_calls: [{ id: "tc_#{i}", name: "lookup_order", arguments: { "order_id" => i.to_s } }]
      )
    end

    assert_raises(Railigent::MaxIterationsError) do
      looping_agent.run("Loop forever")
    end
  end
end
