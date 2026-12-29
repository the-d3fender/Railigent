# frozen_string_literal: true

module Railigent
  module Tool
    # Global registry and resolver for tools declared by symbol, class, method, or block.
    class Registry
      class << self
        def store
          @store ||= {}
        end

        def register(name, tool_class_or_callable = nil, **options, &block)
          key = name.to_s
          target = tool_class_or_callable || block
          raise ArgumentError, "Registering tool '#{key}' requires a Tool::Base subclass, callable, or block" unless target

          store[key] = { target: target, options: options }
        end

        def unregister(name)
          store.delete(name.to_s)
        end

        def registered?(name)
          store.key?(name.to_s)
        end

        def reset!
          @store = {}
        end

        def build_definition(target, agent:, options: {}, block: nil)
          if target.is_a?(Definition)
            return target
          end

          if target.is_a?(Class) && target <= Base
            return definition_from_class(target, options)
          end

          if block
            return Definition.new(
              name: target.to_s,
              description: options[:description].to_s,
              schema: options[:schema] || default_schema,
              timeout: options[:timeout],
              permission: options[:permission],
              requires_approval: options[:requires_approval] || false,
              callable: block
            )
          end

          key = target.to_s
          if store.key?(key)
            entry = store[key]
            merged = entry[:options].merge(options)
            return build_definition(entry[:target], agent: agent, options: merged)
          end

          # Check if a matching Tool::Base constant exists (e.g. :search_documents -> SearchDocumentsTool)
          resolved_class = resolve_tool_constant(key)
          return definition_from_class(resolved_class, options) if resolved_class

          # Check if the agent defines a Ruby method with this exact name
          method_sym = target.to_sym
          if agent.respond_to?(method_sym, true)
            schema = options[:schema] || infer_schema_from_method(agent.method(method_sym))
            return Definition.new(
              name: key,
              description: options[:description] || "Execute #{key}",
              schema: schema,
              timeout: options[:timeout],
              permission: options[:permission],
              requires_approval: options[:requires_approval] || false,
              callable: method_sym
            )
          end

          raise ToolNotFoundError.new(
            "Could not resolve tool '#{key}'. Define a #{camelize(key)}Tool < Railigent::Tool::Base, " \
            "register it with Railigent::Tool.register(:#{key}, ...), or define a ##{key} method on #{agent.class.name}.",
            tool_name: key
          )
        end

        private

        def definition_from_class(klass, options)
          Definition.new(
            name: (options[:name] || klass.tool_name).to_s,
            description: options[:description] || klass.description,
            schema: options[:schema] || klass.json_schema,
            timeout: options[:timeout] || klass.timeout,
            permission: options[:permission] || klass.permission,
            requires_approval: options.key?(:requires_approval) ? options[:requires_approval] : klass.requires_approval,
            source_class: klass
          )
        end

        def resolve_tool_constant(name)
          const_name = "#{camelize(name)}Tool"
          return nil unless Object.const_defined?(const_name)

          klass = Object.const_get(const_name)
          klass.is_a?(Class) && klass <= Base ? klass : nil
        rescue NameError
          nil
        end

        def infer_schema_from_method(method_obj)
          properties = {}
          required = []

          method_obj.parameters.each do |kind, param_name|
            next unless param_name

            case kind
            when :keyreq
              properties[param_name.to_s] = {}
              required << param_name.to_s
            when :key
              properties[param_name.to_s] = {}
            end
          end

          schema = { type: "object", properties: properties, additionalProperties: false }
          schema[:required] = required unless required.empty?
          schema
        end

        def default_schema
          { type: "object", properties: {}, additionalProperties: false }
        end

        def camelize(str)
          str.to_s.split("_").map(&:capitalize).join
        end
      end
    end
  end
end
