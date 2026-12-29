# frozen_string_literal: true

module Railigent
  module Instrumentation
    # Structured log subscriber for Railigent ActiveSupport::Notifications events.
    # Never logs API keys or prompts unless explicitly configured.
    class LogSubscriber
      class << self
        def attach!(logger: nil)
          detach!
          @subscriber = Instrumentation.subscribe(/\Arailigent\./) do |name, started, finished, _id, payload|
            target_logger = logger || Railigent.logger
            next unless target_logger

            duration_ms = ((finished - started) * 1000.0).round(2)
            message = format_event(name, duration_ms, payload)

            if payload[:exception] || payload[:status] == :failed
              target_logger.error(message)
            else
              target_logger.info(message)
            end
          end
        end

        def detach!
          return unless @subscriber

          Instrumentation.unsubscribe(@subscriber)
          @subscriber = nil
        end

        def format_event(name, duration_ms, payload)
          safe = Sanitizer.sanitize_hash(payload)
          fields = ["event=#{name}", "duration_ms=#{duration_ms}"]

          %i[agent workflow step provider model tool status iterations input_tokens output_tokens total_tokens estimated_cost].each do |key|
            fields << "#{key}=#{safe[key]}" unless safe[key].nil?
          end

          if safe[:usage].is_a?(Hash)
            fields << "tokens=#{safe[:usage][:total_tokens]}" if safe[:usage][:total_tokens]
            fields << "cost=#{safe[:usage][:estimated_cost]}" if safe[:usage][:estimated_cost]
          end

          if safe[:exception].is_a?(Array)
            fields << "exception=#{safe[:exception].first}"
          end

          "[Railigent] #{fields.join(" ")}"
        end
      end
    end
  end
end
