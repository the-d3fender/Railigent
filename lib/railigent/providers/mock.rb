# frozen_string_literal: true

require "securerandom"

module Railigent
  module Providers
    # Deterministic offline mock provider for automated testing without paid AI services.
    #
    #   Railigent::Providers::Mock.reset!
    #   Railigent::Providers::Mock.enqueue(content: "Here is your invoice #42.")
    #   Railigent.configure { |c| c.default_provider = :mock }
    class Mock < Base
      class << self
        def queue
          @queue ||= []
        end

        def requests
          @requests ||= []
        end

        def handler=(callable)
          @handler = callable
        end

        def handler
          @handler
        end

        def enqueue(*responses)
          responses.each { |r| queue << r }
        end

        def reset!
          @queue = []
          @requests = []
          @handler = nil
        end
      end

      def provider_name
        :mock
      end

      def chat(messages:, model:, tools: [], system: nil, temperature: nil, max_tokens: nil, stream: false, &block)
        request = {
          messages: messages,
          model: model,
          tools: tools,
          system: system,
          temperature: temperature,
          max_tokens: max_tokens,
          stream: stream
        }
        self.class.requests << request

        item = resolve_next_item(request)
        raise item if item.is_a?(Exception)

        response = coerce_response(item, model)

        if stream && block_given?
          emit_stream_chunks(response, item, &block)
        end

        response
      end

      private

      def resolve_next_item(request)
        if config[:handler]
          config[:handler].call(request)
        elsif config[:responses].is_a?(Array) && !config[:responses].empty?
          config[:responses].shift
        elsif !self.class.queue.empty?
          self.class.queue.shift
        elsif self.class.handler
          self.class.handler.call(request)
        else
          { content: "Mock response for: #{request[:messages].last&.dig(:content)}" }
        end
      end

      def coerce_response(item, model)
        return item if item.is_a?(Response)

        case item
        when String
          Response.new(
            content: item,
            usage: build_usage(model: model, input_tokens: 10, output_tokens: 5),
            model: model,
            provider: :mock,
            finish_reason: "stop"
          )
        when Hash
          tool_calls = Array(item[:tool_calls]).map do |tc|
            {
              id: tc[:id] || "call_#{SecureRandom.hex(4)}",
              name: tc[:name].to_s,
              arguments: tc[:arguments] || {}
            }
          end

          usage = if item[:usage].is_a?(Execution::Usage)
                    item[:usage]
                  elsif item[:usage].is_a?(Hash)
                    build_usage(
                      model: model,
                      input_tokens: item[:usage][:input_tokens].to_i,
                      output_tokens: item[:usage][:output_tokens].to_i
                    )
                  else
                    build_usage(model: model, input_tokens: 10, output_tokens: 5)
                  end

          Response.new(
            content: item[:content].to_s,
            tool_calls: tool_calls,
            usage: usage,
            model: item[:model] || model,
            provider: :mock,
            finish_reason: item[:finish_reason] || (tool_calls.empty? ? "stop" : "tool_calls"),
            raw: item
          )
        else
          raise InvalidResponseError.new("Unsupported mock response type: #{item.class}", provider: :mock)
        end
      end

      def emit_stream_chunks(response, item, &block)
        chunks = if item.is_a?(Hash) && item[:chunks].is_a?(Array)
                   item[:chunks]
                 elsif !response.content.empty?
                   response.content.scan(/\S+\s*/)
                 else
                   []
                 end

        chunks.each do |delta|
          block.call(Execution::StreamChunk.new(type: :text, delta: delta))
        end

        response.tool_calls.each do |tc|
          block.call(Execution::StreamChunk.new(type: :tool_call, tool_call: tc))
        end

        block.call(Execution::StreamChunk.new(type: :done, usage: response.usage))
      end
    end
  end
end
