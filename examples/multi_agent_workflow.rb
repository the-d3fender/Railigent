# frozen_string_literal: true

# Runnable example: Multi-agent workflow with handoffs and tracing.
# Run offline:
#   bundle exec ruby examples/multi_agent_workflow.rb

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
require "railigent"

class TriageAgent < Railigent::Agent
  provider :mock
  model "llama3.2"
  instructions "Classify incoming support inquiries."
end

class BillingAgent < Railigent::Agent
  provider :mock
  model "llama3.2"
  instructions "Handle billing and refund inquiries."
end

class SummaryAgent < Railigent::Agent
  provider :mock
  model "llama3.2"
  instructions "Produce a clear final response for the customer."
end

class CustomerSupportWorkflow < Railigent::Workflow::Base
  step :triage, agent: TriageAgent
  handoff from: :triage, to: :billing, when: ->(res, _ctx) { res.content.include?("BILLING") }
  step :billing, agent: BillingAgent
  step :summary, agent: SummaryAgent
end

Railigent::Providers::Mock.enqueue(
  "Route: BILLING",
  "Duplicate charge confirmed; refund initiated for $49.00.",
  "We confirmed a duplicate charge of $49.00 and initiated your refund."
)

result = CustomerSupportWorkflow.run("I was billed twice for my monthly subscription.")

puts "Workflow status: #{result.status}"
puts "Final output: #{result.output}"
puts "Trace spans: #{result.trace.spans.map { |s| "#{s.step_name}(#{s.status})" }.join(' -> ')}"
puts "Handoffs: #{result.trace.handoffs.map(&:to_h)}"
