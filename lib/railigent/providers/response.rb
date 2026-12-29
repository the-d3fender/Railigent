# frozen_string_literal: true

module Railigent
  module Providers
    # Normalized response returned by every AI provider adapter.
    class Response
      attr_reader :content, :tool_calls, :usage, :model, :provider, :finish_reason, :raw

      def initialize(
        content: "",
        tool_calls: [],
        usage: nil,
        model: nil,
        provider: nil,
        finish_reason: nil,
        raw: nil
      )
        @content = content.to_s
        @tool_calls = Array(tool_calls)
        @usage = usage || Execution::Usage.new
        @model = model
        @provider = provider
        @finish_reason = finish_reason
        @raw = raw
      end

      def tool_calls?
        !tool_calls.empty?
      end

      def to_h
        {
          content: content,
          tool_calls: tool_calls,
          usage: usage.to_h,
          model: model,
          provider: provider,
          finish_reason: finish_reason
        }
      end
    end
  end
end
