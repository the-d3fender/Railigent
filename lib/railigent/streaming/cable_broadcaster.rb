# frozen_string_literal: true

module Railigent
  module Streaming
    # Broadcasts provider-neutral StreamChunks over Action Cable.
    class CableBroadcaster
      def initialize(stream_name:, server: nil)
        @stream_name = stream_name
        @server = server
      end

      def call(chunk)
        broadcaster = @server || (defined?(::ActionCable) ? ::ActionCable.server : nil)
        unless broadcaster
          raise ConfigurationError, "ActionCable is not available. Pass server: or load ActionCable."
        end

        broadcaster.broadcast(@stream_name, chunk.to_h)
      end

      def to_proc
        method(:call).to_proc
      end
    end
  end
end
