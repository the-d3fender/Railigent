# frozen_string_literal: true

require "json"
require "securerandom"

module Railigent
  module Providers
    # OpenAI Chat Completions API adapter (/v1/chat/completions).
    # Also compatible with OpenAI-compatible inference gateways via base_url.
    class OpenAI < Base
      DEFAULT_BASE_URL = "https://api.openai.com"

      def provider_name
        :openai
      end

      def chat(messages:, model:, tools: [], system: nil, temperature: nil, max_tokens: nil, stream: false, &block)
        api_key = resolve_api_key(
          env_key: "OPENAI_API_KEY",
          credential_paths: [%i[railigent openai_api_key], %i[openai api_key]]
        )

        headers = { "Authorization" => "Bearer #{api_key}" }
        headers["OpenAI-Organization"] = config[:organization] if config[:organization]

        streaming = stream && block_given?
        payload = build_payload(
          messages: messages,
          model: model,
          tools: tools,
          system: system,
          temperature: temperature,
          max_tokens: max_tokens,
          stream: streaming
        )

        if streaming
          stream_chat(payload, headers, model, &block)
        else
          raw = http_client.post_json(path: "/v1/chat/completions", body: payload, headers: headers)
          parse_response(raw, model)
        end
      end

      private

      def base_url
        config[:base_url] || DEFAULT_BASE_URL
      end

      def build_payload(messages:, model:, tools:, system:, temperature:, max_tokens:, stream:)
        formatted = []
        formatted << { role: "system", content: system } if system && !system.empty?
        messages.each { |m| formatted << format_message(m) }

        payload = {
          model: model,
          messages: formatted
        }

        unless tools.empty?
          payload[:tools] = tools.map do |tool|
            {
              type: "function",
              function: {
                name: tool[:name].to_s,
                description: tool[:description].to_s,
                parameters: tool[:parameters]
              }
            }
          end
        end

        payload[:temperature] = temperature unless temperature.nil?
        payload[:max_tokens] = max_tokens unless max_tokens.nil?
        if stream
          payload[:stream] = true
          payload[:stream_options] = { include_usage: true }
        end

        payload
      end

      def format_message(msg)
        role = msg[:role].to_s
        case role
        when "assistant"
          entry = { role: "assistant", content: msg[:content] }
          if msg[:tool_calls] && !msg[:tool_calls].empty?
            entry[:tool_calls] = msg[:tool_calls].map do |tc|
              {
                id: tc[:id].to_s,
                type: "function",
                function: {
                  name: tc[:name].to_s,
                  arguments: tc[:arguments].is_a?(String) ? tc[:arguments] : JSON.generate(tc[:arguments] || {})
                }
              }
            end
          end
          entry
        when "tool"
          {
            role: "tool",
            tool_call_id: msg[:tool_call_id].to_s,
            content: msg[:content].to_s
          }
        else
          { role: role, content: msg[:content].to_s }
        end
      end

      def stream_chat(payload, headers, model, &block)
        full_content = +""
        tool_call_buffers = {}
        usage = Execution::Usage.new
        finish_reason = nil
        resolved_model = model

        http_client.post_stream(path: "/v1/chat/completions", body: payload, headers: headers) do |line|
          next unless line.start_with?("data:")

          data = line.delete_prefix("data:").strip
          next if data.empty? || data == "[DONE]"

          event = JSON.parse(data)
          resolved_model = event["model"] if event["model"]

          if event["usage"]
            usage = build_usage(
              model: resolved_model,
              input_tokens: event.dig("usage", "prompt_tokens").to_i,
              output_tokens: event.dig("usage", "completion_tokens").to_i,
              total_tokens: event.dig("usage", "total_tokens")
            )
          end

          choice = event["choices"]&.first
          next unless choice

          finish_reason = choice["finish_reason"] if choice["finish_reason"]
          delta = choice["delta"] || {}

          if delta["content"] && !delta["content"].empty?
            full_content << delta["content"]
            block.call(Execution::StreamChunk.new(type: :text, delta: delta["content"], raw: event))
          end

          if delta["tool_calls"].is_a?(Array)
            delta["tool_calls"].each do |tc_delta|
              idx = tc_delta["index"].to_i
              buf = (tool_call_buffers[idx] ||= { id: nil, name: +"", arguments: +"" })
              buf[:id] = tc_delta["id"] if tc_delta["id"]
              buf[:name] << tc_delta.dig("function", "name").to_s
              buf[:arguments] << tc_delta.dig("function", "arguments").to_s
            end
          end
        end

        tool_calls = tool_call_buffers.keys.sort.map do |idx|
          buf = tool_call_buffers[idx]
          tc = {
            id: buf[:id] || "call_#{SecureRandom.hex(8)}",
            name: buf[:name],
            arguments: parse_tool_arguments(buf[:arguments])
          }
          block.call(Execution::StreamChunk.new(type: :tool_call, tool_call: tc))
          tc
        end

        block.call(Execution::StreamChunk.new(type: :done, usage: usage))

        Response.new(
          content: full_content,
          tool_calls: tool_calls,
          usage: usage,
          model: resolved_model,
          provider: :openai,
          finish_reason: finish_reason
        )
      rescue JSON::ParserError => e
        raise InvalidResponseError.new("Invalid SSE JSON from OpenAI: #{e.message}", provider: :openai)
      end

      def parse_response(raw, model)
        choice = raw["choices"]&.first || {}
        message = choice["message"] || {}
        resolved_model = raw["model"] || model

        tool_calls = Array(message["tool_calls"]).map do |tc|
          {
            id: tc["id"] || "call_#{SecureRandom.hex(8)}",
            name: tc.dig("function", "name").to_s,
            arguments: parse_tool_arguments(tc.dig("function", "arguments"))
          }
        end

        raw_usage = raw["usage"] || {}
        usage = build_usage(
          model: resolved_model,
          input_tokens: raw_usage["prompt_tokens"].to_i,
          output_tokens: raw_usage["completion_tokens"].to_i,
          total_tokens: raw_usage["total_tokens"]
        )

        Response.new(
          content: message["content"].to_s,
          tool_calls: tool_calls,
          usage: usage,
          model: resolved_model,
          provider: :openai,
          finish_reason: choice["finish_reason"],
          raw: raw
        )
      end
    end
  end
end
