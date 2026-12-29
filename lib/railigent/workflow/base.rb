# frozen_string_literal: true

module Railigent
  module Workflow
    # Base class for defining multi-agent workflows.
    #
    #   class SupportWorkflow < Railigent::Workflow::Base
    #     step :triage, agent: TriageAgent
    #     handoff from: :triage, to: :billing, when: ->(res, _ctx) { res.content.include?("BILLING") }
    #     step :billing, agent: BillingAgent
    #     step :summarize, agent: SummaryAgent
    #   end
    class Base
      StepDefinition = Struct.new(
        :name,
        :kind,
        :agent,
        :branches,
        :input_proc,
        :if_cond,
        :unless_cond,
        :on_error,
        :fallback,
        :retries,
        :fail_fast,
        :block,
        keyword_init: true
      )

      HandoffRule = Struct.new(:from, :to, :condition, :input_proc, keyword_init: true)

      class << self
        def inherited(subclass)
          super
          subclass.instance_variable_set(:@steps, steps.dup)
          subclass.instance_variable_set(:@handoff_rules, handoff_rules.dup)
          subclass.instance_variable_set(:@max_handoffs, @max_handoffs)
        end

        def steps
          @steps ||= []
        end

        def handoff_rules
          @handoff_rules ||= []
        end

        def max_handoffs(value = :__unset__)
          value == :__unset__ ? (@max_handoffs || 10) : (@max_handoffs = value)
        end

        def step(name, agent: nil, input: nil, if: nil, unless: nil, on_error: :halt, fallback: nil, retries: 0, &block)
          if_cond = binding.local_variable_get(:if)
          unless_cond = binding.local_variable_get(:unless)

          unless agent || block_given?
            raise ConfigurationError, "Workflow step :#{name} requires either an agent: or a block"
          end

          steps << StepDefinition.new(
            name: name.to_sym,
            kind: :step,
            agent: agent,
            input_proc: input,
            if_cond: if_cond,
            unless_cond: unless_cond,
            on_error: on_error.to_sym,
            fallback: fallback,
            retries: retries.to_i,
            block: block
          )
        end

        def parallel(name, branches:, if: nil, unless: nil, on_error: :halt, fail_fast: true)
          if_cond = binding.local_variable_get(:if)
          unless_cond = binding.local_variable_get(:unless)

          steps << StepDefinition.new(
            name: name.to_sym,
            kind: :parallel,
            branches: branches,
            if_cond: if_cond,
            unless_cond: unless_cond,
            on_error: on_error.to_sym,
            fail_fast: fail_fast
          )
        end

        def handoff(from:, to:, when: nil, input: nil)
          condition = binding.local_variable_get(:when)
          handoff_rules << HandoffRule.new(
            from: from.to_sym,
            to: to.to_sym,
            condition: condition,
            input_proc: input
          )
        end

        def run(input, context: {}, cancellation: nil, actor: nil, approval: nil, raise_on_error: true)
          new.run(
            input,
            context: context,
            cancellation: cancellation,
            actor: actor,
            approval: approval,
            raise_on_error: raise_on_error
          )
        end
      end

      def run(input, context: {}, cancellation: nil, actor: nil, approval: nil, raise_on_error: true)
        started_at = monotonic_now
        ctx = context.is_a?(Context) ? context : Context.new(initial_input: input, data: context)
        trace = Trace.new(workflow_name: self.class.name || "AnonymousWorkflow")
        cancellation ||= Execution::CancellationToken.new
        step_list = self.class.steps
        step_index_map = step_list.each_with_index.to_h { |s, i| [s.name, i] }
        handoff_count = 0
        pending_input = nil

        Instrumentation.instrument("workflow.run", workflow: self.class.name, steps_count: step_list.size) do |payload|
          idx = 0
          while idx < step_list.size
            cancellation.check!
            step_def = step_list[idx]

            unless should_execute?(step_def, ctx)
              trace.add_span(
                step_name: step_def.name,
                agent_name: step_def.agent&.name,
                status: :skipped,
                duration: 0.0,
                started_at: Time.now.utc,
                finished_at: Time.now.utc
              )
              idx += 1
              next
            end

            step_started_at = Time.now.utc
            step_t0 = monotonic_now

            begin
              step_result = Instrumentation.instrument(
                "workflow.step",
                workflow: self.class.name,
                step: step_def.name,
                agent: step_def.agent&.name
              ) do
                execute_step_with_retries(
                  step_def: step_def,
                  ctx: ctx,
                  trace: trace,
                  override_input: pending_input,
                  cancellation: cancellation,
                  actor: actor,
                  approval: approval
                )
              end
              pending_input = nil

              # Dynamic handoff returned directly by a step block
              if step_result.is_a?(Handoff)
                handoff = Handoff.new(
                  from: step_def.name,
                  to: step_result.to,
                  input: step_result.input,
                  reason: step_result.reason
                )
                target_idx = resolve_handoff_target!(step_index_map, handoff)
                handoff_count += 1
                check_handoff_limit!(handoff_count)
                ctx.record_handoff(handoff)
                trace.add_handoff(handoff)
                trace.add_span(
                  step_name: step_def.name,
                  agent_name: step_def.agent&.name,
                  status: :handed_off,
                  duration: monotonic_now - step_t0,
                  handoff_to: handoff.to,
                  started_at: step_started_at,
                  finished_at: Time.now.utc
                )
                pending_input = handoff.input
                idx = target_idx
                next
              end

              ctx.record_result(step_def.name, step_result)

              # Declarative handoff rules evaluated after step completion
              matched_handoff = evaluate_handoff_rules(step_def.name, step_result, ctx)
              usage = step_result.is_a?(Execution::Response) ? step_result.usage : nil

              if matched_handoff
                target_idx = resolve_handoff_target!(step_index_map, matched_handoff)
                handoff_count += 1
                check_handoff_limit!(handoff_count)
                ctx.record_handoff(matched_handoff)
                trace.add_handoff(matched_handoff)
                trace.add_span(
                  step_name: step_def.name,
                  agent_name: step_def.agent&.name,
                  status: :handed_off,
                  duration: monotonic_now - step_t0,
                  usage: usage,
                  handoff_to: matched_handoff.to,
                  started_at: step_started_at,
                  finished_at: Time.now.utc
                )
                pending_input = matched_handoff.input
                idx = target_idx
                next
              end

              trace.add_span(
                step_name: step_def.name,
                agent_name: step_def.agent&.name,
                status: :completed,
                duration: monotonic_now - step_t0,
                usage: usage,
                started_at: step_started_at,
                finished_at: Time.now.utc
              )
              idx += 1
            rescue StandardError => e
              step_duration = monotonic_now - step_t0
              handled = handle_step_error(
                step_def: step_def,
                error: e,
                ctx: ctx,
                cancellation: cancellation,
                actor: actor,
                approval: approval
              )

              if handled[:action] == :fallback
                fallback_res = handled[:result]
                ctx.record_result(step_def.name, fallback_res)
                trace.add_span(
                  step_name: step_def.name,
                  agent_name: step_def.agent&.name,
                  status: :fallback,
                  duration: step_duration,
                  usage: fallback_res.is_a?(Execution::Response) ? fallback_res.usage : nil,
                  error: "#{e.class.name}: #{e.message}",
                  started_at: step_started_at,
                  finished_at: Time.now.utc
                )
                idx += 1
              elsif handled[:action] == :continue
                trace.add_span(
                  step_name: step_def.name,
                  agent_name: step_def.agent&.name,
                  status: :failed,
                  duration: step_duration,
                  error: "#{e.class.name}: #{e.message}",
                  started_at: step_started_at,
                  finished_at: Time.now.utc
                )
                idx += 1
              else
                trace.add_span(
                  step_name: step_def.name,
                  agent_name: step_def.agent&.name,
                  status: :failed,
                  duration: step_duration,
                  error: "#{e.class.name}: #{e.message}",
                  started_at: step_started_at,
                  finished_at: Time.now.utc
                )
                raise
              end
            end
          end

          duration = monotonic_now - started_at
          payload[:status] = :completed
          payload[:duration] = duration

          Result.new(
            status: :completed,
            output: ctx.last_output,
            context: ctx,
            trace: trace,
            usage: trace.total_usage,
            duration: duration
          )
        end
      rescue StandardError => e
        raise if raise_on_error

        Result.new(
          status: :failed,
          output: ctx.last_output,
          context: ctx,
          trace: trace,
          usage: trace.total_usage,
          duration: monotonic_now - started_at,
          error: e
        )
      end

      private

      def should_execute?(step_def, ctx)
        if step_def.if_cond
          return false unless evaluate_condition(step_def.if_cond, ctx)
        end

        if step_def.unless_cond
          return false if evaluate_condition(step_def.unless_cond, ctx)
        end

        true
      end

      def evaluate_condition(cond, ctx)
        case cond
        when Proc then cond.arity.zero? ? cond.call : cond.call(ctx)
        when Symbol then send(cond, ctx)
        else !!cond
        end
      end

      def execute_step_with_retries(step_def:, ctx:, trace:, override_input:, cancellation:, actor:, approval:)
        attempts = 0
        begin
          attempts += 1
          execute_step(
            step_def: step_def,
            ctx: ctx,
            trace: trace,
            override_input: override_input,
            cancellation: cancellation,
            actor: actor,
            approval: approval
          )
        rescue CancelledError
          raise
        rescue StandardError
          retry if attempts <= step_def.retries
          raise
        end
      end

      def execute_step(step_def:, ctx:, trace:, override_input:, cancellation:, actor:, approval:)
        if step_def.kind == :parallel
          outcome = Parallel.run(
            branches: step_def.branches,
            context: ctx,
            trace: trace,
            cancellation: cancellation,
            actor: actor,
            approval: approval,
            fail_fast: step_def.fail_fast
          )
          return outcome[:results]
        end

        step_input = if !override_input.nil?
                       override_input
                     elsif step_def.input_proc.respond_to?(:call)
                       step_def.input_proc.call(ctx)
                     elsif !step_def.input_proc.nil?
                       step_def.input_proc
                     else
                       ctx.last_output
                     end

        if step_def.block
          step_def.block.call(ctx, step_input)
        else
          step_def.agent.run(
            step_input.to_s,
            context: ctx.data,
            cancellation: cancellation,
            actor: actor,
            approval: approval
          )
        end
      end

      def evaluate_handoff_rules(step_name, step_result, ctx)
        self.class.handoff_rules.each do |rule|
          next unless rule.from == step_name

          matched = if rule.condition.nil?
                      true
                    elsif rule.condition.arity == 1
                      rule.condition.call(step_result)
                    else
                      rule.condition.call(step_result, ctx)
                    end
          next unless matched

          handoff_input = rule.input_proc&.call(step_result, ctx)
          return Handoff.new(from: step_name, to: rule.to, input: handoff_input, reason: "Matched handoff rule")
        end
        nil
      end

      def resolve_handoff_target!(step_index_map, handoff)
        target_idx = step_index_map[handoff.to]
        unless target_idx
          raise WorkflowError.new("Handoff target step :#{handoff.to} does not exist", step_name: handoff.from)
        end

        target_idx
      end

      def check_handoff_limit!(count)
        limit = self.class.max_handoffs
        return unless count > limit

        raise WorkflowError, "Workflow exceeded maximum handoffs limit (#{limit})"
      end

      def handle_step_error(step_def:, error:, ctx:, cancellation:, actor:, approval:)
        return { action: :halt } if error.is_a?(CancelledError)

        case step_def.on_error
        when :continue
          { action: :continue }
        when :fallback
          if step_def.fallback.is_a?(Class) && step_def.fallback <= Railigent::Agent
            res = step_def.fallback.run(
              ctx.last_output.to_s,
              context: ctx.data,
              cancellation: cancellation,
              actor: actor,
              approval: approval
            )
            { action: :fallback, result: res }
          elsif step_def.fallback.respond_to?(:call)
            { action: :fallback, result: step_def.fallback.call(error, ctx) }
          else
            { action: :halt }
          end
        else
          { action: :halt }
        end
      end

      def monotonic_now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end
  end
end
