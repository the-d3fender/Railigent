# frozen_string_literal: true

require "active_support/notifications"

module Railigent
  # ActiveSupport::Notifications-based observability for Railigent.
  module Instrumentation
    EVENT_PREFIX = "railigent"

    class << self
      def instrument(event_name, payload = {}, &block)
        full_name = event_name.to_s.start_with?("#{EVENT_PREFIX}.") ? event_name.to_s : "#{EVENT_PREFIX}.#{event_name}"
        safe_payload = prepare_payload(payload)
        ActiveSupport::Notifications.instrument(full_name, safe_payload) do |instrumented_payload|
          yield(instrumented_payload)
        end
      end

      def subscribe(pattern = /\Arailigent\./, &block)
        ActiveSupport::Notifications.subscribe(pattern, &block)
      end

      def unsubscribe(subscriber)
        ActiveSupport::Notifications.unsubscribe(subscriber)
      end

      private

      def prepare_payload(payload)
        sanitized = Sanitizer.sanitize_hash(payload)
        unless Railigent.configuration.log_prompts
          sanitized.delete(:prompt)
          sanitized.delete(:input)
          sanitized.delete(:messages)
          sanitized.delete(:system)
          sanitized.delete(:arguments)
          sanitized.delete(:output)
        end
        sanitized
      end
    end
  end
end
