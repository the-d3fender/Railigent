# frozen_string_literal: true

require "timeout"

module Railigent
  module Tool
    # Secure execution boundary for tool calls.
    # Enforces allowlist resolution, JSON Schema validation, explicit authorization,
    # human-in-the-loop approval for sensitive tools, timeouts, structured results,
    # audit events, and ActiveSupport::Notifications instrumentation.
    class Executor
      def initialize(agent:, actor: nil, approval_handler: nil, remaining_budget_seconds: nil)
        @agent = agent
        @actor = actor
        @approval_handler = approval_handler
        @remaining_budget_seconds = remaining_budget_seconds
        @validator = SchemaValidator.new
      end

      def execute(tool_call)
        tool_name = tool_call[:name].to_s
        tool_call_id = tool_call[:id]
        arguments = tool_call[:arguments] || {}
        started_at = monotonic_now
        approved = nil

        definition = @agent.resolved_tools[tool_name]
        unless definition
          raise ToolNotFoundError.new(
            "Tool '#{tool_name}' is not permitted on #{@agent.class.name}",
            tool_name: tool_name
          )
        end

        # 1. Strict JSON Schema parameter validation
        @validator.validate!(definition.schema, arguments, tool_name: tool_name)

        # 2. Explicit authorization check
        authorize!(definition, arguments)

        # 3. Human approval boundary for sensitive actions
        if definition.requires_approval?(arguments: arguments, actor: @actor, context: @agent.context)
          approved = request_approval!(definition, arguments)
        end

        # 4. Callbacks + timeout-bounded execution + instrumentation
        run_before_hooks(definition, arguments)

        output = Instrumentation.instrument(
          "tool.execute",
          agent: @agent.class.name,
          tool: tool_name,
          tool_call_id: tool_call_id,
          arguments: arguments
        ) do |payload|
          effective_timeout = compute_timeout(definition.timeout)
          res = execute_with_timeout(effective_timeout, tool_name) do
            definition.invoke(arguments: arguments, agent: @agent, actor: @actor)
          end
          payload[:duration] = monotonic_now - started_at
          payload[:status] = :completed
          res
        end

        duration = monotonic_now - started_at
        result = Result.new(
          tool_call_id: tool_call_id,
          name: tool_name,
          success: true,
          output: output,
          duration: duration
        )
        audit = emit_audit(
          tool_name: tool_name,
          tool_call_id: tool_call_id,
          arguments: arguments,
          status: :completed,
          approved: approved,
          duration: duration
        )
        run_after_hooks(definition, result)
        [result, audit]
      rescue ToolNotFoundError, ToolValidationError, ToolPermissionError, ToolApprovalRequiredError, ToolApprovalDeniedError => e
        duration = monotonic_now - started_at
        emit_audit(
          tool_name: tool_name,
          tool_call_id: tool_call_id,
          arguments: arguments,
          status: audit_status_for(e),
          approved: approved,
          duration: duration,
          error: e.message
        )
        raise
      rescue ToolTimeoutError => e
        duration = monotonic_now - started_at
        result = Result.new(
          tool_call_id: tool_call_id,
          name: tool_name,
          success: false,
          error: e.message,
          duration: duration
        )
        audit = emit_audit(
          tool_name: tool_name,
          tool_call_id: tool_call_id,
          arguments: arguments,
          status: :timeout,
          approved: approved,
          duration: duration,
          error: e.message
        )
        run_after_hooks(definition, result) if definition
        [result, audit]
      rescue StandardError => e
        duration = monotonic_now - started_at
        sanitized_message = Instrumentation::Sanitizer.sanitize_string("#{e.class.name}: #{e.message}")
        result = Result.new(
          tool_call_id: tool_call_id,
          name: tool_name,
          success: false,
          error: sanitized_message,
          duration: duration
        )
        audit = emit_audit(
          tool_name: tool_name,
          tool_call_id: tool_call_id,
          arguments: arguments,
          status: :failed,
          approved: approved,
          duration: duration,
          error: sanitized_message
        )
        run_after_hooks(definition, result) if definition
        [result, audit]
      end

      private

      def authorize!(definition, arguments)
        unless definition.authorize_instance?(arguments: arguments, agent: @agent, actor: @actor)
          raise ToolPermissionError.new(
            "Actor is not authorized to execute tool '#{definition.name}'",
            tool_name: definition.name
          )
        end

        global_handler = Railigent.configuration.authorization_handler
        if global_handler
          allowed = global_handler.call(
            tool: definition,
            arguments: arguments,
            actor: @actor,
            agent: @agent
          )
          unless allowed
            raise ToolPermissionError.new(
              "Authorization denied for tool '#{definition.name}'",
              tool_name: definition.name
            )
          end
          return true
        end

        return true unless definition.permission

        permitted = actor_has_permission?(@actor, definition.permission)
        unless permitted
          raise ToolPermissionError.new(
            "Missing required permission '#{definition.permission}' for tool '#{definition.name}'",
            tool_name: definition.name
          )
        end

        true
      end

      def actor_has_permission?(actor, permission)
        return false if actor.nil?
        return actor.can?(permission) if actor.respond_to?(:can?)
        return actor.allowed_to?(permission) if actor.respond_to?(:allowed_to?)

        if actor.respond_to?(:permissions)
          perms = Array(actor.permissions)
          return perms.include?(permission) || perms.include?(permission.to_s) || perms.include?(permission.to_sym)
        end

        false
      end

      def request_approval!(definition, arguments)
        handler = @approval_handler || Railigent.configuration.approval_handler
        unless handler
          raise ToolApprovalRequiredError.new(
            "Tool '#{definition.name}' requires human approval, but no approval_handler is configured",
            tool_name: definition.name
          )
        end

        decision = handler.call(
          tool: definition,
          arguments: arguments,
          actor: @actor,
          agent: @agent
        )

        unless decision == true || decision == :approved
          raise ToolApprovalDeniedError.new(
            "Human approval denied for tool '#{definition.name}'",
            tool_name: definition.name
          )
        end

        true
      end

      def compute_timeout(tool_timeout)
        candidates = [tool_timeout, @remaining_budget_seconds].compact.select(&:positive?)
        candidates.min
      end

      def execute_with_timeout(seconds, tool_name, &block)
        return yield unless seconds

        Timeout.timeout(seconds, ToolTimeoutError, "Tool '#{tool_name}' timed out after #{seconds}s", &block)
      end

      def run_before_hooks(definition, arguments)
        @agent.run_callbacks(:before_tool_call, tool: definition, arguments: arguments)
        Railigent.configuration.before_tool_call&.call(tool: definition, arguments: arguments, actor: @actor, agent: @agent)
      end

      def run_after_hooks(definition, result)
        @agent.run_callbacks(:after_tool_call, tool: definition, result: result)
        Railigent.configuration.after_tool_call&.call(tool: definition, result: result, actor: @actor, agent: @agent)
      end

      def emit_audit(tool_name:, tool_call_id:, arguments:, status:, approved: nil, duration: 0.0, error: nil)
        audit = AuditEvent.new(
          tool_name: tool_name,
          tool_call_id: tool_call_id,
          arguments: arguments,
          actor: @actor,
          status: status,
          approved: approved,
          duration: duration,
          error: error
        )
        Instrumentation.instrument("tool.audit", audit.to_h) { audit }
      end

      def audit_status_for(error)
        case error
        when ToolValidationError then :validation_failed
        when ToolPermissionError then :permission_denied
        when ToolApprovalRequiredError then :approval_required
        when ToolApprovalDeniedError then :approval_denied
        else :blocked
        end
      end

      def monotonic_now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end
  end
end
