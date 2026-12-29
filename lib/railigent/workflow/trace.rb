# frozen_string_literal: true

module Railigent
  module Workflow
    # Structured execution trace capturing every step span, timing, status, and handoff.
    class Trace
      Span = Struct.new(
        :step_name,
        :agent_name,
        :status,
        :duration,
        :usage,
        :handoff_to,
        :error,
        :started_at,
        :finished_at,
        keyword_init: true
      ) do
        def to_h
          {
            step_name: step_name,
            agent_name: agent_name,
            status: status,
            duration: duration,
            usage: usage&.to_h,
            handoff_to: handoff_to,
            error: error,
            started_at: started_at,
            finished_at: finished_at
          }.compact
        end
      end

      attr_reader :workflow_name, :spans, :handoffs

      def initialize(workflow_name:)
        @workflow_name = workflow_name
        @mutex = Mutex.new
        @spans = []
        @handoffs = []
      end

      def add_span(**attrs)
        span = Span.new(**attrs)
        @mutex.synchronize { @spans << span }
        span
      end

      def add_handoff(handoff)
        @mutex.synchronize { @handoffs << handoff }
        handoff
      end

      def total_usage
        @mutex.synchronize do
          @spans.reduce(Execution::Usage.new) do |acc, span|
            span.usage ? (acc + span.usage) : acc
          end
        end
      end

      def total_duration
        @mutex.synchronize { @spans.sum { |s| s.duration.to_f } }
      end

      def to_h
        @mutex.synchronize do
          {
            workflow_name: @workflow_name,
            total_duration: @spans.sum { |s| s.duration.to_f },
            spans: @spans.map(&:to_h),
            handoffs: @handoffs.map(&:to_h)
          }
        end
      end
    end
  end
end
