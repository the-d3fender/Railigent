# frozen_string_literal: true

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
require "railigent"

class StreamAgent < Railigent::Agent
  provider :mock
  model "llama3.2"
  instructions "Stream concise answers."
end

Railigent::Providers::Mock.enqueue(
  content: "Agentic Intelligence on Rails!",
  chunks: ["Agentic ", "Intelligence ", "on ", "Rails!"]
)

print "Streamed: "
StreamAgent.stream("Say the tagline") do |chunk|
  print chunk.delta if chunk.text?
end
puts
