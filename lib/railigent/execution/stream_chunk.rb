# frozen_string_literal: true

module Railigent
  module Execution
    # Provider-neutral chunk yielded during streaming execution.
    class StreamChunk
      attr_reader :type, :delta, :tool_call, :usage, :raw

      def initialize(type:, delta: nil, tool_call: nil, usage: nil, raw: nil)
        @type = type.to_sym
        @delta = delta
        @tool_call = tool_call
        @usage = usage
        @raw = raw
      end

      def text?
        type == :text
      end

      def tool_call?
        type == :tool_call
      end

      def done?
        type == :done
      end

      def to_h
        {
          type: type,
          delta: delta,
          tool_call: tool_call,
          usage: usage&.to_h
        }.compact
      end
    end
  end
end
