# frozen_string_literal: true

module Railigent
  module Tool
    # Base class for service-object tools with declarative JSON Schema,
    # timeout, permission, and human approval boundaries.
    #
    #   class SearchDocumentsTool < Railigent::Tool::Base
    #     tool_name :search_documents
    #     description "Search customer documents"
    #     param :query, type: :string, required: true, description: "Search query"
    #     timeout 10
    #
    #     def call(query:)
    #       Document.search(query).limit(5).pluck(:id, :title)
    #     end
    #   end
    class Base
      class << self
        def inherited(subclass)
          super
          subclass.instance_variable_set(:@tool_name, @tool_name)
          subclass.instance_variable_set(:@description, @description)
          subclass.instance_variable_set(:@timeout, @timeout)
          subclass.instance_variable_set(:@permission, @permission)
          subclass.instance_variable_set(:@requires_approval, @requires_approval)
          subclass.instance_variable_set(:@params, params.dup)
          subclass.instance_variable_set(:@additional_properties, @additional_properties)
        end

        def tool_name(name = :__unset__)
          if name == :__unset__
            @tool_name || default_tool_name
          else
            @tool_name = name.to_s
          end
        end

        def description(text = :__unset__)
          text == :__unset__ ? (@description || "") : (@description = text.to_s)
        end

        def timeout(seconds = :__unset__)
          seconds == :__unset__ ? @timeout : (@timeout = seconds)
        end

        def permission(perm = :__unset__)
          perm == :__unset__ ? @permission : (@permission = perm)
        end

        def requires_approval(value = :__unset__, &block)
          if block_given?
            @requires_approval = block
          elsif value != :__unset__
            @requires_approval = value
          else
            @requires_approval || false
          end
        end

        def additional_properties(allow = :__unset__)
          allow == :__unset__ ? (@additional_properties || false) : (@additional_properties = !!allow)
        end

        def param(name, type: :string, required: false, description: nil, enum: nil, min: nil, max: nil, min_length: nil, max_length: nil, pattern: nil, items: nil, properties: nil)
          prop = { type: type.to_s }
          prop[:description] = description.to_s if description
          prop[:enum] = enum if enum
          prop[:minimum] = min unless min.nil?
          prop[:maximum] = max unless max.nil?
          prop[:minLength] = min_length unless min_length.nil?
          prop[:maxLength] = max_length unless max_length.nil?
          prop[:pattern] = pattern.is_a?(Regexp) ? pattern.source : pattern.to_s if pattern
          prop[:items] = items if items
          prop[:properties] = properties if properties

          params[name.to_s] = { schema: prop, required: !!required }
        end

        def params
          @params ||= {}
        end

        def json_schema
          properties = {}
          required = []
          params.each do |key, meta|
            properties[key] = meta[:schema]
            required << key if meta[:required]
          end

          schema = {
            type: "object",
            properties: properties,
            additionalProperties: additional_properties
          }
          schema[:required] = required unless required.empty?
          schema
        end

        private

        def default_tool_name
          return "anonymous_tool" unless name

          short = name.split("::").last.sub(/Tool\z/, "")
          short.gsub(/([A-Z]+)([A-Z][a-z])/, '\1_\2')
               .gsub(/([a-z\d])([A-Z])/, '\1_\2')
               .downcase
        end
      end

      attr_reader :context, :actor, :agent

      def initialize(context: {}, actor: nil, agent: nil)
        @context = context || {}
        @actor = actor
        @agent = agent
      end

      # Override to implement custom authorization logic.
      def authorize?(actor:, arguments:, context:)
        true
      end

      def call(**_arguments)
        raise NotImplementedError, "#{self.class.name} must implement #call"
      end
    end
  end
end
