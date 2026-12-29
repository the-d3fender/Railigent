# frozen_string_literal: true

module Railigent
  module Execution
    # Enforces execution safety boundaries: max iterations, max tool calls,
    # total tokens, estimated cost, and overall wall-clock timeout.
    class Budget
      attr_reader :max_iterations, :max_tool_calls, :max_tokens, :max_cost, :timeout

      def initialize(max_iterations:, max_tool_calls:, timeout:, max_tokens: nil, max_cost: nil)
        @max_iterations = max_iterations
        @max_tool_calls = max_tool_calls
        @timeout = timeout
        @max_tokens = max_tokens
        @max_cost = max_cost
        @started_at = monotonic_now
      end

      def check_iteration!(iteration)
        return unless @max_iterations && iteration > @max_iterations

        raise MaxIterationsError, "Agent exceeded maximum iterations limit (#{@max_iterations})"
      end

      def check_tool_calls!(count)
        return unless @max_tool_calls && count > @max_tool_calls

        raise MaxToolCallsError, "Agent exceeded maximum tool calls limit (#{@max_tool_calls})"
      end

      def check_deadline!
        return unless @timeout && elapsed > @timeout

        raise TimeoutError.new("Agent execution exceeded timeout budget (#{@timeout}s)")
      end

      def remaining_seconds
        return nil unless @timeout

        [@timeout - elapsed, 0.0].max
      end

      def check_usage!(usage)
        return unless usage

        if @max_tokens && usage.total_tokens > @max_tokens
          raise BudgetExceededError,
                "Agent exceeded maximum token budget (#{usage.total_tokens} > #{@max_tokens})"
        end

        if @max_cost && usage.estimated_cost && usage.estimated_cost > @max_cost
          raise BudgetExceededError,
                format("Agent exceeded maximum cost budget ($%.6f > $%.6f)", usage.estimated_cost, @max_cost)
        end
      end

      def elapsed
        monotonic_now - @started_at
      end

      private

      def monotonic_now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end
  end
end
