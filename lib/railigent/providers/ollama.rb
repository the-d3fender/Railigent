# frozen_string_literal: true

require "json"
require "securerandom"

module Railigent
  module Providers
    # Local Ollama adapter using the /api/chat endpoint.
    # Default provider for Railigent — requires no paid API key.
    class Ollama < Base
      DEFAULT_BASE_URL = "http://localhost:11434"

      def provider_name
        :ollama
      end

      def chat(messages:, model:, tools: [], system: nil, temperature: nil, max_tokens: nil, stream: false, &block)
        payload = build_payload(
          messages: messages,
          model: model,
          tools: tools,
          system: system,
          temperature: temperature,
          max_tokens: max_tokens,
          stream: stream && block_given?
        )

        headers = build_headers

        if stream && block_given?
          stream_chat(payload, headers, model, &block)
        else
          raw = http_client.post_json(path: "/api/chat", body: payload, headers: headers)
          parse_response(raw, model)
        end
      end

      private

      def base_url
        config[:base_url] || ENV.fetch("OLLAMA_HOST", DEFAULT_BASE_URL)
      end

      def build_headers
        headers = {}
        api_key = resolve_api_key(env_key: "OLLAMA_API_KEY", credential_paths: [%i[railigent ollama_api_key]], required: false)
        headers["Authorization"] = "Bearer #{api_key}" if api_key
        headers
      end

      def build_payload(messages:, model:, tools:, system:, temperature:, max_tokens:, stream:)
        formatted_messages = []
        formatted_messages << { role: "system", content: system } if system && !system.empty?

        messages.each do |msg|
          formatted_messages << format_message(msg)
        end

        payload = {
          model: model,
          messages: formatted_messages,
          stream: stream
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

        options = {}
        options[:temperature] = temperature unless temperature.nil?
        options[:num_predict] = max_tokens unless max_tokens.nil?
        payload[:options] = options unless options.empty?

        payload
      end

      def format_message(msg)
        role = msg[:role].to_s
        entry = { role: role, content: msg[:content].to_s }

        if role == "assistant" && msg[:tool_calls] && !msg[:tool_calls].empty?
          entry[:tool_calls] = msg[:tool_calls].map do |tc|
            {
              function: {
                name: tc[:name].to_s,
                arguments: tc[:arguments] || {}
              }
            }
          end
        elsif role == "tool"
          entry[:tool_name] = msg[:name].to_s if msg[:name]
        end

        entry
      end

      def stream_chat(payload, headers, model, &block)
        full_content = +""
        tool_calls = []
        usage = Execution::Usage.new
        finish_reason = nil
        last_raw = nil

        http_client.post_stream(path: "/api/chat", body: payload, headers: headers) do |line|
          next if line.strip.empty?

          chunk_data = JSON.parse(line)
          last_raw = chunk_data
          message = chunk_data["message"] || {}
          delta = message["content"].to_s

          unless delta.empty?
            full_content << delta
            block.call(Execution::StreamChunk.new(type: :text, delta: delta, raw: chunk_data))
          end

          if message["tool_calls"].is_a?(Array) && !message["tool_calls"].empty?
            parsed_calls = normalize_tool_calls(message["tool_calls"])
            tool_calls.concat(parsed_calls)
            parsed_calls.each do |tc|
              block.call(Execution::StreamChunk.new(type: :tool_call, tool_call: tc, raw: chunk_data))
            end
          end

          if chunk_data["done"]
            finish_reason = chunk_data["done_reason"] || (tool_calls.empty? ? "stop" : "tool_calls")
            usage = build_usage(
              model: chunk_data["model"] || model,
              input_tokens: chunk_data["prompt_eval_count"].to_i,
              output_tokens: chunk_data["eval_count"].to_i
            )
            block.call(Execution::StreamChunk.new(type: :done, usage: usage, raw: chunk_data))
          end
        end

        Response.new(
          content: full_content,
          tool_calls: tool_calls,
          usage: usage,
          model: (last_raw && last_raw["model"]) || model,
          provider: :ollama,
          finish_reason: finish_reason,
          raw: last_raw
        )
      rescue JSON::ParserError => e
        raise InvalidResponseError.new("Invalid NDJSON chunk from Ollama: #{e.message}", provider: :ollama)
      end

      def parse_response(raw, model)
        message = raw["message"] || {}
        tool_calls = normalize_tool_calls(message["tool_calls"])
        usage = build_usage(
          model: raw["model"] || model,
          input_tokens: raw["prompt_eval_count"].to_i,
          output_tokens: raw["eval_count"].to_i
        )

        Response.new(
          content: message["content"].to_s,
          tool_calls: tool_calls,
          usage: usage,
          model: raw["model"] || model,
          provider: :ollama,
          finish_reason: raw["done_reason"] || (tool_calls.empty? ? "stop" : "tool_calls"),
          raw: raw
        )
      end

      def normalize_tool_calls(raw_calls)
        return [] unless raw_calls.is_a?(Array)

        raw_calls.map do |tc|
          fn = tc["function"] || {}
          {
            id: tc["id"] || "call_#{SecureRandom.hex(8)}",
            name: fn["name"].to_s,
            arguments: parse_tool_arguments(fn["arguments"])
          }
        end
      end
    end
  end
end
