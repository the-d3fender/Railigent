# frozen_string_literal: true

# Runnable example: SupportAgent with secure tool calling.
# Run offline with Mock provider:
#   bundle exec ruby examples/support_agent.rb
#
# Run against local Ollama (with `ollama serve` & `ollama pull llama3.2`):
#   PROVIDER=ollama bundle exec ruby examples/support_agent.rb

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
require "railigent"

class SearchInvoicesTool < Railigent::Tool::Base
  tool_name :search_invoices
  description "Search customer invoices by keyword"

  param :query, type: :string, required: true, description: "Invoice number or keyword"
  timeout 5

  INVOICES = [
    { id: "INV-1042", customer: "Acme Corp", amount: "$299.00", status: "paid" },
    { id: "INV-1043", customer: "Globex", amount: "$149.00", status: "open" }
  ].freeze

  def call(query:)
    INVOICES.select { |inv| inv.values.any? { |v| v.downcase.include?(query.downcase) } }
  end
end

class SupportAgent < Railigent::Agent
  model ENV.fetch("MODEL", "llama3.2")
  instructions "You are a helpful support agent. Use search_invoices to verify invoice details."
  tool SearchInvoicesTool
end

provider = ENV.fetch("PROVIDER", "mock").to_sym

if provider == :mock
  Railigent::Providers::Mock.enqueue(
    {
      content: "",
      tool_calls: [{ id: "tc_1", name: "search_invoices", arguments: { "query" => "1042" } }],
      usage: { input_tokens: 40, output_tokens: 15 }
    },
    {
      content: "Invoice INV-1042 for Acme Corp ($299.00) is marked as paid.",
      usage: { input_tokens: 85, output_tokens: 20 }
    }
  )
end

response = SupportAgent.run("Can you check invoice 1042?", provider: provider)

puts "Status: #{response.status}"
puts "Answer: #{response.content}"
puts "Iterations: #{response.iterations}"
puts "Tools called: #{response.tool_results.map(&:name).join(', ')}"
puts "Usage: #{response.usage.to_h}"
