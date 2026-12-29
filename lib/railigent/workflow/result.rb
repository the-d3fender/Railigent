# frozen_string_literal: true

module Railigent
  module Workflow
    # Structured result returned from running a multi-agent workflow.
    class Result
      attr_reader :status, :output, :context, :trace, :usage, :duration, :error

      def initialize(status:, output:, context:, trace:, usage:, duration:, error: nil)
        @status = status.to_sym
        @output = output
        @context = context
        @trace = trace
        @usage = usage || Execution::Usage.new
        @duration = duration.to_f
        @error = error
      end

      def success?
        status == :completed
      end

      def failed?
        status == :failed
      end

      def step_result(name)
        context.results[name.to_sym]
      end

      def to_h
        {
          status: status,
          output: output,
          duration: duration,
          usage: usage.to_h,
          trace: trace.to_h,
          error: error ? { class: error.class.name, message: error.message } : nil
        }
      end
    end
  end
end
