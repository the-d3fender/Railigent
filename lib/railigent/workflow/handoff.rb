# frozen_string_literal: true

module Railigent
  module Workflow
    # Represents a control transfer from one workflow step/agent to another.
    class Handoff
      attr_reader :from, :to, :input, :reason, :timestamp

      def initialize(to:, from: nil, input: nil, reason: nil, timestamp: Time.now.utc)
        @from = from&.to_sym
        @to = to.to_sym
        @input = input
        @reason = reason
        @timestamp = timestamp
      end

      def to_h
        {
          from: from,
          to: to,
          reason: reason,
          timestamp: timestamp
        }.compact
      end
    end
  end
end
