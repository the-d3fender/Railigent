# frozen_string_literal: true

require "securerandom"

module Railigent
  module Conversation
    # Holds ordered messages and metadata for a stateless or persisted conversation.
    class Context
      attr_reader :id, :messages, :metadata

      def initialize(id: nil, messages: [], metadata: {})
        @id = id || "conv_#{SecureRandom.uuid}"
        @messages = []
        @metadata = metadata.is_a?(Hash) ? metadata.dup : {}
        Array(messages).each { |m| add_message(m) }
      end

      def add_message(message)
        msg = case message
              when Message then message
              when Hash
                Message.new(
                  role: message[:role] || message["role"],
                  content: message[:content] || message["content"] || "",
                  tool_calls: message[:tool_calls] || message["tool_calls"] || [],
                  tool_call_id: message[:tool_call_id] || message["tool_call_id"],
                  name: message[:name] || message["name"],
                  metadata: message[:metadata] || message["metadata"] || {}
                )
              else
                raise ArgumentError, "Unsupported message type: #{message.class}"
              end
        @messages << msg
        msg
      end

      def add_user(content, metadata: {})
        add_message(Message.new(role: :user, content: content, metadata: metadata))
      end

      def add_assistant(content, tool_calls: [], metadata: {})
        add_message(Message.new(role: :assistant, content: content, tool_calls: tool_calls, metadata: metadata))
      end

      def add_tool(tool_call_id:, name:, content:, metadata: {})
        add_message(Message.new(role: :tool, content: content, tool_call_id: tool_call_id, name: name, metadata: metadata))
      end

      def to_provider_messages
        @messages.map(&:to_provider_hash)
      end

      def size
        @messages.size
      end

      def empty?
        @messages.empty?
      end

      def last_message
        @messages.last
      end

      def fork(new_id: nil)
        self.class.new(id: new_id, messages: @messages.dup, metadata: @metadata.dup)
      end
    end
  end
end
