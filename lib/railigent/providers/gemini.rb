# frozen_string_literal: true

require "json"
require "securerandom"

module Railigent
  module Providers
    # Google Gemini API adapter using /v1beta/models/{model}:generateContent
    # and :streamGenerateContent?alt=sse. API keys are always sent via the
    # x-goog-api-key header rather than query parameters to prevent URL log leakage.
    class Gemini < Base
      DEFAULT_BASE_URL = "https://generativelanguage.googleapis.com"

      def provider_name
        :gemini
      end

      def chat(messages:, model:, tools: [], system: nil, temperature: nil, max_tokens: nil, stream: false, &block)
        api_key = resolve_api_key(
          env_key: "GEMINI_API_KEY",
          credential_paths: [%i[railigent gemini_api_key], %i[gemini api_key]]
        )

        headers = { "x-goog-api-key" => api_key }
        payload = build_payload(
          messages: messages,
          tools: tools,
          system: system,
          temperature: temperature,
          max_tokens: max_tokens
        )

        if stream && block_given?
          path = "/v1beta/models/#{model}:streamGenerateContent?alt=sse"
          stream_chat(path, payload, headers, model, &block)
        else
          path = "/v1beta/models/#{model}:generateContent"
          raw = http_client.post_json(path: path, body: payload, headers: headers)
          parse_response(raw, model)
        end
      end

      private

      def base_url
        config[:base_url] || DEFAULT_BASE_URL
      end

      def build_payload(messages:, tools:, system:, temperature:, max_tokens:)
        payload = { contents: format_messages(messages) }

        if system && !system.empty?
          payload[:systemInstruction] = { parts: [{ text: system }] }
        end

        unless tools.empty?
          payload[:tools] = [
            {
              functionDeclarations: tools.map do |tool|
                {
                  name: tool[:name].to_s,
                  description: tool[:description].to_s,
                  parameters: sanitize_schema_for_gemini(tool[:parameters])
                }
              end
            }
          ]
        end

        gen_config = {}
        gen_config[:temperature] = temperature unless temperature.nil?
        gen_config[:maxOutputTokens] = max_tokens unless max_tokens.nil?
        payload[:generationConfig] = gen_config unless gen_config.empty?

        payload
      end

      def sanitize_schema_for_gemini(schema)
        return { type: "object", properties: {} } unless schema.is_a?(Hash)

        schema.each_with_object({}) do |(k, v), acc|
          key = k.to_s
          next if key == "additionalProperties"

          acc[key] = case v
                     when Hash then sanitize_schema_for_gemini(v)
                     when Array then v.map { |el| el.is_a?(Hash) ? sanitize_schema_for_gemini(el) : el }
                     else v
                     end
        end
      end

      def format_messages(messages)
        contents = []
        messages.each do |msg|
          role = msg[:role].to_s
          next if role == "system"

          case role
          when "assistant"
            parts = []
            parts << { text: msg[:content].to_s } unless msg[:content].to_s.empty?
            Array(msg[:tool_calls]).each do |tc|
              parts << {
                functionCall: {
                  name: tc[:name].to_s,
                  args: tc[:arguments] || {}
                }
              }
            end
            contents << { role: "model", parts: parts }
          when "tool"
            response_payload = begin
              parsed = JSON.parse(msg[:content].to_s)
              parsed.is_a?(Hash) ? parsed : { result: parsed }
            rescue JSON::ParserError
              { result: msg[:content].to_s }
            end
            contents << {
              role: "user",
              parts: [
                {
                  functionResponse: {
                    name: msg[:name].to_s,
                    response: response_payload
                  }
                }
              ]
            }
          else
            contents << { role: "user", parts: [{ text: msg[:content].to_s }] }
          end
        end
        contents
      end

      def stream_chat(path, payload, headers, model, &block)
        full_content = +""
        tool_calls = []
        usage = Execution::Usage.new
        finish_reason = nil

        http_client.post_stream(path: path, body: payload, headers: headers) do |line|
          next unless line.start_with?("data:")

          data = line.delete_prefix("data:").strip
          next if data.empty?

          event = JSON.parse(data)
          candidate = event["candidates"]&.first
          if candidate
            finish_reason = candidate["finishReason"] if candidate["finishReason"]
            Array(candidate.dig("content", "parts")).each do |part|
              if part["text"] && !part["text"].empty?
                full_content << part["text"]
                block.call(Execution::StreamChunk.new(type: :text, delta: part["text"], raw: event))
              elsif part["functionCall"]
                fc = part["functionCall"]
                tc = {
                  id: "call_#{SecureRandom.hex(8)}",
                  name: fc["name"].to_s,
                  arguments: parse_tool_arguments(fc["args"])
                }
                tool_calls << tc
                block.call(Execution::StreamChunk.new(type: :tool_call, tool_call: tc, raw: event))
              end
            end
          end

          if event["usageMetadata"]
            um = event["usageMetadata"]
            usage = build_usage(
              model: model,
              input_tokens: um["promptTokenCount"].to_i,
              output_tokens: um["candidatesTokenCount"].to_i,
              total_tokens: um["totalTokenCount"]
            )
          end
        end

        block.call(Execution::StreamChunk.new(type: :done, usage: usage))

        Response.new(
          content: full_content,
          tool_calls: tool_calls,
          usage: usage,
          model: model,
          provider: :gemini,
          finish_reason: finish_reason
        )
      rescue JSON::ParserError => e
        raise InvalidResponseError.new("Invalid SSE JSON from Gemini: #{e.message}", provider: :gemini)
      end

      def parse_response(raw, model)
        candidate = raw["candidates"]&.first || {}
        text_parts = []
        tool_calls = []

        Array(candidate.dig("content", "parts")).each do |part|
          if part["text"]
            text_parts << part["text"].to_s
          elsif part["functionCall"]
            fc = part["functionCall"]
            tool_calls << {
              id: "call_#{SecureRandom.hex(8)}",
              name: fc["name"].to_s,
              arguments: parse_tool_arguments(fc["args"])
            }
          end
        end

        um = raw["usageMetadata"] || {}
        usage = build_usage(
          model: model,
          input_tokens: um["promptTokenCount"].to_i,
          output_tokens: um["candidatesTokenCount"].to_i,
          total_tokens: um["totalTokenCount"]
        )

        Response.new(
          content: text_parts.join,
          tool_calls: tool_calls,
          usage: usage,
          model: model,
          provider: :gemini,
          finish_reason: candidate["finishReason"],
          raw: raw
        )
      end
    end
  end
end
