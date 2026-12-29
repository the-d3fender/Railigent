# frozen_string_literal: true

module Railigent
  module Execution
    # Thread-safe cooperative cancellation token for agent runs and workflows.
    class CancellationToken
      def initialize
        @mutex = Mutex.new
        @cancelled = false
        @reason = nil
      end

      def cancel!(reason: "Execution cancelled")
        @mutex.synchronize do
          @cancelled = true
          @reason = reason.to_s
        end
        self
      end

      def cancelled?
        @mutex.synchronize { @cancelled }
      end

      def reason
        @mutex.synchronize { @reason }
      end

      def check!
        return unless cancelled?

        raise CancelledError, reason || "Execution cancelled"
      end
    end
  end
end
