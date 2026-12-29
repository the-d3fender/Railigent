# frozen_string_literal: true

require "json"

module Railigent
  module Streaming
    # Formats Railigent::Execution::StreamChunk objects as Server-Sent Events (SSE)
    # for use with Rails ActionController::Live.
    class SSEFormatter
      def initialize(io)
        @io = io
      end

      def write_chunk(chunk)
        event_name = chunk.type.to_s
        data = JSON.generate(chunk.to_h)
        @io.write("event: #{event_name}\ndata: #{data}\n\n")
      end

      def write_error(error)
        safe_message = Instrumentation::Sanitizer.sanitize_string(error.message)
        data = JSON.generate({ type: "error", error: error.class.name, message: safe_message })
        @io.write("event: error\ndata: #{data}\n\n")
      end

      # Returns a Proc suitable for passing as &block to Agent.stream.
      def to_proc
        method(:write_chunk).to_proc
      end
    end
  end
end
