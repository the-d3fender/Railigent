# frozen_string_literal: true

module Railigent
  module Conversation
    # Immutable representation of a single message within a conversation.
    class Message
      ROLES = %i[system user assistant tool].freeze

      attr_reader :role, :content, :tool_calls, :tool_call_id, :name, :metadata, :created_at

      def initialize(role:, content: "", tool_calls: [], tool_call_id: nil, name: nil, metadata: {}, created_at: Time.now.utc)
        @role = role.to_sym
        unless ROLES.include?(@role)
          raise ArgumentError, "Invalid message role: #{role.inspect}. Expected one of #{ROLES.join(", ")}"
        end

        @content = content.to_s
        @tool_calls = Array(tool_calls)
        @tool_call_id = tool_call_id
        @name = name
        @metadata = metadata.is_a?(Hash) ? metadata.dup : {}
        @created_at = created_at
      end

      def to_provider_hash
        hash = { role: role, content: content }
        hash[:tool_calls] = tool_calls unless tool_calls.empty?
        hash[:tool_call_id] = tool_call_id if tool_call_id
        hash[:name] = name if name
        hash
      end

      def to_h
        to_provider_hash.merge(metadata: metadata, created_at: created_at)
      end
    end
  end
end
