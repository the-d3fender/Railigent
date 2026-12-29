# frozen_string_literal: true

module Railigent
  module Instrumentation
    # Thread-safe metrics aggregator subscribing to ActiveSupport::Notifications.
    class MetricsCollector
      attr_reader :events

      def initialize
        @mutex = Mutex.new
        @events = []
        @subscriber = nil
      end

      def start!
        return self if @subscriber

        @subscriber = Instrumentation.subscribe do |name, started, finished, _id, payload|
          duration_ms = ((finished - started) * 1000.0).round(3)
          @mutex.synchronize do
            @events << {
              name: name,
              duration_ms: duration_ms,
              payload: payload.dup
            }
          end
        end
        self
      end

      def stop!
        return self unless @subscriber

        Instrumentation.unsubscribe(@subscriber)
        @subscriber = nil
        self
      end

      def summary
        @mutex.synchronize do
          agent_runs = @events.select { |e| e[:name] == "railigent.agent.run" }
          provider_reqs = @events.select { |e| e[:name] == "railigent.provider.request" }
          tool_execs = @events.select { |e| e[:name] == "railigent.tool.execute" }

          {
            agent_runs: agent_runs.size,
            provider_requests: provider_reqs.size,
            tool_executions: tool_execs.size,
            total_input_tokens: provider_reqs.sum { |e| e[:payload][:input_tokens].to_i },
            total_output_tokens: provider_reqs.sum { |e| e[:payload][:output_tokens].to_i },
            total_tokens: provider_reqs.sum { |e| e[:payload][:total_tokens].to_i },
            total_estimated_cost: provider_reqs.sum { |e| e[:payload][:estimated_cost].to_f },
            errors: @events.count { |e| e[:payload][:exception] }
          }
        end
      end
    end
  end
end
