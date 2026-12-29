# frozen_string_literal: true

module Railigent
  module Tool
    # Strict JSON Schema validator for tool call arguments.
    # Defaults additionalProperties to false for object schemas to reject unexpected parameters.
    class SchemaValidator
      def validate(schema, data, path: "$")
        errors = []
        validate_node(schema || {}, data, path, errors)
        errors
      end

      def validate!(schema, data, tool_name:)
        errors = validate(schema, data)
        return true if errors.empty?

        raise ToolValidationError.new(
          "Invalid arguments for tool '#{tool_name}': #{errors.join("; ")}",
          tool_name: tool_name,
          errors: errors
        )
      end

      private

      def validate_node(schema, value, path, errors)
        return unless schema.is_a?(Hash)

        type = fetch_key(schema, :type)&.to_s
        if type && !matches_type?(type, value)
          errors << "#{path} expected #{type}, got #{value.class.name}"
          return
        end

        enum_values = fetch_key(schema, :enum)
        if enum_values.is_a?(Array) && !enum_values.include?(value)
          errors << "#{path} must be one of #{enum_values.inspect}"
        end

        case value
        when Hash
          validate_object(schema, value, path, errors)
        when Array
          validate_array(schema, value, path, errors)
        when String
          validate_string(schema, value, path, errors)
        when Numeric
          validate_number(schema, value, path, errors)
        end
      end

      def validate_object(schema, hash, path, errors)
        string_hash = hash.transform_keys(&:to_s)
        properties = (fetch_key(schema, :properties) || {}).transform_keys(&:to_s)
        required = Array(fetch_key(schema, :required)).map(&:to_s)
        additional = fetch_key(schema, :additionalProperties)
        allow_additional = additional.nil? ? false : additional

        required.each do |req_key|
          unless string_hash.key?(req_key) && !string_hash[req_key].nil?
            errors << "#{path}.#{req_key} is required"
          end
        end

        string_hash.each do |key, val|
          if properties.key?(key)
            validate_node(properties[key], val, "#{path}.#{key}", errors)
          elsif !allow_additional
            errors << "#{path}.#{key} is not an allowed property"
          end
        end
      end

      def validate_array(schema, array, path, errors)
        min_items = fetch_key(schema, :minItems)
        max_items = fetch_key(schema, :maxItems)
        errors << "#{path} must have at least #{min_items} items" if min_items && array.length < min_items
        errors << "#{path} must have at most #{max_items} items" if max_items && array.length > max_items

        item_schema = fetch_key(schema, :items)
        return unless item_schema.is_a?(Hash)

        array.each_with_index do |item, idx|
          validate_node(item_schema, item, "#{path}[#{idx}]", errors)
        end
      end

      def validate_string(schema, str, path, errors)
        min_len = fetch_key(schema, :minLength)
        max_len = fetch_key(schema, :maxLength)
        pattern = fetch_key(schema, :pattern)

        errors << "#{path} length must be >= #{min_len}" if min_len && str.length < min_len
        errors << "#{path} length must be <= #{max_len}" if max_len && str.length > max_len
        if pattern
          regex = pattern.is_a?(Regexp) ? pattern : Regexp.new(pattern.to_s)
          errors << "#{path} does not match required pattern" unless regex.match?(str)
        end
      end

      def validate_number(schema, num, path, errors)
        min_val = fetch_key(schema, :minimum)
        max_val = fetch_key(schema, :maximum)
        errors << "#{path} must be >= #{min_val}" if min_val && num < min_val
        errors << "#{path} must be <= #{max_val}" if max_val && num > max_val
      end

      def matches_type?(type, value)
        case type
        when "object" then value.is_a?(Hash)
        when "array" then value.is_a?(Array)
        when "string" then value.is_a?(String)
        when "integer" then value.is_a?(Integer)
        when "number" then value.is_a?(Numeric)
        when "boolean" then value == true || value == false
        when "null" then value.nil?
        else true
        end
      end

      def fetch_key(hash, key)
        return hash[key] if hash.key?(key)

        hash[key.to_s]
      end
    end
  end
end
