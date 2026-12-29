# frozen_string_literal: true

module Railigent
  module Workflow
    # Optional parallel execution extension for independent workflow branches.
    # Runs each branch concurrently in a Ruby thread, checks cooperative cancellation,
    # collects branch outputs safely, and records trace spans.
    class Parallel
      def self.run(branches:, context:, trace: nil, cancellation: nil, actor: nil, approval: nil, fail_fast: true)
        new(
          branches: branches,
          context: context,
          trace: trace,
          cancellation: cancellation,
          actor: actor,
          approval: approval,
          fail_fast: fail_fast
        ).call
      end

      def initialize(branches:, context:, trace: nil, cancellation: nil, actor: nil, approval: nil, fail_fast: true)
        @branches = branches
        @context = context
        @trace = trace
        @cancellation = cancellation || Execution::CancellationToken.new
        @actor = actor
        @approval = approval
        @fail_fast = fail_fast
      end

      def call
        results = {}
        errors = {}
        mutex = Mutex.new

        threads = @branches.map do |branch_name, target|
          Thread.new do
            @cancellation.check!
            started_at = Time.now.utc
            t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)

            begin
              output = execute_branch(target)
              duration = Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0
              usage = output.is_a?(Execution::Response) ? output.usage : nil

              mutex.synchronize { results[branch_name.to_sym] = output }
              @trace&.add_span(
                step_name: branch_name.to_sym,
                agent_name: target.is_a?(Class) ? target.name : "callable",
                status: :completed,
                duration: duration,
                usage: usage,
                started_at: started_at,
                finished_at: Time.now.utc
              )
            rescue StandardError => e
              duration = Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0
              mutex.synchronize { errors[branch_name.to_sym] = e }
              @trace&.add_span(
                step_name: branch_name.to_sym,
                agent_name: target.is_a?(Class) ? target.name : "callable",
                status: :failed,
                duration: duration,
                error: "#{e.class.name}: #{e.message}",
                started_at: started_at,
                finished_at: Time.now.utc
              )
              @cancellation.cancel!(reason: "Parallel branch #{branch_name} failed") if @fail_fast
            end
          end
        end

        threads.each(&:join)

        if !errors.empty? && @fail_fast
          first_branch, first_error = errors.first
          raise WorkflowError.new(
            "Parallel branch '#{first_branch}' failed: #{first_error.message}",
            step_name: first_branch
          )
        end

        { results: results, errors: errors }
      end

      private

      def execute_branch(target)
        input = @context.last_output
        if target.is_a?(Class) && target <= Railigent::Agent
          target.run(
            input,
            context: @context.data,
            cancellation: @cancellation,
            actor: @actor,
            approval: @approval
          )
        elsif target.respond_to?(:call)
          target.call(@context)
        else
          raise WorkflowError, "Unsupported parallel branch target: #{target.inspect}"
        end
      end
    end
  end
end
