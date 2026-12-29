# frozen_string_literal: true

module Railigent
  module Execution
    # Tracks token usage and optional estimated cost for a provider call or agent run.
    class Usage
      attr_reader :input_tokens, :output_tokens, :total_tokens, :estimated_cost

      def initialize(input_tokens: 0, output_tokens: 0, total_tokens: nil, estimated_cost: nil)
        @input_tokens = input_tokens.to_i
        @output_tokens = output_tokens.to_i
        @total_tokens = total_tokens ? total_tokens.to_i : (@input_tokens + @output_tokens)
        @estimated_cost = estimated_cost&.to_f
      end

      def +(other)
        return self unless other

        combined_cost = if estimated_cost.nil? && other.estimated_cost.nil?
                          nil
                        else
                          (estimated_cost || 0.0) + (other.estimated_cost || 0.0)
                        end

        self.class.new(
          input_tokens: input_tokens + other.input_tokens,
          output_tokens: output_tokens + other.output_tokens,
          total_tokens: total_tokens + other.total_tokens,
          estimated_cost: combined_cost
        )
      end

      def to_h
        {
          input_tokens: input_tokens,
          output_tokens: output_tokens,
          total_tokens: total_tokens,
          estimated_cost: estimated_cost
        }
      end
    end
  end
end
