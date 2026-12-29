# frozen_string_literal: true

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
require "railigent"

Railigent.configure do |config|
  config.default_provider = :mock
  config.default_model = "llama3.2"
end

class SearchDocumentsTool < Railigent::Tool::Base
  tool_name :search_documents
  description "Search invoices and support documents"
  param :query, type: :string, required: true, min_length: 2
  timeout 5

  def call(query:)
    [{ id: "INV-2026-042", title: "Invoice matching #{query}", status: "paid" }]
  end
end

class SupportAgent < Railigent::Agent
  model "llama3.2"
  instructions "You are a helpful support agent."
  tool SearchDocumentsTool
end

Railigent::Providers::Mock.enqueue(
  {
    content: "",
    tool_calls: [{ id: "tc_1", name: "search_documents", arguments: { "query" => "invoice" } }]
  },
  { content: "I found invoice INV-2026-042, which is marked as paid." }
)

response = SupportAgent.run("Help me find my invoice")
puts "Answer: #{response.content}"
puts "Tool calls executed: #{response.tool_results.size}"
puts "Audit events: #{response.audit_events.map(&:to_h)}"
