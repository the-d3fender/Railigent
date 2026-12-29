# frozen_string_literal: true

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
require "railigent"

# Run with local Ollama by setting USE_OLLAMA=1, or offline with :mock by default.
provider = ENV["USE_OLLAMA"] == "1" ? :ollama : :mock

Railigent.configure do |config|
  config.default_provider = provider
  config.default_model = "llama3.2"
  config.max_iterations = 5
end

if provider == :mock
  Railigent::Providers::Mock.enqueue("Rails conventions make building AI agents clean and predictable.")
end

class GreetingAgent < Railigent::Agent
  model "llama3.2"
  instructions "You are a concise, helpful Ruby on Rails assistant."
end

response = GreetingAgent.run("Why use Railigent on Rails?")
puts "Status: #{response.status}"
puts "Provider: #{response.provider} (#{response.model})"
puts "Response: #{response.content}"
puts "Usage: #{response.usage.to_h}"
