# frozen_string_literal: true

module Railigent
  # Base error class for all Railigent exceptions.
  class Error < StandardError; end

  # Raised when Railigent configuration is invalid or incomplete.
  class ConfigurationError < Error; end

  # Provider-layer errors.
  class ProviderError < Error
    attr_reader :provider, :status, :code, :response_body

    def initialize(message = nil, provider: nil, status: nil, code: nil, response_body: nil)
      @provider = provider
      @status = status
      @code = code
      @response_body = response_body
      super(message)
    end
  end

  class AuthenticationError < ProviderError; end
  class RateLimitError < ProviderError
    attr_reader :retry_after

    def initialize(message = nil, retry_after: nil, **kwargs)
      @retry_after = retry_after
      super(message, **kwargs)
    end
  end
  class TimeoutError < ProviderError; end
  class NetworkError < ProviderError; end
  class InvalidResponseError < ProviderError; end
  class ProviderNotFoundError < ConfigurationError; end

  # Tool-layer errors.
  class ToolError < Error
    attr_reader :tool_name

    def initialize(message = nil, tool_name: nil)
      @tool_name = tool_name
      super(message)
    end
  end

  class ToolNotFoundError < ToolError; end
  class ToolValidationError < ToolError
    attr_reader :errors

    def initialize(message = nil, tool_name: nil, errors: [])
      @errors = errors
      super(message, tool_name: tool_name)
    end
  end
  class ToolPermissionError < ToolError; end
  class ToolApprovalRequiredError < ToolError; end
  class ToolApprovalDeniedError < ToolError; end
  class ToolTimeoutError < ToolError; end

  # Execution-layer errors.
  class ExecutionError < Error; end
  class MaxIterationsError < ExecutionError; end
  class MaxToolCallsError < ExecutionError; end
  class BudgetExceededError < ExecutionError; end
  class CancelledError < ExecutionError; end

  # Workflow-layer errors.
  class WorkflowError < Error
    attr_reader :step_name

    def initialize(message = nil, step_name: nil)
      @step_name = step_name
      super(message)
    end
  end

  # Persistence-layer errors.
  class PersistenceError < Error; end
end
