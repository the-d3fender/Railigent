# frozen_string_literal: true

require "json"
require "securerandom"

module Railigent
  module Providers
    # Anthropic Messages API adapter (/v1/messages).
    class Anthropic < Base
      DEFAULT_BASE_URL = "https://api.anthropic.com"
      DEFAULT_API_VERSION = "2023-06-01"
      DEFAULT_MAX_TOKENS = 4096

      def provider_name
        :anthropic
      end

      def chat(messages:, model:, tools: [], system: nil, temperature: nil, max_tokens: nil, stream: false, &block)
        api_key = resolve_api_key(
          env_key: "ANTHROPIC_API_KEY",
          credential_paths: [%i[railigent anthropic_api_key], %i[anthropic api_key]]
        )

        headers = {
          "x-api-key" => api_key,
          "anthropic-version" => config[:api_version] || DEFAULT_API_VERSION
        }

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
          raw = http_client.post_json(path: "/v1/messages", body: payload, headers: headers)
          parse_response(raw, model)
        end
      end

      private

      def base_url
        config[:base_url] || DEFAULT_BASE_URL
      end

      def build_payload(messages:, model:, tools:, system:, temperature:, max_tokens:, stream:)
        payload = {
          model: model,
          max_tokens: max_tokens || config[:max_tokens] || DEFAULT_MAX_TOKENS,
          messages: format_messages(messages)
        }

        payload[:system] = system if system && !system.empty?
        payload[:temperature] = temperature unless temperature.nil?
        payload[:stream] = true if stream

        unless tools.empty?
          payload[:tools] = tools.map do |tool|
            {
              name: tool[:name].to_s,
              description: tool[:description].to_s,
              input_schema: tool[:parameters]
            }
          end
        end

        payload
      end

      def format_messages(messages)
        formatted = []
        messages.each do |msg|
          role = msg[:role].to_s
          next if role == "system"

          case role
          when "assistant"
            blocks = []
            blocks << { type: "text", text: msg[:content].to_s } unless msg[:content].to_s.empty?
            Array(msg[:tool_calls]).each do |tc|
              blocks << {
                type: "tool_use",
                id: tc[:id].to_s,
                name: tc[:name].to_s,
                input: tc[:arguments] || {}
              }
            end
            formatted << { role: "assistant", content: blocks }
          when "tool"
            tool_result_block = {
              type: "tool_result",
              tool_use_id: msg[:tool_call_id].to_s,
              content: msg[:content].to_s
            }
            if formatted.last && formatted.last[:role] == "user" && formatted.last[:content].is_a?(Array)
              formatted.last[:content] << tool_result_block
            else
              formatted << { role: "user", content: [tool_result_block] }
            end
          else
            formatted << { role: "user", content: msg[:content].to_s }
          end
        end
        formatted
      end

      def stream_chat(payload, headers, model, &block)
        full_content = +""
        tool_call_buffers = {}
        input_tokens = 0
        output_tokens = 0
        finish_reason = nil
        resolved_model = model

        http_client.post_stream(path: "/v1/messages", body: payload, headers: headers) do |line|
          next unless line.start_with?("data:")

          data = line.delete_prefix("data:").strip
          next if data.empty?

          event = JSON.parse(data)
          case event["type"]
          when "message_start"
            resolved_model = event.dig("message", "model") || resolved_model
            input_tokens = event.dig("message", "usage", "input_tokens").to_i
          when "content_block_start"
            cb = event["content_block"] || {}
            if cb["type"] == "tool_use"
              tool_call_buffers[event["index"].to_i] = {
                id: cb["id"] || "toolu_#{SecureRandom.hex(8)}",
                name: cb["name"].to_s,
                input_json: +""
              }
            end
          when "content_block_delta"
            delta = event["delta"] || {}
            case delta["type"]
            when "text_delta"
              text = delta["text"].to_s
              unless text.empty?
                full_content << text
                block.call(Execution::StreamChunk.new(type: :text, delta: text, raw: event))
              end
            when "input_json_delta"
              buf = tool_call_buffers[event["index"].to_i]
              buf[:input_json] << delta["partial_json"].to_s if buf
            end
          when "message_delta"
            finish_reason = event.dig("delta", "stop_reason") || finish_reason
            output_tokens = event.dig("usage", "output_tokens").to_i if event.dig("usage", "output_tokens")
          end
        end

        tool_calls = tool_call_buffers.keys.sort.map do |idx|
          buf = tool_call_buffers[idx]
          tc = {
            id: buf[:id],
            name: buf[:name],
            arguments: parse_tool_arguments(buf[:input_json])
          }
          block.call(Execution::StreamChunk.new(type: :tool_call, tool_call: tc))
          tc
        end

        usage = build_usage(model: resolved_model, input_tokens: input_tokens, output_tokens: output_tokens)
        block.call(Execution::StreamChunk.new(type: :done, usage: usage))

        Response.new(
          content: full_content,
          tool_calls: tool_calls,
          usage: usage,
          model: resolved_model,
          provider: :anthropic,
          finish_reason: finish_reason
        )
      rescue JSON::ParserError => e
        raise InvalidResponseError.new("Invalid SSE JSON from Anthropic: #{e.message}", provider: :anthropic)
      end

      def parse_response(raw, model)
        resolved_model = raw["model"] || model
        text_parts = []
        tool_calls = []

        Array(raw["content"]).each do |block|
          case block["type"]
          when "text"
            text_parts << block["text"].to_s
          when "tool_use"
            tool_calls << {
              id: block["id"] || "toolu_#{SecureRandom.hex(8)}",
              name: block["name"].to_s,
              arguments: parse_tool_arguments(block["input"])
            }
          end
        end

        raw_usage = raw["usage"] || {}
        usage = build_usage(
          model: resolved_model,
          input_tokens: raw_usage["input_tokens"].to_i,
          output_tokens: raw_usage["output_tokens"].to_i
        )

        Response.new(
          content: text_parts.join,
          tool_calls: tool_calls,
          usage: usage,
          model: resolved_model,
          provider: :anthropic,
          finish_reason: raw["stop_reason"],
          raw: raw
        )
      end
    end
  end
end
