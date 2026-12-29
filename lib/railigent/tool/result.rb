# frozen_string_literal: true

module Railigent
  module Tool
    # Structured result produced by executing a tool.
    class Result
      attr_reader :tool_call_id, :name, :output, :error, :duration, :metadata

      def initialize(tool_call_id:, name:, success:, output: nil, error: nil, duration: 0.0, metadata: {})
        @tool_call_id = tool_call_id
        @name = name.to_s
        @success = !!success
        @output = output
        @error = error
        @duration = duration.to_f
        @metadata = metadata.is_a?(Hash) ? metadata.dup : {}
      end

      def success?
        @success
      end

      def failure?
        !@success
      end

      def to_h
        {
          tool_call_id: tool_call_id,
          name: name,
          success: success?,
          output: output,
          error: error,
          duration: duration,
          metadata: metadata
        }
      end
    end
  end
end
