# frozen_string_literal: true

require "active_job"

module Railigent
  module Jobs
    # Active Job worker for asynchronous Railigent agent execution.
    # Supports retries for transient provider errors, idempotency keys,
    # execution state tracking, and safe recovery from interrupted runs.
    class AgentRunJob < ::ActiveJob::Base
      queue_as { Railigent.configuration.active_job_queue }

      retry_on Railigent::RateLimitError, wait: :polynomially_longer, attempts: 5
      retry_on Railigent::NetworkError, wait: :polynomially_longer, attempts: 3
      retry_on Railigent::TimeoutError, wait: :polynomially_longer, attempts: 3

      discard_on Railigent::ConfigurationError
      discard_on Railigent::AuthenticationError
      discard_on Railigent::CancelledError

      def perform(agent_class_name:, input:, context: {}, options: {})
        agent_class = resolve_agent_class!(agent_class_name)
        opts = symbolize_keys(options)
        ctx = symbolize_keys(context)

        agent = agent_class.new(
          context: ctx,
          provider: opts[:provider],
          model: opts[:model]
        )

        store = agent.resolve_memory_store
        idempotency_key = opts[:idempotency_key]
        run_id = opts[:run_id]
        conversation_id = opts[:conversation_id]

        # Idempotency check & interrupted-run recovery
        if store
          existing = (idempotency_key && store.find_run_by_idempotency_key(idempotency_key)) ||
                     (run_id && store.find_run(run_id))

          if existing
            if existing[:status] == :completed
              return Execution::Response.new(
                content: existing[:output].to_s,
                status: :completed,
                usage: Execution::Usage.new(
                  input_tokens: existing[:input_tokens].to_i,
                  output_tokens: existing[:output_tokens].to_i,
                  estimated_cost: existing[:estimated_cost]
                ),
                iterations: existing[:iterations].to_i,
                duration: existing[:duration].to_f,
                model: existing[:model],
                provider: existing[:provider]&.to_sym,
                run_id: existing[:id],
                conversation_id: existing[:conversation_id],
                metadata: (existing[:metadata] || {}).merge(idempotent_replay: true)
              )
            end

            # Recover interrupted (:running / :failed / :queued) run by reusing its run_id & conversation_id
            run_id = existing[:id]
            conversation_id ||= existing[:conversation_id]
            attempts = (existing.dig(:metadata, "recovery_attempts") || existing.dig(:metadata, :recovery_attempts) || 0).to_i + 1
            recovered_metadata = (opts[:metadata] || {}).merge("recovery_attempts" => attempts)
            store.update_run(run_id, status: :running, metadata: (existing[:metadata] || {}).merge(recovered_metadata))
          end
        end

        agent.run(
          input,
          conversation: conversation_id,
          run_id: run_id,
          idempotency_key: idempotency_key,
          metadata: opts[:metadata] || {},
          store: store
        )
      end

      private

      def resolve_agent_class!(class_name)
        klass = Object.const_get(class_name.to_s)
        unless klass.is_a?(Class) && klass < Railigent::Agent
          raise ConfigurationError, "#{class_name} is not a valid Railigent::Agent subclass"
        end

        klass
      rescue NameError
        raise ConfigurationError, "Unknown agent class: #{class_name}"
      end

      def symbolize_keys(hash)
        return {} unless hash.is_a?(Hash)

        hash.transform_keys(&:to_sym)
      end
    end
  end
end
