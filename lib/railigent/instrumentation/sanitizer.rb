# frozen_string_literal: true

module Railigent
  module Instrumentation
    # Filters sensitive keys, API key patterns, and prompts from telemetry/logs.
    module Sanitizer
      SECRET_PATTERNS = [
        /Bearer\s+[A-Za-z0-9._\-]+/i,
        /(?:sk|pk|AIza|xoxb|ghp)[-_A-Za-z0-9]{10,}/
      ].freeze

      REDACTED = "[FILTERED]"

      module_function

      def sanitize_hash(hash, filter_keys: Railigent.configuration.filter_keys)
        return {} unless hash.is_a?(Hash)

        hash.each_with_object({}) do |(key, value), acc|
          if sensitive_key?(key, filter_keys)
            acc[key] = REDACTED
          else
            acc[key] = sanitize_value(value, filter_keys: filter_keys)
          end
        end
      end

      def sanitize_value(value, filter_keys: Railigent.configuration.filter_keys)
        case value
        when Hash
          sanitize_hash(value, filter_keys: filter_keys)
        when Array
          value.map { |v| sanitize_value(v, filter_keys: filter_keys) }
        when String
          sanitize_string(value)
        else
          value
        end
      end

      def sanitize_string(text)
        result = text.to_s.dup
        SECRET_PATTERNS.each { |pattern| result.gsub!(pattern, REDACTED) }
        result
      end

      def sensitive_key?(key, filter_keys)
        normalized = key.to_s.downcase
        Array(filter_keys).any? { |pattern| normalized.include?(pattern.to_s.downcase) }
      end
    end
  end
end
