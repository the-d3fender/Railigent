# frozen_string_literal: true

require "json"
require "securerandom"

module Railigent
  module Execution
    # Executes the agentic loop: prompt assembly, provider requests, tool execution,
    # lifecycle hooks, budgets, cancellation, optional persistence, and instrumentation.
    class Engine
      def initialize(agent)
        @agent = agent
      end

      def call(
        input,
        conversation: nil,
        stream: false,
        cancellation: nil,
        actor: nil,
        approval: nil,
        metadata: {},
        store: nil,
        run_id: nil,
        idempotency_key: nil,
        raise_on_error: true,
        &stream_block
      )
        started_at = monotonic_now
        run_id ||= "run_#{SecureRandom.uuid}"
        cancellation ||= CancellationToken.new
        resolved_store = store || @agent.resolve_memory_store
        conv = resolve_conversation(conversation, resolved_store, metadata)
        provider_instance = Providers.resolve(@agent.resolved_provider, config: @agent.provider_options)
        model_name = @agent.resolved_model
        budget = build_budget

        total_usage = Usage.new
        tool_results = []
        audit_events = []
        iterations = 0
        tool_call_count = 0
        final_content = ""

        run_record = create_run_record(
          resolved_store,
          run_id: run_id,
          conversation: conv,
          model: model_name,
          provider: provider_instance.provider_name,
          idempotency_key: idempotency_key,
          metadata: metadata
        )

        Instrumentation.instrument(
          "agent.run",
          agent: @agent.class.name,
          run_id: run_id,
          conversation_id: conv.id,
          provider: provider_instance.provider_name,
          model: model_name,
          input: input
        ) do |event_payload|
          @agent.run_callbacks(:before_run, input: input, conversation: conv, run_id: run_id)

          user_msg = conv.add_user(input, metadata: { run_id: run_id })
          persist_message(resolved_store, conv, user_msg)

          system_prompt = @agent.resolve_instructions
          tool_schemas = @agent.tool_schemas

          loop do
            iterations += 1
            cancellation.check!
            budget.check_deadline!
            budget.check_iteration!(iterations)

            @agent.run_callbacks(:before_iteration, iteration: iterations, conversation: conv, run_id: run_id)

            provider_response = call_provider(
              provider_instance: provider_instance,
              model: model_name,
              system: system_prompt,
              messages: conv.to_provider_messages,
              tools: tool_schemas,
              stream: stream && !stream_block.nil?,
              &stream_block
            )

            total_usage += provider_response.usage
            budget.check_usage!(total_usage)

            assistant_msg = conv.add_assistant(
              provider_response.content,
              tool_calls: provider_response.tool_calls,
              metadata: { run_id: run_id, iteration: iterations }
            )
            persist_message(resolved_store, conv, assistant_msg)

            @agent.run_callbacks(
              :after_iteration,
              iteration: iterations,
              provider_response: provider_response,
              conversation: conv,
              run_id: run_id
            )

            if provider_response.tool_calls?
              provider_response.tool_calls.each do |tool_call|
                cancellation.check!
                budget.check_deadline!
                tool_call_count += 1
                budget.check_tool_calls!(tool_call_count)

                result, audit = execute_tool_call(
                  tool_call: tool_call,
                  actor: actor,
                  approval: approval,
                  budget: budget,
                  run_id: run_id,
                  store: resolved_store
                )

                tool_results << result
                audit_events << audit if audit

                tool_msg = conv.add_tool(
                  tool_call_id: tool_call[:id],
                  name: tool_call[:name],
                  content: serialize_tool_output(result),
                  metadata: { run_id: run_id, success: result.success? }
                )
                persist_message(resolved_store, conv, tool_msg)
              end
            else
              final_content = provider_response.content
              break
            end
          end

          duration = monotonic_now - started_at
          response = Response.new(
            content: final_content,
            status: :completed,
            messages: conv.messages.dup,
            tool_results: tool_results,
            audit_events: audit_events,
            usage: total_usage,
            iterations: iterations,
            duration: duration,
            model: model_name,
            provider: provider_instance.provider_name,
            run_id: run_id,
            conversation_id: conv.id,
            metadata: metadata
          )

          update_run_record(resolved_store, run_record, status: :completed, response: response)
          event_payload[:status] = :completed
          event_payload[:iterations] = iterations
          event_payload[:usage] = total_usage.to_h
          event_payload[:duration] = duration

          @agent.run_callbacks(:after_run, response: response, conversation: conv, run_id: run_id)
          response
        end
      rescue CancelledError => e
        duration = monotonic_now - started_at
        response = build_error_response(
          status: :cancelled, error: e, conv: conv, tool_results: tool_results,
          audit_events: audit_events, usage: total_usage, iterations: iterations,
          duration: duration, model: model_name, provider: provider_instance&.provider_name,
          run_id: run_id, metadata: metadata
        )
        update_run_record(resolved_store, run_record, status: :cancelled, response: response, error: e)
        @agent.run_callbacks(:on_error, error: e, response: response, run_id: run_id)
        raise if raise_on_error

        response
      rescue StandardError => e
        duration = monotonic_now - started_at
        response = build_error_response(
          status: :failed, error: e, conv: conv, tool_results: tool_results,
          audit_events: audit_events, usage: total_usage, iterations: iterations,
          duration: duration, model: model_name, provider: provider_instance&.provider_name,
          run_id: run_id, metadata: metadata
        )
        update_run_record(resolved_store, run_record, status: :failed, response: response, error: e)
        @agent.run_callbacks(:on_error, error: e, response: response, run_id: run_id)
        raise if raise_on_error

        response
      end

      private

      def build_budget
        Budget.new(
          max_iterations: @agent.resolved_max_iterations,
          max_tool_calls: @agent.resolved_max_tool_calls,
          max_tokens: @agent.resolved_max_tokens,
          max_cost: @agent.resolved_max_cost,
          timeout: @agent.resolved_timeout
        )
      end

      def call_provider(provider_instance:, model:, system:, messages:, tools:, stream:, &stream_block)
        Instrumentation.instrument(
          "provider.request",
          provider: provider_instance.provider_name,
          model: model,
          stream: stream,
          messages: messages,
          system: system
        ) do |payload|
          started = monotonic_now
          wrapped_stream = if stream && stream_block
                             lambda do |chunk|
                               Instrumentation.instrument(
                                 "provider.stream_chunk",
                                 provider: provider_instance.provider_name,
                                 model: model,
                                 chunk_type: chunk.type
                               ) { stream_block.call(chunk) }
                             end
                           end

          response = provider_instance.chat(
            messages: messages,
            model: model,
            tools: tools,
            system: system,
            temperature: @agent.resolved_temperature,
            max_tokens: @agent.resolved_max_tokens,
            stream: stream,
            &wrapped_stream
          )

          payload[:latency] = monotonic_now - started
          payload[:input_tokens] = response.usage.input_tokens
          payload[:output_tokens] = response.usage.output_tokens
          payload[:total_tokens] = response.usage.total_tokens
          payload[:estimated_cost] = response.usage.estimated_cost
          payload[:tool_calls_count] = response.tool_calls.size
          response
        end
      end

      def execute_tool_call(tool_call:, actor:, approval:, budget:, run_id:, store:)
        unless defined?(Railigent::Tool::Executor)
          raise ToolNotFoundError.new(
            "Tool execution requested for '#{tool_call[:name]}', but no tools are configured.",
            tool_name: tool_call[:name]
          )
        end

        executor = Railigent::Tool::Executor.new(
          agent: @agent,
          actor: actor,
          approval_handler: approval,
          remaining_budget_seconds: budget.remaining_seconds
        )
        result, audit = executor.execute(tool_call)
        persist_tool_execution(store, run_id, tool_call, result, audit)
        [result, audit]
      end

      def serialize_tool_output(result)
        payload = if result.success?
                    { ok: true, output: result.output }
                  else
                    { ok: false, error: result.error }
                  end
        JSON.generate(payload)
      end

      def resolve_conversation(conversation, store, metadata)
        case conversation
        when Conversation::Context
          if store && !store.find_conversation(conversation.id)
            store.create_conversation(id: conversation.id, agent_name: @agent.class.name, metadata: conversation.metadata)
          end
          conversation
        when String
          loaded = store&.find_conversation(conversation)
          return loaded if loaded

          ctx = Conversation::Context.new(id: conversation, metadata: metadata)
          store&.create_conversation(id: ctx.id, agent_name: @agent.class.name, metadata: metadata)
          ctx
        when nil
          ctx = Conversation::Context.new(metadata: metadata)
          store&.create_conversation(id: ctx.id, agent_name: @agent.class.name, metadata: metadata)
          ctx
        else
          raise ArgumentError, "Unsupported conversation argument: #{conversation.class}"
        end
      end

      def create_run_record(store, run_id:, conversation:, model:, provider:, idempotency_key:, metadata:)
        return nil unless store

        existing = store.find_run(run_id) || (idempotency_key ? store.find_run_by_idempotency_key(idempotency_key) : nil)
        if existing
          store.update_run(
            existing[:id],
            status: :running,
            error_class: nil,
            error_message: nil,
            metadata: (existing[:metadata] || {}).merge(metadata || {})
          )
        else
          store.create_run(
            id: run_id,
            conversation_id: conversation.id,
            agent_name: @agent.class.name,
            model: model,
            provider: provider.to_s,
            status: :running,
            idempotency_key: idempotency_key,
            metadata: metadata
          )
        end
      end

      def update_run_record(store, record, status:, response:, error: nil)
        return unless store && record

        store.update_run(
          response.run_id,
          status: status,
          iterations: response.iterations,
          input_tokens: response.usage.input_tokens,
          output_tokens: response.usage.output_tokens,
          estimated_cost: response.usage.estimated_cost,
          duration: response.duration,
          output: response.content,
          error_class: error&.class&.name,
          error_message: error ? Instrumentation::Sanitizer.sanitize_string(error.message) : nil
        )
      end

      def persist_message(store, conversation, message)
        return unless store

        store.append_message(conversation_id: conversation.id, message: message)
      end

      def persist_tool_execution(store, run_id, tool_call, result, audit)
        return unless store

        store.record_tool_execution(
          run_id: run_id,
          tool_call_id: tool_call[:id],
          tool_name: tool_call[:name],
          arguments: Instrumentation::Sanitizer.sanitize_hash(tool_call[:arguments] || {}),
          output: result.output,
          status: result.success? ? :completed : :failed,
          approved: audit&.approved,
          duration_ms: (result.duration * 1000.0).round(2),
          error_message: result.error
        )
      end

      def build_error_response(status:, error:, conv:, tool_results:, audit_events:, usage:, iterations:, duration:, model:, provider:, run_id:, metadata:)
        Response.new(
          content: "",
          status: status,
          messages: conv ? conv.messages.dup : [],
          tool_results: tool_results,
          audit_events: audit_events,
          usage: usage,
          iterations: iterations,
          duration: duration,
          model: model,
          provider: provider,
          run_id: run_id,
          conversation_id: conv&.id,
          error: error,
          metadata: metadata
        )
      end

      def monotonic_now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end
  end
end
