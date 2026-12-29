# frozen_string_literal: true

module Railigent
  module Workflow
    # Thread-safe shared state passed across all steps in a multi-agent workflow.
    class Context
      attr_reader :initial_input, :results, :handoffs

      def initialize(initial_input:, data: {})
        @mutex = Mutex.new
        @initial_input = initial_input
        @data = data.is_a?(Hash) ? data.transform_keys(&:to_sym) : {}
        @results = {}
        @handoffs = []
        @last_output = initial_input
        @last_result = nil
      end

      def [](key)
        @mutex.synchronize { @data[key.to_sym] }
      end

      def []=(key, value)
        @mutex.synchronize { @data[key.to_sym] = value }
      end

      def merge!(hash)
        @mutex.synchronize do
          hash.each { |k, v| @data[k.to_sym] = v }
        end
        self
      end

      def data
        @mutex.synchronize { @data.dup }
      end

      def record_result(step_name, result)
        @mutex.synchronize do
          @results[step_name.to_sym] = result
          @last_result = result
          @last_output = extract_output(result)
        end
      end

      def record_handoff(handoff)
        @mutex.synchronize { @handoffs << handoff }
      end

      def last_output
        @mutex.synchronize { @last_output }
      end

      def last_result
        @mutex.synchronize { @last_result }
      end

      def step_completed?(step_name)
        @mutex.synchronize { @results.key?(step_name.to_sym) }
      end

      def handed_off_to?(step_name)
        @mutex.synchronize { @handoffs.any? { |h| h.to == step_name.to_sym } }
      end

      def to_h
        @mutex.synchronize do
          {
            initial_input: @initial_input,
            data: @data.dup,
            completed_steps: @results.keys,
            handoffs: @handoffs.map(&:to_h),
            last_output: @last_output
          }
        end
      end

      private

      def extract_output(result)
        case result
        when Execution::Response then result.content
        when Hash then result
        else result.to_s
        end
      end
    end
  end
end
