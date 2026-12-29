# frozen_string_literal: true

module Railigent
  module Tool
    # Normalized executable definition for a service-object tool, agent method, or block tool.
    class Definition
      attr_reader :name, :description, :schema, :timeout, :permission, :requires_approval, :source_class, :callable

      def initialize(
        name:,
        description: "",
        schema: nil,
        timeout: nil,
        permission: nil,
        requires_approval: false,
        source_class: nil,
        callable: nil
      )
        @name = name.to_s
        @description = description.to_s
        @schema = schema || { type: "object", properties: {}, additionalProperties: false }
        @timeout = timeout
        @permission = permission
        @requires_approval = requires_approval
        @source_class = source_class
        @callable = callable
      end

      def to_provider_schema
        {
          name: name,
          description: description,
          parameters: schema
        }
      end

      def requires_approval?(arguments:, actor:, context:)
        case @requires_approval
        when Proc
          @requires_approval.call(arguments: arguments, actor: actor, context: context)
        else
          !!@requires_approval
        end
      end

      def invoke(arguments:, agent:, actor:)
        symbol_args = arguments.is_a?(Hash) ? arguments.transform_keys(&:to_sym) : {}

        if @source_class
          instance = @source_class.new(context: agent.context, actor: actor, agent: agent)
          if symbol_args.empty?
            instance.call
          else
            instance.call(**symbol_args)
          end
        elsif @callable
          invoke_callable(@callable, symbol_args, agent)
        else
          raise ToolError.new("Tool '#{name}' has no executable target", tool_name: name)
        end
      end

      def authorize_instance?(arguments:, agent:, actor:)
        return true unless @source_class

        instance = @source_class.new(context: agent.context, actor: actor, agent: agent)
        instance.authorize?(actor: actor, arguments: arguments, context: agent.context)
      end

      private

      def invoke_callable(callable, symbol_args, agent)
        case callable
        when Symbol
          method_obj = agent.method(callable)
          invoke_method_object(method_obj, symbol_args)
        when Proc
          if callable.arity.zero?
            agent.instance_exec(&callable)
          elsif accepts_keywords?(callable)
            agent.instance_exec(**symbol_args, &callable)
          else
            agent.instance_exec(symbol_args, &callable)
          end
        else
          if callable.respond_to?(:call)
            if symbol_args.empty?
              callable.call
            else
              callable.call(**symbol_args)
            end
          else
            raise ToolError.new("Tool '#{name}' callable is not invokable", tool_name: name)
          end
        end
      end

      def invoke_method_object(method_obj, symbol_args)
        params = method_obj.parameters
        return method_obj.call if params.empty?

        if params.any? { |type, _| %i[key keyreq keyrest].include?(type) }
          method_obj.call(**symbol_args)
        else
          method_obj.call(symbol_args)
        end
      end

      def accepts_keywords?(callable)
        callable.parameters.any? { |type, _| %i[key keyreq keyrest].include?(type) }
      end
    end
  end
end
