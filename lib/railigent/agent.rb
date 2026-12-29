# frozen_string_literal: true

require "securerandom"

module Railigent
  # Base class for defining AI agents with an idiomatic Rails DSL.
  #
  #   class SupportAgent < Railigent::Agent
  #     model "llama3.2"
  #     instructions "You are a helpful support agent."
  #     tool :search_documents
  #   end
  #
  #   response = SupportAgent.run("Help me find my invoice")
  class Agent
    CALLBACK_TYPES = %i[
      before_run
      after_run
      before_iteration
      after_iteration
      before_tool_call
      after_tool_call
      on_error
    ].freeze

    class << self
      def inherited(subclass)
        super
        subclass.instance_variable_set(:@agent_provider, @agent_provider)
        subclass.instance_variable_set(:@agent_provider_options, @agent_provider_options&.dup)
        subclass.instance_variable_set(:@agent_model, @agent_model)
        subclass.instance_variable_set(:@agent_instructions, @agent_instructions)
        subclass.instance_variable_set(:@agent_temperature, @agent_temperature)
        subclass.instance_variable_set(:@agent_max_tokens, @agent_max_tokens)
        subclass.instance_variable_set(:@agent_max_iterations, @agent_max_iterations)
        subclass.instance_variable_set(:@agent_max_tool_calls, @agent_max_tool_calls)
        subclass.instance_variable_set(:@agent_max_cost, @agent_max_cost)
        subclass.instance_variable_set(:@agent_timeout, @agent_timeout)
        subclass.instance_variable_set(:@agent_memory, @agent_memory)
        subclass.instance_variable_set(:@declared_tools, declared_tools.dup)
        subclass.instance_variable_set(:@callbacks, callbacks.transform_values(&:dup))
      end

      def provider(name = :__unset__, **options)
        if name == :__unset__
          @agent_provider
        else
          @agent_provider = name
          @agent_provider_options = options unless options.empty?
          @agent_provider
        end
      end

      def provider_options
        @agent_provider_options || {}
      end

      def model(name = :__unset__)
        name == :__unset__ ? @agent_model : (@agent_model = name)
      end

      def instructions(text = :__unset__, &block)
        if block_given?
          @agent_instructions = block
        elsif text != :__unset__
          @agent_instructions = text
        else
          @agent_instructions
        end
      end

      def temperature(value = :__unset__)
        value == :__unset__ ? @agent_temperature : (@agent_temperature = value)
      end

      def max_tokens(value = :__unset__)
        value == :__unset__ ? @agent_max_tokens : (@agent_max_tokens = value)
      end

      def max_iterations(value = :__unset__)
        value == :__unset__ ? @agent_max_iterations : (@agent_max_iterations = value)
      end

      def max_tool_calls(value = :__unset__)
        value == :__unset__ ? @agent_max_tool_calls : (@agent_max_tool_calls = value)
      end

      def max_cost(value = :__unset__)
        value == :__unset__ ? @agent_max_cost : (@agent_max_cost = value)
      end

      def timeout(value = :__unset__)
        value == :__unset__ ? @agent_timeout : (@agent_timeout = value)
      end

      def memory(store = :__unset__)
        store == :__unset__ ? @agent_memory : (@agent_memory = store)
      end

      def tool(name_or_class, **options, &block)
        declared_tools << { target: name_or_class, options: options, block: block }
      end

      def declared_tools
        @declared_tools ||= []
      end

      def callbacks
        @callbacks ||= CALLBACK_TYPES.each_with_object({}) { |t, acc| acc[t] = [] }
      end

      CALLBACK_TYPES.each do |cb_type|
        define_method(cb_type) do |method_name = nil, &block|
          handler = block || method_name
          raise ArgumentError, "#{cb_type} requires a method name or block" unless handler

          callbacks[cb_type] << handler
        end
      end

      # Executes the agent synchronously.
      def run(input, context: {}, provider: nil, model: nil, **options, &block)
        new(context: context, provider: provider, model: model).run(input, **options, &block)
      end

      # Convenience wrapper for streaming execution.
      def stream(input, context: {}, provider: nil, model: nil, **options, &block)
        raise ArgumentError, "#{name}.stream requires a block" unless block_given?

        run(input, context: context, provider: provider, model: model, stream: true, **options, &block)
      end

      # Enqueues an asynchronous agent run via Active Job.
      # Pre-records a :queued run when persistence is configured so callers can
      # track execution state immediately and recover cleanly on retry.
      def run_later(input, context: {}, queue: nil, wait: nil, wait_until: nil, idempotency_key: nil, conversation: nil, metadata: {}, **options)
        raise ConfigurationError, "Anonymous agent classes cannot be enqueued with run_later" if name.nil? || name.empty?

        agent_instance = new(context: context)
        store = agent_instance.resolve_memory_store
        run_id = options[:run_id] || "run_#{SecureRandom.uuid}"
        conversation_id = case conversation
                          when Conversation::Context then conversation.id
                          when String then conversation
                          else "conv_#{SecureRandom.uuid}"
                          end

        if store
          existing = idempotency_key ? store.find_run_by_idempotency_key(idempotency_key) : nil
          if existing
            run_id = existing[:id]
            conversation_id = existing[:conversation_id]
          else
            store.create_conversation(id: conversation_id, agent_name: name, metadata: metadata)
            store.create_run(
              id: run_id,
              conversation_id: conversation_id,
              agent_name: name,
              model: agent_instance.resolved_model,
              provider: agent_instance.resolved_provider.to_s,
              status: :queued,
              idempotency_key: idempotency_key,
              metadata: metadata
            )
          end
        end

        job_options = options.merge(
          run_id: run_id,
          conversation_id: conversation_id,
          idempotency_key: idempotency_key,
          metadata: metadata
        ).compact

        job = Railigent::Jobs::AgentRunJob.set(queue: queue || Railigent.configuration.active_job_queue)
        job = job.set(wait: wait) if wait
        job = job.set(wait_until: wait_until) if wait_until
        job.perform_later(
          agent_class_name: name,
          input: input,
          context: context,
          options: job_options
        )
      end
    end

    attr_reader :context

    def initialize(context: {}, provider: nil, model: nil, provider_options: {})
      @context = context.is_a?(Hash) ? context.dup : {}
      @instance_provider = provider
      @instance_model = model
      @instance_provider_options = provider_options
    end

    def run(input, **options, &block)
      Execution::Engine.new(self).call(input, **options, &block)
    end

    def stream(input, **options, &block)
      raise ArgumentError, "stream requires a block" unless block_given?

      run(input, stream: true, **options, &block)
    end

    def resolved_provider
      @instance_provider || self.class.provider || Railigent.configuration.default_provider
    end

    def provider_options
      self.class.provider_options.merge(@instance_provider_options || {})
    end

    def resolved_model
      @instance_model || self.class.model || Railigent.configuration.default_model
    end

    def resolved_temperature
      val = self.class.temperature
      val.nil? ? Railigent.configuration.temperature : val
    end

    def resolved_max_tokens
      self.class.max_tokens || Railigent.configuration.max_tokens
    end

    def resolved_max_iterations
      self.class.max_iterations || Railigent.configuration.max_iterations
    end

    def resolved_max_tool_calls
      self.class.max_tool_calls || Railigent.configuration.max_tool_calls
    end

    def resolved_max_cost
      self.class.max_cost || Railigent.configuration.max_cost
    end

    def resolved_timeout
      self.class.timeout || Railigent.configuration.timeout
    end

    def resolve_instructions
      raw = self.class.instructions
      case raw
      when Proc
        instance_exec(&raw).to_s
      when Symbol
        send(raw).to_s
      when nil
        nil
      else
        raw.to_s
      end
    end

    def resolve_memory_store
      setting = self.class.memory
      setting = Railigent.configuration.persistence if setting.nil?
      return nil if setting == false || setting == :none || setting.nil?

      if defined?(Railigent::Memory)
        Railigent::Memory.resolve(setting)
      end
    end

    def resolved_tools
      @resolved_tools ||= begin
        if defined?(Railigent::Tool::Registry)
          self.class.declared_tools.each_with_object({}) do |entry, acc|
            definition = Railigent::Tool::Registry.build_definition(
              entry[:target],
              agent: self,
              options: entry[:options],
              block: entry[:block]
            )
            acc[definition.name] = definition
          end
        else
          {}
        end
      end
    end

    def tool_schemas
      resolved_tools.values.map(&:to_provider_schema)
    end

    def run_callbacks(type, **payload)
      Array(self.class.callbacks[type]).each do |handler|
        case handler
        when Proc
          if handler.arity.zero?
            instance_exec(&handler)
          else
            instance_exec(payload, &handler)
          end
        when Symbol, String
          method_obj = method(handler)
          if method_obj.arity.zero?
            send(handler)
          else
            send(handler, **payload)
          end
        end
      end
    end
  end
end
